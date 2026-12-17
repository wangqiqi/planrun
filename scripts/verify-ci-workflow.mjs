#!/usr/bin/env node
/**
 * verify-ci-workflow.mjs — the CI gate must stay a gate, on every platform.
 *
 * Two regressions this catches, both of which actually happened:
 *   * the workflow only ran ubuntu, so the Windows-only breakage (bash shim,
 *     `python3`, CRLF, cmd.exe script shell) reached users before CI noticed;
 *   * `pnpm run build` carried `continue-on-error: true`, so a broken build kept
 *     the badge green.
 */
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parse } from 'yaml'

const ROOT = join(fileURLToPath(new URL('.', import.meta.url)), '..')
const WORKFLOW = join(ROOT, '.github/workflows/verify.yml')
const REQUIRED_OS = ['ubuntu-latest', 'windows-latest', 'macos-latest']

const failures = []
let checked = 0

let doc
try {
  doc = parse(readFileSync(WORKFLOW, 'utf8'))
} catch (error) {
  console.error(`FAIL: cannot parse .github/workflows/verify.yml (${error.message})`)
  process.exit(1)
}

const jobs = doc?.jobs ?? {}
const verify = jobs.verify
if (verify === undefined) {
  failures.push('jobs.verify is missing')
} else {
  const matrix = verify.strategy?.matrix?.os
  if (!Array.isArray(matrix)) {
    failures.push('jobs.verify must declare a strategy.matrix.os list')
  } else {
    for (const os of REQUIRED_OS) {
      checked += 1
      if (!matrix.includes(os)) failures.push(`jobs.verify matrix is missing ${os}`)
    }
  }
  if (verify['continue-on-error'] === true) {
    failures.push('jobs.verify must not be continue-on-error — the gate has to block')
  }
  const runs = (verify.steps ?? [])
    .map((step) => String(step.run ?? ''))
    .filter(Boolean)
  checked += 1
  if (!runs.some((command) => /pnpm run verify\b/.test(command))) {
    failures.push('jobs.verify must run `pnpm run verify`')
  }
  for (const [index, step] of (verify.steps ?? []).entries()) {
    if (step['continue-on-error'] === true && String(step.run ?? '').includes('pnpm run')) {
      failures.push(`jobs.verify step #${index} marks a package script continue-on-error`)
    }
  }
}

// (backflow T11 · DLTM e2e-mock-gate-gap) Gate reachability: every
// scripts/verify-*.sh must be reachable from an automatic channel (CI
// workflow or the main verify chain) or named in a documented path (publish
// docs, skills). package.json alone is the MANUAL channel — a gate only
// reachable manually accumulates red silently (DLTM's mock e2e suite rode
// through three releases that way).
const NPM_ALIAS = {
  'verify-dogfood.sh': 'verify:dogfood',
  'verify-github-install.sh': 'verify:github',
  'verify-lib-sync.sh': 'verify:lib',
  'verify-npm-install.sh': 'verify:npm',
  'verify-plugin-e2e.sh': 'verify:e2e',
  'verify-publish.sh': 'verify:publish',
}
const readIfExists = (p) => { try { return readFileSync(p, 'utf8') } catch { return '' } }
const scriptsDir = join(ROOT, 'scripts')
const workflowsDir = join(ROOT, '.github/workflows')
const verifyScripts = readdirSync(scriptsDir).filter((f) => /^verify-.*\.sh$/.test(f)).sort()
const autoText = [
  ...readdirSync(workflowsDir).map((f) => readIfExists(join(workflowsDir, f))),
  readIfExists(join(scriptsDir, 'verify-planrun.sh')),
].join('\n')
const skillsDir = join(ROOT, 'packages/skill-provider/skills')
const skillText = readdirSync(skillsDir).flatMap((d) => {
  const base = join(skillsDir, d)
  try {
    return readdirSync(base, { recursive: true }).map((f) => readIfExists(join(base, String(f))))
  } catch {
    return [readIfExists(join(base, 'SKILL.md'))]
  }
}).join('\n')
const docText = [readIfExists(join(ROOT, 'docs/en/publish.md')), readIfExists(join(ROOT, 'docs/zh/publish.md')), skillText].join('\n')
const packageText = readIfExists(join(ROOT, 'package.json'))
let reachChecked = 0
for (const script of verifyScripts) {
  if (script === 'verify-planrun.sh') continue // the root gate itself
  reachChecked += 1
  const alias = NPM_ALIAS[script]
  if (autoText.includes(script)) continue // automatic: CI or the main chain
  if (docText.includes(script) || (alias && docText.includes(alias))) continue // documented path
  if (alias && packageText.includes(alias)) {
    console.warn(`WARN: ${script} 只有手动通道（package.json ${alias}）—— 不在 CI 也不在发版文档；没人自动调用的门会静默积红`)
    continue
  }
  failures.push(`${script} is an orphan gate — nothing invokes it: wire it into CI / the verify chain, or name it in docs/*/publish.md or a skill`)
}

if (failures.length > 0) {
  for (const failure of failures) console.error(`FAIL: ${failure}`)
  console.error(`verify-ci-workflow: ${failures.length} problem(s)`)
  process.exit(1)
}
console.log(`OK: CI matrix covers ${REQUIRED_OS.join(' · ')} · verify gate blocks · ${reachChecked} verify-* gates reachable`)
