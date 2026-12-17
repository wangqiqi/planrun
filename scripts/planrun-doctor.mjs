#!/usr/bin/env node
/**
 * planrun-doctor.mjs — one command that proves whether the four moving parts of
 * an install still agree with each other:
 *
 *   1. manifest         `.growing/.planrun-manifest.json` exists and is readable
 *                        (legacy `.dsh/growth/` location is a read-only fallback)
 *   2. guard-files      installed `scripts/*` match the manifest hashes *and* the
 *                       PlanRun reference copy (templates SSOT)
 *   3. plan-template    recorded template schema vs this build, plan.md present,
 *                       core HTML meta intact
 *   4. packages         installed `planrun` / `@planrun/*` versions agree with each
 *                       other, with the reference build, and with what the project
 *                       recorded at install time
 *   5. leftover         no pre-unification growth remnant beside `.growing/`
 *                       (bare `.dsh/` shell · surviving `.dsh/growth`)
 *   6. repo-drift       when the project root *is* the planrun source repo (dogfood),
 *                       the planrun installed in the DSH profile must not lag behind
 *                       the repo's own version — the omd npm-vs-repo incident
 *                       (profile 0.4.9 vs repo 0.5.1) generalized
 *
 * Check 4 is the one that would have caught the incident this sprint came from:
 * the DSH profile ran planrun 1.9.0 while the checkout's guard scripts were 1.8.1
 * and nothing said a word. Check 6 closes the last half of that incident:
 * check 4 compares *installed* packages against the recorded/reference version,
 * but when the manifest is missing (or the profile was simply never reinstalled
 * after a bump) the repo checkout itself is the strongest reference — and a
 * profile running an older planrun than the repo is real drift.
 *
 * Exit codes: 0 no drift · 1 drift found (with FIX lines) · 2 cannot determine
 * (not a PlanRun project). A check that has no reference to compare against is
 * SKIP — never a fabricated failure.
 *
 * Usage:
 *   node planrun-doctor.mjs [--project <dir>] [--json]
 *                           [--source <planrun-root>] [--expect-guard <dir>]
 *                           [--reference-version x.y.z] [--no-profile]
 */
import { existsSync, readFileSync, readdirSync, realpathSync, statSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { basename, dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import {
  PLAN_TEMPLATE_SCHEMA,
  TRACKED_FILES,
  packageVersion,
  readManifest,
  sha256File,
} from './planrun-manifest.mjs'

export const EXIT_OK = 0
export const EXIT_DRIFT = 1
export const EXIT_CANNOT_DETERMINE = 2

/** HTML meta the guard actually reads; the template ships all of them. */
const CORE_META = ['PLANNING', 'SPRINT', 'PLAN_APPROVED', 'VERIFY']

/* ------------------------------------------------------------------ helpers */

/** Walk up from `start` looking for the project's growth dir. */
function growthDirAt(root) {
  if (existsSync(join(root, '.growing'))) return join(root, '.growing')
  if (existsSync(join(root, '.dsh', 'growth'))) return join(root, '.dsh', 'growth')
  return null
}

export function findProjectRoot(start) {
  let dir = resolve(start)
  while (true) {
    if (growthDirAt(dir)) return dir
    const parent = dirname(dir)
    if (parent === dir) return null
    dir = parent
  }
}

export function planFileFor(projectRoot, env = process.env) {
  if (env.DSH_GROWTH_PLAN && existsSync(env.DSH_GROWTH_PLAN)) return resolve(env.DSH_GROWTH_PLAN)
  const growth = growthDirAt(resolve(projectRoot))
  if (growth) return join(growth, 'plan.md')
  return join(projectRoot, '.growing', 'plan.md')
}

function referenceHasGuard(dir) {
  return dir && existsSync(join(dir, 'dsh-guard.sh'))
}

/**
 * Reference copy of the guard files, most authoritative first. The profile
 * package ships the same templates, but a dev checkout is the SSOT — preferring
 * the profile would flag every uncommitted guard fix as drift.
 */
export function resolveReference({ expectGuard, source, manifest, noProfile, env = process.env }) {
  const candidates = []
  if (expectGuard) candidates.push({ dir: join(resolve(expectGuard)), kind: 'explicit' })
  if (source) candidates.push({ dir: join(resolve(source), 'templates', 'growth', 'scripts'), kind: 'source' })
  if (env.PLANRUN_HOME) {
    candidates.push({ dir: join(resolve(env.PLANRUN_HOME), 'templates', 'growth', 'scripts'), kind: 'PLANRUN_HOME' })
  }
  if (manifest?.planrunSource) {
    candidates.push({
      dir: join(resolve(manifest.planrunSource), 'templates', 'growth', 'scripts'),
      kind: 'manifest source',
    })
  }
  if (!noProfile) {
    const profileDir = env.DSH_PROFILE_DIR
    if (profileDir) {
      candidates.push({
        dir: join(profileDir, 'node_modules', 'planrun', 'templates', 'growth', 'scripts'),
        kind: 'profile package',
      })
    }
  }
  for (const candidate of candidates) {
    if (referenceHasGuard(candidate.dir)) return candidate
  }
  return null
}

/** The PlanRun build version to compare installed packages against. */
export function resolveReferenceVersion({ explicit, source, reference, manifest, env = process.env }) {
  if (explicit) return explicit
  const roots = [source, env.PLANRUN_HOME, reference?.kind === 'profile package' ? dirname(dirname(reference.dir)) : null]
  for (const root of roots) {
    if (!root) continue
    const version = packageVersion(root)
    if (version) return version
  }
  if (reference?.kind === 'profile package') {
    const version = packageVersion(dirname(dirname(reference.dir)))
    if (version) return version
  }
  return manifest?.planrunVersion ?? null
}

/** Discover installed planrun packages in the project and (optionally) the profile. */
export function discoverPackages(projectRoot, { noProfile, env = process.env } = {}) {
  const found = []
  const scan = (nodeModules, origin) => {
    const single = join(nodeModules, 'planrun', 'package.json')
    if (existsSync(single)) {
      found.push({ name: 'planrun', version: packageVersion(join(nodeModules, 'planrun')), origin })
    }
    const scope = join(nodeModules, '@planrun')
    if (!existsSync(scope)) return
    for (const entry of readdirSync(scope)) {
      const dir = join(scope, entry)
      try {
        if (!statSync(dir).isDirectory()) continue
      } catch {
        continue
      }
      const version = packageVersion(dir)
      if (version) found.push({ name: `@planrun/${entry}`, version, origin })
    }
  }
  scan(join(projectRoot, 'node_modules'), 'project')
  if (!noProfile && env.DSH_PROFILE_DIR) {
    scan(join(env.DSH_PROFILE_DIR, 'node_modules'), 'profile')
  }
  return found
}

/**
 * Compare `x.y.z` versions numerically; null when either side is not parseable.
 * Prerelease suffixes are ignored on purpose — PlanRun tags are strict semver,
 * and a `-beta` should still compare by its numeric core.
 */
export function compareSemver(a, b) {
  const parse = (value) => {
    const parts = String(value).split('.').map((part) => Number.parseInt(part, 10))
    if (parts.length === 0 || parts.some((n) => Number.isNaN(n))) return null
    while (parts.length < 3) parts.push(0)
    return parts
  }
  const pa = parse(a)
  const pb = parse(b)
  if (!pa || !pb) return null
  for (let i = 0; i < 3; i += 1) {
    if (pa[i] !== pb[i]) return pa[i] < pb[i] ? -1 : 1
  }
  return 0
}

/** The project root *is* the planrun source repo (dogfood / dev checkout). */
export function isPlanrunSourceRoot(projectRoot) {
  const pkgPath = join(resolve(projectRoot), 'package.json')
  if (!existsSync(pkgPath)) return false
  let name = null
  try {
    name = JSON.parse(readFileSync(pkgPath, 'utf8')).name
  } catch {
    return false
  }
  if (name !== 'planrun') return false
  return existsSync(join(resolve(projectRoot), 'templates', 'growth', 'scripts', 'dsh-guard.sh'))
}

/** Versions of planrun packages installed in the DSH profile (profile scan only). */
export function profileInstalledVersions(profileDir) {
  const found = []
  const nodeModules = join(resolve(profileDir), 'node_modules')
  const single = join(nodeModules, 'planrun')
  if (existsSync(join(single, 'package.json'))) {
    const version = packageVersion(single)
    if (version) found.push(version)
  }
  const scope = join(nodeModules, '@planrun')
  if (existsSync(scope)) {
    for (const entry of readdirSync(scope)) {
      const version = packageVersion(join(scope, entry))
      if (version) found.push(version)
    }
  }
  return found
}

function readMetaKeys(planFile) {
  if (!existsSync(planFile)) return null
  const keys = new Set()
  const pattern = /<!--\s*([A-Z][A-Z0-9_]*)\s*:/g
  let match
  const text = readFileSync(planFile, 'utf8')
  while ((match = pattern.exec(text)) !== null) keys.add(match[1])
  return keys
}

const ok = (id, title, detail, extra = {}) => ({ id, title, status: 'ok', detail, ...extra })
const drift = (id, title, detail, fix, extra = {}) => ({ id, title, status: 'drift', detail, fix, ...extra })
const skip = (id, title, detail, extra = {}) => ({ id, title, status: 'skip', detail, ...extra })

/* ------------------------------------------------------------------- checks */

export function checkManifest(projectRoot) {
  const result = readManifest(projectRoot)
  if (!result.ok) {
    const detail = {
      missing: '项目里没有 .growing/.planrun-manifest.json —— 无法证明装的是哪个版本',
      unparsable: `版本清单不是合法 JSON: ${result.error}`,
      'not-an-object': '版本清单不是 JSON 对象',
      'schema-mismatch': `版本清单 schema 不匹配: ${result.error}`,
    }[result.reason]
    return drift('manifest', '版本清单', detail, `bash scripts/install-planrun.sh --here  # 重新播种并记录版本`, {
      path: result.path,
    })
  }
  const files = Object.keys(result.manifest.files ?? {})
  return ok(
    'manifest',
    '版本清单',
    `planrun ${result.manifest.planrunVersion ?? '(unknown)'} · schema ${result.manifest.schema} · 记录了 ${files.length} 个 guard 文件`,
    { path: result.path, manifest: result.manifest },
  )
}

export function checkGuardFiles(projectRoot, { manifest, reference }) {
  const tracked = new Set(TRACKED_FILES)
  for (const rel of Object.keys(manifest?.files ?? {})) tracked.add(rel)

  const problems = []
  const fixes = new Set()
  let compared = 0
  let withoutReference = []

  for (const rel of [...tracked].sort()) {
    const abs = join(projectRoot, ...rel.split('/'))
    const recorded = manifest?.files?.[rel] ?? null
    if (!existsSync(abs)) {
      if (recorded) {
        problems.push(`${rel} 清单里有记录但磁盘上不存在`)
        fixes.add('bash scripts/install-planrun.sh --here')
      }
      continue
    }
    const disk = sha256File(abs)
    if (recorded && disk !== recorded) {
      problems.push(`${rel} 安装后被改动（磁盘 ${disk.slice(0, 12)}… ≠ 清单 ${recorded.slice(0, 12)}…）`)
      fixes.add('bash scripts/install-planrun.sh --here  # 重新播种受管脚本')
    }
    if (!reference) {
      withoutReference.push(rel)
      continue
    }
    const expectedFile = join(reference.dir, basename(rel))
    if (!existsSync(expectedFile)) {
      withoutReference.push(rel)
      continue
    }
    compared += 1
    const expected = sha256File(expectedFile)
    if (disk !== expected) {
      problems.push(`${rel} 与参考副本不一致（${reference.kind}: ${expected.slice(0, 12)}… ≠ 磁盘 ${disk.slice(0, 12)}…）`)
      fixes.add(`cp "${expectedFile}" "${abs}"  # 或重跑 install-planrun.sh --here`)
    }
  }

  if (problems.length > 0) {
    return drift('guard-files', 'guard 脚本', problems.join(' · '), [...fixes].join(' · '), {
      reference: reference?.dir ?? null,
    })
  }
  if (compared === 0) {
    return skip(
      'guard-files',
      'guard 脚本',
      `没有可比的参考副本（${withoutReference.length} 个文件仅校验了清单 hash）—— 设 --source / PLANRUN_HOME 才能比对版本`,
    )
  }
  const note = withoutReference.length > 0 ? ` · ${withoutReference.length} 个文件无参考副本` : ''
  return ok('guard-files', 'guard 脚本', `与参考副本一致（${compared} 个文件 · ${reference.kind}）${note}`, {
    reference: reference.dir,
  })
}

export function checkPlanTemplate(projectRoot, { manifest, planFile }) {
  const schema = manifest?.planTemplateSchema ?? null
  if (schema !== PLAN_TEMPLATE_SCHEMA) {
    return drift(
      'plan-template',
      'plan 模板',
      `模板 schema 漂移：清单 ${JSON.stringify(schema)} → 当前 ${PLAN_TEMPLATE_SCHEMA}`,
      'bash scripts/install-planrun.sh --here --copy-plan  # 覆盖 plan.md 到当前模板',
    )
  }
  if (!existsSync(planFile)) {
    return drift('plan-template', 'plan 模板', `plan.md 不存在: ${planFile}`, 'bash scripts/install-planrun.sh --here')
  }
  const keys = readMetaKeys(planFile)
  const missing = CORE_META.filter((key) => !keys.has(key))
  if (missing.length > 0) {
    return drift(
      'plan-template',
      'plan 模板',
      `plan.md 缺少核心 HTML meta: ${missing.join(' · ')}`,
      `补齐 ${missing.map((key) => `<!-- ${key}: ... -->`).join(' ')}，或重跑 install-planrun.sh --here --copy-plan`,
      { planFile },
    )
  }
  return ok('plan-template', 'plan 模板', `schema ${schema} · 核心 meta 齐全 (${CORE_META.join(' · ')})`, { planFile })
}

/**
 * Pre-unification installs seeded growth at `.dsh/growth/`. The current build
 * only writes `.growing/`, so anything left beside it is a remnant: an empty
 * `.dsh/` shell after the install `mv`'d the contents out, or a surviving
 * legacy tree that the user never re-installed.
 */
export function checkLeftover(projectRoot) {
  const growing = existsSync(join(projectRoot, '.growing'))
  const dshGrowth = existsSync(join(projectRoot, '.dsh', 'growth'))
  const bareDsh = !dshGrowth && existsSync(join(projectRoot, '.dsh'))

  if (growing && dshGrowth) {
    return drift(
      'leftover',
      '旧 growth 残留',
      '`.dsh/growth/` 与 `.growing/` 并存（旧路径残留）',
      '将 .dsh/growth/ 的独有内容并入 .growing/，然后 rm -rf .dsh',
    )
  }
  if (growing && bareDsh) {
    return drift(
      'leftover',
      '旧 growth 残留',
      '`.dsh/` 空壳残留（旧安装把内容迁进 .growing/ 后留下的目录壳）',
      'rm -rf .dsh',
    )
  }
  if (!growing && dshGrowth) {
    return drift(
      'leftover',
      '旧 growth 残留',
      '只有旧 growth 目录 .dsh/growth，没有 `.growing/`（未迁移）',
      'bash scripts/install-planrun.sh --here  # 自动迁移到 .growing/',
    )
  }
  if (!growing && bareDsh) {
    return skip('leftover', '旧 growth 残留', '没有 growth 目录（见项目定位检查）')
  }
  return ok('leftover', '旧 growth 残留', '无 .dsh/ 残留')
}

export function checkPackages(packages, { referenceVersion, manifest }) {
  if (packages.length === 0) {
    const hint = '未发现已安装的 planrun 包（npm 通道尚未发布时属正常）'
    return skip('packages', 'planrun 包版本', hint)
  }
  const versions = [...new Set(packages.map((entry) => entry.version))]
  if (versions.length > 1) {
    return drift(
      'packages',
      'planrun 包版本',
      `已安装的 planrun 包版本不一致: ${packages.map((p) => `${p.name}@${p.version}`).join(' · ')}`,
      'dsh plugin --profile web add "github:wangqiqi/planrun#<tag>"  # 用同一个 tag 重装整个 bundle',
    )
  }
  const installed = versions[0]
  const recorded = manifest?.planrunVersion ?? null
  if (recorded && installed !== recorded) {
    return drift(
      'packages',
      'planrun 包版本',
      `profile/项目里的 planrun@${installed} 与项目记录的 ${recorded} 不一致`,
      `对齐两条通道：升级项目 → bash scripts/install-planrun.sh --here；升级 profile → dsh plugin --profile web add "github:wangqiqi/planrun#v${recorded}"`,
    )
  }
  if (referenceVersion && installed !== referenceVersion) {
    return drift(
      'packages',
      'planrun 包版本',
      `已安装 planrun@${installed} 落后于参考构建 ${referenceVersion}`,
      `dsh plugin --profile web add "github:wangqiqi/planrun#v${referenceVersion}"`,
    )
  }
  const against = referenceVersion ? `参考构建 ${referenceVersion}` : recorded ? `项目记录 ${recorded}` : '无参考版本'
  return ok('packages', 'planrun 包版本', `${packages.map((p) => `${p.name}@${p.version}`).join(' · ')} · 与${against}一致`)
}

/**
 * Only active when the project root is the planrun source repo itself. That is
 * the one case where the repo's package.json is a stronger reference than the
 * recorded version: a profile that still runs an older planrun than the checkout
 * is exactly the omd drift incident, and checkPackages cannot see it when the
 * installed version happens to equal the recorded one.
 */
export function checkRepoDrift(projectRoot, { noProfile, env = process.env } = {}) {
  const root = resolve(projectRoot)
  if (!isPlanrunSourceRoot(root)) {
    return skip('repo-drift', 'repo vs profile', '项目根不是 planrun 源仓库（该检查只在源仓库/狗食项目生效）')
  }
  const repoVersion = packageVersion(root)
  if (!repoVersion) {
    return skip('repo-drift', 'repo vs profile', '源仓库 package.json 没有 version 字段，无法比较')
  }
  if (noProfile) {
    return skip('repo-drift', 'repo vs profile', '指定了 --no-profile，没有可比的已安装版本')
  }
  const profileDir = env.DSH_PROFILE_DIR
  if (!profileDir) {
    return skip('repo-drift', 'repo vs profile', 'DSH_PROFILE_DIR 未设置 — 没有可比的 profile 已装版本')
  }
  const installed = profileInstalledVersions(profileDir)
  if (installed.length === 0) {
    return skip('repo-drift', 'repo vs profile', 'profile 里没有已安装的 planrun 包（github/npm 通道尚未安装）')
  }
  const profileName = basename(profileDir)
  let stale = null
  let ahead = null
  for (const version of [...new Set(installed)]) {
    const cmp = compareSemver(version, repoVersion)
    if (cmp === null) {
      return skip('repo-drift', 'repo vs profile', `版本 ${version} 无法与 repo ${repoVersion} 比较（非 x.y.z 格式）`)
    }
    if (cmp < 0 && !stale) stale = version
    if (cmp > 0 && !ahead) ahead = version
  }
  if (stale) {
    return drift(
      'repo-drift',
      'repo vs profile',
      `profile（${profileName}）已装 planrun@${stale} 落后于 repo 的 ${repoVersion}`,
      `dsh plugin --profile ${profileName} add "github:wangqiqi/planrun#v${repoVersion}"  # 或打新 tag 后重装整个 bundle`,
    )
  }
  if (ahead) {
    return drift(
      'repo-drift',
      'repo vs profile',
      `profile（${profileName}）已装 planrun@${ahead} 比 repo 的 ${repoVersion} 更新 —— checkout 落后`,
      `git fetch --tags && git checkout v${ahead}  # 把 checkout 拉到与 profile 一致的 tag`,
    )
  }
  return ok('repo-drift', 'repo vs profile', `repo ${repoVersion} 与 profile 已装一致（${[...new Set(installed)].join(' · ')}）`)
}

/* --------------------------------------------------------------------- run */

/* ------------------------------------------- runtime health (backflow E1/E2/E4) */

/**
 * One drift-capable health probe, three sibling-project lessons:
 *  - E1 plugin import smoke (sais SPRINT-DSH-BRIDGE-TURN-TASK-003): a cordis
 *    plugin load failure is SILENT — boot looks green while the tool surface
 *    quietly shrinks (48 vs 51). Triage order: count the surface → import
 *    smoke → suspect product code last. Doctor runs the smoke itself.
 *  - E2 dangling symlinks (DLTM: the same runner crash three times — v2.15.0,
 *    fifth batch, seventh batch): gitignored runtime artifacts (lib/, hooks,
 *    .growing mirrors) don't survive `git worktree add`; every new worktree
 *    re-hit the dangling symlink. One scan turns that into a command.
 *  - E4 flat retros residue (vlinker lost an original retro to a cross-sprint
 *    id collision): a flat retros/<id>.md whose ledger entry belongs to an
 *    older sprint than the plan is next-sprint collision bait. T7 blocks it
 *    at task-verify; doctor warns early.
 */
export function checkRuntimeHealth(projectRoot, { planFile, reference }) {
  const problems = []
  const notes = []

  // E2: dangling symlinks (bounded walk; node_modules/.git/.pnpm-store
  // skipped — package-manager territory: a missing node_modules is
  // checkPackages' job, and store-internal links are `pnpm store prune`'s).
  const dangling = []
  const walkLinks = (dir, depth) => {
    if (depth > 6 || dangling.length >= 8) return
    let entries
    try {
      entries = readdirSync(dir, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      if (entry.name === '.git' || entry.name === 'node_modules' || entry.name === '.pnpm-store') continue
      const full = join(dir, entry.name)
      if (entry.isSymbolicLink()) {
        let targetOk = true
        try {
          statSync(full)
        } catch {
          targetOk = false
        }
        if (!targetOk) dangling.push(full.slice(projectRoot.length + 1))
        continue
      }
      if (entry.isDirectory()) walkLinks(full, depth + 1)
    }
  }
  walkLinks(projectRoot, 0)
  if (dangling.length) problems.push(`dangling symlinks: ${dangling.join(', ')}`)

  // E1: plugin import smoke (needs the reference source tree).
  if (reference) {
    const entry = join(reference.dir, 'packages/workflow/lib/index.js')
    if (existsSync(entry)) {
      try {
        execFileSync(
          process.execPath,
          [
            '--input-type=module',
            '-e',
            `const m = await import(${JSON.stringify(pathToFileURL(entry).href)}); if (typeof m.apply !== "function") { console.error("no apply export"); process.exit(2) }`,
          ],
          { stdio: 'pipe', timeout: 30_000 },
        )
        notes.push('plugin import smoke OK (boot green ≠ plugin alive: triage = count surface → import smoke → suspect code)')
      } catch (error) {
        problems.push(`workflow plugin import smoke failed: ${String(error?.message ?? error).slice(0, 140)}`)
      }
    }
  }

  // E4: flat retros that COLLIDE with current-sprint task ids — the vlinker
  // shape exactly: retros/<id>.md holds an older sprint's retro while the
  // current plan still uses that id. Old-sprint retros for ids the current
  // plan no longer uses are history, not collision; they stay quiet.
  const growthDir = join(projectRoot, '.growing')
  const retrosDir = join(growthDir, 'learn', 'retros')
  const ledgerPath = join(growthDir, 'learn', 'lessons.jsonl')
  let planSprint = ''
  const currentTaskIds = new Set()
  if (planFile && existsSync(planFile)) {
    const planText = readFileSync(planFile, 'utf8')
    const match = /<!--\s*SPRINT:\s*([^>]+?)\s*-->/.exec(planText)
    planSprint = (match?.[1] ?? '').trim()
    for (const line of planText.split('\n')) {
      const idMatch = /^\|\s*\*{0,2}([A-Z]+-[0-9]+)\*{0,2}\s*\|/.exec(line)
      if (idMatch) currentTaskIds.add(idMatch[1])
    }
  }
  if (planSprint && existsSync(ledgerPath) && existsSync(retrosDir)) {
    const sprintById = new Map()
    for (const line of readFileSync(ledgerPath, 'utf8').split('\n')) {
      const trimmed = line.trim()
      if (!trimmed) continue
      try {
        const entry = JSON.parse(trimmed)
        if (entry && typeof entry.id === 'string' && entry.sprint && !sprintById.has(entry.id)) {
          sprintById.set(entry.id, entry.sprint)
        }
      } catch {
        /* bad line: skip (ledger reader parity) */
      }
    }
    const stale = []
    for (const name of readdirSync(retrosDir)) {
      if (!name.endsWith('.md')) continue
      const id = basename(name, '.md')
      if (!currentTaskIds.has(id)) continue // id no longer in use: history, not collision
      const sprint = sprintById.get(id)
      if (sprint && sprint !== planSprint) stale.push(`${name} (${sprint} ≠ ${planSprint})`)
    }
    if (stale.length) {
      problems.push(`stale flat retros from an older sprint: ${stale.slice(0, 5).join(', ')}${stale.length > 5 ? ` (+${stale.length - 5})` : ''}`)
    }
  }

  if (problems.length) {
    return drift(
      'runtime-health',
      'runtime health',
      problems.join(' · '),
      'fix = repair/remove dangling symlinks (worktree bootstrap: re-link runtime artifacts); plugin smoke failure = re-run install-planrun.sh; stale retros = move to retros/archive-pre-<sprint>/',
    )
  }
  return ok('runtime-health', 'runtime health', notes.length ? notes.join(' · ') : 'no dangling symlinks · no stale retros')
}

/**
 * E3 (sais full-census TASK-008): verification assets no acceptance cell
 * names. Doctor reports the blind spots; HUMANS decide wiring vs deliberate
 * layering (sais: 183 wired + 23 registered exemptions — the registry is a
 * human decision, and the census must reuse the gate's own vocabulary, which
 * here is "the plan names the file"). Informational only: never drift.
 */
export function checkAcceptanceCoverage(projectRoot, { planFile }) {
  const testFiles = []
  const SKIP_DIRS = new Set(['.git', 'node_modules', 'dist', 'build', 'coverage', '.next', 'out'])
  const walkTests = (dir, depth) => {
    if (depth > 7 || testFiles.length >= 300) return
    let entries
    try {
      entries = readdirSync(dir, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      if (SKIP_DIRS.has(entry.name)) continue
      const full = join(dir, entry.name)
      if (entry.isDirectory()) {
        walkTests(full, depth + 1)
      } else if (/\.(test|spec)\.[cm]?[jt]sx?$/.test(entry.name) || /^test_[^/]+\.(py|sh)$/.test(entry.name)) {
        testFiles.push(full)
      }
    }
  }
  walkTests(projectRoot, 0)
  if (testFiles.length === 0) {
    return skip('acceptance-coverage', 'acceptance coverage', 'no test assets found to survey')
  }
  const planText = planFile && existsSync(planFile) ? readFileSync(planFile, 'utf8') : ''
  const uncovered = testFiles.filter((file) => !planText.includes(basename(file)))
  const detail =
    `verification assets ${testFiles.length} · unreferenced by acceptance ${uncovered.length}` +
    (uncovered.length
      ? ` (e.g. ${uncovered.slice(0, 3).map((f) => f.slice(projectRoot.length + 1)).join(', ')}${uncovered.length > 3 ? ' …' : ''}) — blind spots are for humans to wire or register exemptions`
      : ' — all wired')
  return ok('acceptance-coverage', 'acceptance coverage', detail, {
    uncovered: uncovered.slice(0, 50).map((f) => f.slice(projectRoot.length + 1)),
  })
}

export function runDoctor(options = {}) {
  const env = options.env ?? process.env
  const projectRoot = options.project ? resolve(options.project) : findProjectRoot(options.cwd ?? process.cwd())
  if (!projectRoot || !growthDirAt(projectRoot)) {
    return {
      project: projectRoot ?? resolve(options.cwd ?? process.cwd()),
      exitCode: EXIT_CANNOT_DETERMINE,
      checks: [
        skip('project', '项目定位', '没有找到 .growing/（或旧 growth 目录）—— 这不是一个 PlanRun 项目（先跑 install-planrun.sh）'),
      ],
    }
  }

  const manifestResult = readManifest(projectRoot)
  const manifest = manifestResult.ok ? manifestResult.manifest : null
  const planFile = planFileFor(projectRoot, env)
  const reference = resolveReference({
    expectGuard: options.expectGuard,
    source: options.source,
    manifest,
    noProfile: options.noProfile,
    env,
  })
  const referenceVersion = resolveReferenceVersion({
    explicit: options.referenceVersion,
    source: options.source,
    reference,
    manifest,
    env,
  })
  const packages = discoverPackages(projectRoot, { noProfile: options.noProfile, env })

  const checks = [
    checkManifest(projectRoot),
    checkGuardFiles(projectRoot, { manifest, reference }),
    checkPlanTemplate(projectRoot, { manifest, planFile }),
    checkLeftover(projectRoot),
    checkPackages(packages, { referenceVersion, manifest }),
    checkRepoDrift(projectRoot, { noProfile: options.noProfile, env }),
    checkRuntimeHealth(projectRoot, { planFile, reference }),
    checkAcceptanceCoverage(projectRoot, { planFile }),
  ]

  const hasDrift = checks.some((check) => check.status === 'drift')
  return {
    project: projectRoot,
    planFile,
    reference: reference ? { dir: reference.dir, kind: reference.kind } : null,
    referenceVersion,
    checks,
    exitCode: hasDrift ? EXIT_DRIFT : EXIT_OK,
  }
}

/* ---------------------------------------------------------------- rendering */

export function renderText(report) {
  const lines = ['=== planrun doctor ===', `project: ${report.project}`]
  if (report.reference) lines.push(`reference: ${report.reference.dir} (${report.reference.kind})`)
  lines.push('')
  for (const check of report.checks) {
    const label = { ok: 'OK  ', drift: 'FAIL', skip: 'SKIP' }[check.status] ?? check.status
    lines.push(`${label}: ${check.id} — ${check.detail}`)
    if (check.fix) lines.push(`      FIX: ${check.fix}`)
  }
  const count = (status) => report.checks.filter((check) => check.status === status).length
  lines.push('')
  if (report.exitCode === EXIT_CANNOT_DETERMINE) {
    lines.push('doctor: 无法判定（不是 PlanRun 项目）')
  } else if (report.exitCode === EXIT_DRIFT) {
    lines.push(`doctor: ${count('drift')} 项漂移 · ${count('ok')} 项通过 · ${count('skip')} 项跳过`)
  } else {
    lines.push(`doctor: 无漂移 · ${count('ok')} 项通过 · ${count('skip')} 项跳过`)
  }
  return `${lines.join('\n')}\n`
}

const USAGE = `用法: node planrun-doctor.mjs [选项]

选项:
  --project <dir>            项目根（默认从 cwd 向上找 .growing/）
  --source <dir>             PlanRun 仓库/包根，用作参考副本与版本
  --expect-guard <dir>       直接指定参考 guard 目录（优先于 --source）
  --reference-version x.y.z  直接指定参考版本
  --no-profile               不扫描 DSH profile 里已安装的 planrun 包
  --json                     只输出 JSON
  -h, --help                 显示帮助

退出码: 0 无漂移 · 1 有漂移 · 2 无法判定（不是 PlanRun 项目）
`

export function parseArgs(argv) {
  const options = {}
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]
    const take = () => argv[i + 1] ?? null
    switch (arg) {
      case '--project': options.project = take(); i += 1; break
      case '--source': options.source = take(); i += 1; break
      case '--expect-guard': options.expectGuard = take(); i += 1; break
      case '--reference-version': options.referenceVersion = take(); i += 1; break
      case '--no-profile': options.noProfile = true; break
      case '--json': options.json = true; break
      default:
        if (arg.startsWith('--project=')) options.project = arg.slice(10)
        else if (arg.startsWith('--source=')) options.source = arg.slice(9)
        else if (arg.startsWith('--expect-guard=')) options.expectGuard = arg.slice(15)
        else if (arg.startsWith('--reference-version=')) options.referenceVersion = arg.slice(20)
        else if (arg !== '-h' && arg !== '--help') {
          process.stderr.write(`未知选项: ${arg}\n`)
          process.exit(EXIT_CANNOT_DETERMINE)
        }
    }
  }
  return options
}

function main(argv) {
  if (argv.includes('-h') || argv.includes('--help')) {
    process.stdout.write(USAGE)
    return EXIT_OK
  }
  const options = parseArgs(argv)
  const report = runDoctor(options)
  if (options.json) process.stdout.write(`${JSON.stringify(report, null, 2)}\n`)
  else process.stdout.write(renderText(report))
  return report.exitCode
}

/**
 * Only run as a CLI when invoked directly; the module stays importable (tests,
 * the manifest writer). Compare *real* paths: the ESM loader canonicalizes
 * module URLs while `process.argv[1]` keeps the path as typed, so a `resolve()`
 * comparison silently skipped main() on macOS, where `/tmp` and `/var` are
 * symlinks — `doctor` then exited 0 having checked nothing.
 */
function isDirectInvocation(entry) {
  if (!entry) return false
  try {
    return realpathSync(entry) === realpathSync(fileURLToPath(import.meta.url))
  } catch {
    return false
  }
}

if (isDirectInvocation(process.argv[1])) {
  process.exit(main(process.argv.slice(2)))
}
