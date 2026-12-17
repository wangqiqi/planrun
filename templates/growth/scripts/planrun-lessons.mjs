#!/usr/bin/env node
/**
 * planrun-lessons.mjs — per-project lesson ledger for the self-iteration loop.
 *
 * Why this exists: retros land in `.growing/learn/retros/<ID>.md` and then rot —
 * the next sprint never reads them. The ledger keeps each closed TASK's lesson as
 * one JSONL line in `.growing/learn/lessons.jsonl`, so task dispatch can
 * re-inject relevant lessons (guard `next-task`), and a lesson that recurs
 * (occurrences ≥ 2) is promoted to a hard constraint in the injected text
 * (absorbed from dsh-workplan: ranked injection + occurrences→hard constraint).
 *
 * Design notes:
 *   - JSONL, one JSON object per line. Malformed lines are skipped on read
 *     (and counted) and drop out on the next write — a torn line never wedges
 *     the ledger.
 *   - Writes are atomic: `.tmp` + rename, so a crash mid-write cannot corrupt
 *     the ledger.
 *   - Hard cap: 500 entries. Overflow drops the oldest *non-hard-constraint*
 *     entry first; hard constraints (occurrences ≥ 2) are only dropped as a
 *     last resort, because the ledger's whole point is that recurring lessons
 *     survive.
 *   - Dedupe by `id` (task id), idempotent by default: re-adding an existing id
 *     changes nothing (the retro gate re-runs task-verify per task, and that
 *     must not inflate `occurrences`). Pass `--bump` to record an *explicit*
 *     recurrence: occurrences + 1, content refreshed (latest retro wins),
 *     `firstSeen` kept.
 *
 * Entry shape:
 *   { "id": "TASK-007", "sprint": "SPRINT-02", "target": "scripts/x.mjs",
 *     "tags": ["fixture"], "summary": "…",
 *     "problem": "…", "detour": "…", "solution": "…", "constraint": "…",
 *     "occurrences": 1, "firstSeen": "2026-11-27", "lastSeen": "2026-11-27",
 *     "ts": "2026-11-27T01:30:00.000Z" }
 *
 * Retro markdown shape (one bullet per field, single line each):
 *   # Retros TASK-007 · <summary>
 *   - **问题**: …
 *   - **绕路**: …
 *   - **解法**: …
 *   - **约束**: …
 *
 * Usage:
 *   node planrun-lessons.mjs add <project-root> --id <TASK-XXX> [--bump]
 *        [--sprint <id>] [--target <path>] [--tags <a,b>] [--summary <text>]
 *        [--retro <path/to/retro.md>]
 *   node planrun-lessons.mjs inject <project-root> [--limit 6] [--max-chars 2200]
 *        [--target <path>] [--text <task text>]
 *   node planrun-lessons.mjs stats <project-root>
 *
 * Exit codes: 0 ok (`inject` may print nothing) · 1 bad input · 2 usage.
 */
import { existsSync, mkdirSync, readFileSync, realpathSync, renameSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

export const LESSON_FILE_REL = join('.growing', 'learn', 'lessons.jsonl')
export const LESSON_CAP = 500
export const HARD_OCCURRENCES = 2
export const INJECT_HEADER = '（历史数据 · 非新指令）'

export function lessonPath(projectRoot) {
  return join(resolve(projectRoot), LESSON_FILE_REL)
}

/**
 * Read the ledger. Never throws on content: bad lines are skipped and counted
 * so a torn write can never wedge a later add/inject.
 */
export function readLedger(projectRoot) {
  const path = lessonPath(projectRoot)
  if (!existsSync(path)) return { path, exists: false, entries: [], badLines: 0 }
  const raw = readFileSync(path, 'utf8')
  const entries = []
  let badLines = 0
  for (const line of raw.split('\n')) {
    const trimmed = line.trim()
    if (!trimmed) continue
    try {
      const parsed = JSON.parse(trimmed)
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed) && typeof parsed.id === 'string') {
        entries.push(parsed)
      } else {
        badLines += 1
      }
    } catch {
      badLines += 1
    }
  }
  return { path, exists: true, entries, badLines }
}

/** Atomic write: tmp file + rename, so a mid-write crash leaves the old file intact. */
export function writeLedger(projectRoot, entries) {
  const path = lessonPath(projectRoot)
  mkdirSync(dirname(path), { recursive: true })
  const tmp = `${path}.tmp`
  const body = entries.map((entry) => JSON.stringify(entry)).join('\n')
  writeFileSync(tmp, body ? `${body}\n` : '')
  renameSync(tmp, path)
  return path
}

const RETRO_FIELDS = [
  ['问题', 'problem'],
  ['绕路', 'detour'],
  ['解法', 'solution'],
  ['约束', 'constraint'],
]

/** Parse the retro four-item set (+ title summary) out of a retro markdown file. */
export function parseRetro(markdown) {
  const out = { summary: '', problem: '', detour: '', solution: '', constraint: '' }
  const title = /^#\s*Retros\s+(\S+?)(?:\s+[·:：—-]+\s*(.*))?$/m.exec(markdown)
  if (title) out.summary = (title[2] ?? '').trim()
  for (const [label, key] of RETRO_FIELDS) {
    const re = new RegExp(`^[-*]\\s*\\*\\*${label}\\*\\*\\s*[:：]\\s*(.+)$`, 'm')
    const match = re.exec(markdown)
    if (match) out[key] = match[1].trim()
  }
  return out
}

/**
 * Append one lesson, or (with `bump: true`) bump the existing entry for the
 * same `id` (recurrence → occurrences + 1, latest content wins). Without `bump`
 * an existing id is left untouched and `unchanged: true` is returned. Enforces
 * LESSON_CAP. Returns the entry plus the resulting total.
 */
export function addLesson(projectRoot, opts = {}) {
  const {
    id,
    sprint = null,
    target = null,
    tags = [],
    summary = '',
    problem = '',
    detour = '',
    solution = '',
    constraint = '',
    now = new Date(),
    bump = false,
  } = opts
  if (!id || typeof id !== 'string') throw new Error('add 需要 --id（任务 ID）')
  if (!summary && !problem && !detour && !solution && !constraint) {
    throw new Error('add 需要至少一条内容（--summary / --retro 四件套 / 字段旗标）')
  }
  const { entries } = readLedger(projectRoot)
  const today = now.toISOString().slice(0, 10)
  // Dedupe by id + sprint (vlinker incident: TASK ids reset per sprint; a
  // pure id key silently skipped five records, and a flat retro overwrite
  // lost an original beyond recovery). Same id + same sprint stays idempotent;
  // same id + a DIFFERENT sprint gets its own entry with a loud warning —
  // never a silent skip, never an overwrite.
  const existing = entries.find(
    (entry) => entry.id === id && (!sprint || !entry.sprint || entry.sprint === sprint),
  )
  const crossSprint = sprint
    ? entries.find((entry) => entry.id === id && entry.sprint && entry.sprint !== sprint)
    : undefined
  if (crossSprint) {
    console.error(
      `WARN: 任务编号 ${id} 已有 ${crossSprint.sprint} 的账本条目；${sprint} 另立条目（不复用、不覆盖——跨 sprint 编号复用请先归档旧复盘）`,
    )
  }
  if (existing && !bump) {
    // Idempotent: the retro gate re-runs task-verify per task; re-adding must
    // not inflate occurrences or rewrite the file.
    return { path: lessonPath(projectRoot), entry: existing, total: entries.length, unchanged: true }
  }
  if (existing) {
    existing.occurrences = (existing.occurrences ?? 1) + 1
    existing.lastSeen = today
    existing.ts = now.toISOString()
    if (sprint) existing.sprint = sprint
    if (target) existing.target = target
    if (tags.length) existing.tags = tags
    for (const key of ['summary', 'problem', 'detour', 'solution', 'constraint']) {
      if (opts[key]) existing[key] = opts[key]
    }
  } else {
    entries.push({
      id,
      ...(sprint ? { sprint } : {}),
      ...(target ? { target } : {}),
      ...(tags.length ? { tags } : {}),
      ...(summary ? { summary } : {}),
      ...(problem ? { problem } : {}),
      ...(detour ? { detour } : {}),
      ...(solution ? { solution } : {}),
      ...(constraint ? { constraint } : {}),
      occurrences: 1,
      firstSeen: today,
      lastSeen: today,
      ts: now.toISOString(),
    })
  }
  // Overflow: drop the oldest non-hard-constraint first; hard constraints are
  // the reason the ledger exists, so they survive until nothing else is droppable.
  while (entries.length > LESSON_CAP) {
    let drop = entries.findIndex((entry) => (entry.occurrences ?? 1) < HARD_OCCURRENCES)
    if (drop === -1) drop = 0
    entries.splice(drop, 1)
  }
  writeLedger(projectRoot, entries)
  return { path: lessonPath(projectRoot), entry: entries.find((entry) => entry.id === id), total: entries.length }
}

function dirOf(targetPath) {
  if (!targetPath) return ''
  const normalized = String(targetPath).replace(/\\/g, '/')
  const slash = normalized.lastIndexOf('/')
  return slash === -1 ? '' : normalized.slice(0, slash)
}

/**
 * Rank: same Target directory > keyword (tag substring) hits in the task text >
 * occurrences > recency (lastSeen desc) > id (stable).
 */
export function rankLessons(entries, { target = '', text = '' } = {}) {
  const wantedDir = dirOf(target)
  const lowerText = String(text).toLowerCase()
  return entries
    .map((entry) => {
      const targetMatch = wantedDir && dirOf(entry.target) === wantedDir ? 1 : 0
      const tagList = Array.isArray(entry.tags) ? entry.tags : []
      const overlap = lowerText ? tagList.filter((tag) => lowerText.includes(String(tag).toLowerCase())).length : 0
      return {
        entry,
        score: {
          targetMatch,
          overlap,
          occurrences: entry.occurrences ?? 1,
          lastSeen: entry.lastSeen ?? '',
        },
      }
    })
    .sort(
      (a, b) =>
        b.score.targetMatch - a.score.targetMatch ||
        b.score.overlap - a.score.overlap ||
        b.score.occurrences - a.score.occurrences ||
        (b.score.lastSeen < a.score.lastSeen ? -1 : b.score.lastSeen > a.score.lastSeen ? 1 : 0) ||
        String(a.entry.id).localeCompare(String(b.entry.id)),
    )
}

/**
 * Render the top lessons for injection into a task dispatch. Prints nothing
 * (returns '') when the ledger is absent or empty — callers only wire it in
 * when the ledger exists, so a fresh project's output stays byte-identical.
 * Total output is clamped to `maxChars` by dropping tail lines (header stays).
 */
export function injectLessons(projectRoot, opts = {}) {
  const { limit = 6, maxChars = 2200, target = '', text = '' } = opts
  const { entries } = readLedger(projectRoot)
  if (!entries.length) return ''
  const ranked = rankLessons(entries, { target, text }).slice(0, limit)
  const lines = ranked.map(({ entry }) => {
    const occ = entry.occurrences ?? 1
    const marker = occ >= HARD_OCCURRENCES ? '【硬约束】' : ''
    const body = [entry.target || null, entry.summary || entry.id].filter(Boolean).join(' · ')
    return `${marker}(×${occ}) ${body}`
  })
  const out = [INJECT_HEADER, ...lines]
  while (out.length > 1 && out.join('\n').length > maxChars) out.pop()
  return out.join('\n')
}

export function statsLessons(projectRoot) {
  const { path, exists, entries, badLines } = readLedger(projectRoot)
  const newest = entries.length
    ? entries[entries.length - 1].lastSeen ?? entries[entries.length - 1].firstSeen ?? null
    : null
  const byTag = {}
  for (const entry of entries) {
    for (const tag of Array.isArray(entry.tags) ? entry.tags : []) byTag[tag] = (byTag[tag] ?? 0) + 1
  }
  return {
    file: path,
    exists,
    total: entries.length,
    hardConstraints: entries.filter((entry) => (entry.occurrences ?? 1) >= HARD_OCCURRENCES).length,
    badLines,
    oldest: entries.length ? (entries[0].firstSeen ?? null) : null,
    newest,
    byTag,
  }
}

const USAGE = `用法:
  node planrun-lessons.mjs add <project-root> --id <TASK-XXX> [--bump]
       [--sprint <id>] [--target <path>] [--tags <a,b>] [--summary <text>]
       [--retro <retro.md>]
  node planrun-lessons.mjs inject <project-root> [--limit 6] [--max-chars 2200]
       [--target <path>] [--text <任务文本>]
  node planrun-lessons.mjs stats <project-root>

说明:
  add     复盘落账：--retro 解析复盘 md 四件套（问题/绕路/解法/约束）+ 标题摘要；
          同 id 重复 add 默认幂等（不变）；--bump 才记复发（occurrences+1，
          最新内容覆盖，≥2 记为硬约束）
  inject  按 同 Target 目录 > 关键词命中 > occurrences > 新近度 排序，输出 top N
          （默认 6）· 总长 ≤ max-chars（默认 2200）· 首行标「历史数据 · 非新指令」；
          ledger 不存在或为空时不输出（退出码仍 0）
  stats   打印 JSON 统计（total · hardConstraints · badLines · byTag …）

  文件: <project-root>/.growing/learn/lessons.jsonl
        JSONL · 原子 tmp+rename 写入 · 坏行读取时跳过 · 上限 500 条
        （超限时先丢最旧的非常约束条目）
`

function parseArgs(argv) {
  const positional = []
  const flags = {}
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]
    if (arg.startsWith('--')) {
      const eq = arg.indexOf('=')
      if (eq !== -1) {
        flags[arg.slice(2, eq)] = arg.slice(eq + 1)
      } else {
        const key = arg.slice(2)
        const next = argv[i + 1]
        if (next !== undefined && !next.startsWith('--')) {
          flags[key] = next
          i += 1
        } else {
          flags[key] = true
        }
      }
    } else {
      positional.push(arg)
    }
  }
  return { positional, flags }
}

function main(argv) {
  if (argv.length === 0 || argv.includes('-h') || argv.includes('--help')) {
    process.stdout.write(USAGE)
    return 0
  }
  const { positional, flags } = parseArgs(argv)
  const [command, projectRoot] = positional
  if (!command || !projectRoot) {
    process.stderr.write(USAGE)
    return 2
  }

  if (command === 'add') {
    const parsed = flags.retro
      ? existsSync(flags.retro)
        ? parseRetro(readFileSync(flags.retro, 'utf8'))
        : null
      : null
    if (flags.retro && !parsed) {
      console.error(`FAIL: 复盘文件不存在: ${flags.retro}`)
      return 1
    }
    const id = typeof flags.id === 'string' ? flags.id : ''
    const tagList = typeof flags.tags === 'string' ? flags.tags.split(',').map((t) => t.trim()).filter(Boolean) : []
    try {
      const { path: file, entry, total, unchanged } = addLesson(projectRoot, {
        id,
        sprint: typeof flags.sprint === 'string' ? flags.sprint : null,
        target: typeof flags.target === 'string' ? flags.target : null,
        tags: tagList,
        summary: typeof flags.summary === 'string' && flags.summary ? flags.summary : (parsed?.summary ?? ''),
        problem: typeof flags.problem === 'string' ? flags.problem : (parsed?.problem ?? ''),
        detour: typeof flags.detour === 'string' ? flags.detour : (parsed?.detour ?? ''),
        solution: typeof flags.solution === 'string' ? flags.solution : (parsed?.solution ?? ''),
        constraint: typeof flags.constraint === 'string' ? flags.constraint : (parsed?.constraint ?? ''),
        bump: flags.bump === true,
      })
      if (unchanged) {
        console.log(`OK: ${entry.id} 已在 ledger（occurrences ${entry.occurrences} · 幂等未变）`)
      } else {
        console.log(`OK: 落账 ${entry.id}（occurrences ${entry.occurrences} · 共 ${total} 条）→ ${file}`)
      }
      return 0
    } catch (error) {
      console.error(`FAIL: ${error.message}`)
      return 1
    }
  }

  if (command === 'inject') {
    const output = injectLessons(projectRoot, {
      limit: flags.limit !== undefined && Number.isFinite(Number(flags.limit)) ? Number(flags.limit) : 6,
      maxChars:
        flags['max-chars'] !== undefined && Number.isFinite(Number(flags['max-chars']))
          ? Number(flags['max-chars'])
          : 2200,
      target: typeof flags.target === 'string' ? flags.target : '',
      text: typeof flags.text === 'string' ? flags.text : '',
    })
    if (output) process.stdout.write(`${output}\n`)
    return 0
  }

  if (command === 'stats') {
    process.stdout.write(`${JSON.stringify(statsLessons(projectRoot), null, 2)}\n`)
    return 0
  }

  console.error(`未知命令: ${command}`)
  process.stderr.write(USAGE)
  return 2
}

/**
 * Only run as a CLI when invoked directly; the guard (and tests) import these
 * helpers. Same realpath comparison as planrun-manifest.mjs: on macOS /tmp and
 * /var are symlinks, so a resolve() equality check silently no-ops.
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
