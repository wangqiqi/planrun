/**
 * Turn-end guard tests — the "verify before you close" half of PlanRun.
 *
 * The money test is shell/TS fingerprint parity: dsh-guard.sh WRITES the
 * verify stamp, @planrun/workflow RECOMPUTES the fingerprint, and the two
 * implementations must hash the identical byte stream or every turn would be
 * judged unverified. Everything else drives buildTurnGuardSteer through the
 * real hook contract (a fake ctx.on captures the agent/turn-stopping
 * listener), the same posture dsh-stack's st-loop.test.mjs uses.
 */
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, writeFileSync, rmSync, realpathSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { apply } from '../lib/index.js'
import {
  buildTurnGuardSteer,
  readVerifyStamp,
  trailingFailStreak,
  workingTreeFingerprint,
} from '../lib/turn-guard.js'

const REPO = join(import.meta.dirname, '../../..')
const GUARD = join(REPO, 'scripts/dsh-guard.sh')

function git(cwd, ...args) {
  return execFileSync('git', ['-C', cwd, ...args], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  })
}

/**
 * A git project shaped like a planrun project: tracked lib.js, git-ignored
 * .growing/ with an approved AUTONOMOUS plan (TASK-001 pending, ACTIVE).
 */
function makeProject() {
  const dir = mkdtempSync(join(tmpdir(), 'planrun-guard-'))
  git(dir, 'init', '-q')
  git(dir, 'config', 'user.email', 'guard@test')
  git(dir, 'config', 'user.name', 'guard')
  mkdirSync(join(dir, '.growing'), { recursive: true })
  writeFileSync(join(dir, 'lib.js'), 'export const v = 1\n')
  writeFileSync(
    join(dir, '.growing', 'plan.md'),
    `<!-- PLANNING: false -->
<!-- SPRINT: SPRINT-GUARD -->
<!-- PLAN_APPROVED: 2026-11-27 -->
<!-- AUTONOMOUS: true -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash -c "exit 0" -->
| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | guard task | P0 | ⬜ | \`bash -c "exit 0"\` | lib.js |
`,
  )
  writeFileSync(join(dir, '.gitignore'), '.growing/\n')
  git(dir, 'add', '-A')
  git(dir, 'commit', '-qm', 'base')
  return dir
}

function fakeAgent(cwd, id, events) {
  return {
    session: {
      id,
      header: { cwd },
      ...(events ? { snapshotEvents: () => events } : {}),
    },
    steer() {},
  }
}

function writeStamp(dir, task = 'test') {
  execFileSync('bash', [GUARD, 'verify-stamp', task], {
    env: { ...process.env, DSH_GROWTH_PLAN: join(dir, '.growing', 'plan.md') },
    stdio: 'pipe',
  })
}

const result = (turn, callId, isError) => ({
  type: 'tool/result',
  data: { turn, message: { toolCallId: callId, isError } },
})

// ── the money test: shell writes, TS reads, byte-for-byte ──────────────────

test('fingerprint parity: shell verify-stamp hash === TS workingTreeFingerprint', () => {
  const dir = makeProject()
  writeStamp(dir)
  const stamp = readVerifyStamp(join(dir, '.growing'))
  assert.ok(stamp, 'shell guard wrote the stamp')
  assert.equal(stamp.task, 'test')
  // The DLTM worktree fix: the stamp records the git root it was computed
  // against, so a stamp from one worktree can never nag about another's.
  assert.equal(stamp.root, realpathSync(dir), 'stamp carries the git root anchor')
  const fingerprint = workingTreeFingerprint(dir)
  assert.equal(fingerprint, stamp.hash, 'TS fingerprint must equal the shell-stamped hash')
  assert.equal(workingTreeFingerprint(dir), stamp.hash, 'recomputed again: still equal (deterministic)')
  // Tracked content moves the fingerprint…
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n')
  assert.notEqual(workingTreeFingerprint(dir), stamp.hash, 'tracked change must move the fingerprint')
  // …as does the untracked set…
  writeFileSync(join(dir, 'new.js'), 'a\n')
  const before = workingTreeFingerprint(dir)
  // …and the untracked CONTENT (a listing-only hash would miss this).
  writeFileSync(join(dir, 'new.js'), 'b\n')
  assert.notEqual(workingTreeFingerprint(dir), before, 'untracked content change must move the fingerprint')
  rmSync(dir, { recursive: true, force: true })
})

// ── rule 1: evidence (git + stamp) ──────────────────────────────────────────

test('evidence: uncommitted change without stamp → steer naming the file', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n')
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-evidence-1'), turn: 1 })
  assert.ok(steer, 'unverified change must produce a steer')
  assert.match(steer, /lib\.js/)
  assert.match(steer, /verify 印记/)
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: a matching stamp silences the guard', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n')
  writeStamp(dir)
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-evidence-2'), turn: 1 })
  assert.equal(steer, undefined, 'stamped tree must close cleanly')
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: clean tree (no changes) never trips the guard, stamp or no stamp', () => {
  const dir = makeProject()
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-clean'), turn: 1 })
  assert.equal(steer, undefined)
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: prose-only change is exempt (no command proves docs)', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'README.md'), '# docs\n')
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-prose'), turn: 1 })
  assert.equal(steer, undefined, 'a README-only diff must not be held for a verify')
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: .growing/ writes are git-ignored and never trip the guard', () => {
  const dir = makeProject()
  mkdirSync(join(dir, '.growing', 'learn'), { recursive: true })
  writeFileSync(join(dir, '.growing', 'learn', 'note.md'), 'x\n')
  writeFileSync(join(dir, '.growing', 'plan.md'), '# still the plan\n')
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-growth'), turn: 1 })
  assert.equal(steer, undefined, 'plan/retro/ledger writes must not be held')
  rmSync(dir, { recursive: true, force: true })
})

test('non-git project: guard degrades to silence, never throws', () => {
  const dir = mkdtempSync(join(tmpdir(), 'planrun-nogit-'))
  writeFileSync(join(dir, 'lib.js'), 'x\n')
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-nogit'), turn: 1 })
  assert.equal(steer, undefined)
  assert.equal(workingTreeFingerprint(dir), null)
  rmSync(dir, { recursive: true, force: true })
})

// ── single anchor: stamp root vs plan-root (DLTM TASK-1004-guard-mismatch) ──

test('evidence: stamp from a different git root never nags (worktree mismatch)', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n') // dirty tree
  // A stamp written by the guard running in a PARALLEL worktree: different
  // root, hash covers that tree. Nagging about this tree's files with it
  // would cite changes this session never touched — the DLTM incident.
  writeFileSync(
    join(dir, '.growing', '.verify-stamp'),
    JSON.stringify({ head: 'x', hash: 'deadbeef', at: '2026-12-17T00:00:00Z', task: 'wt', root: '/somewhere/else/worktree' }),
  )
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-worktree'), turn: 1 })
  assert.equal(steer, undefined, 'a stamp covering another tree must not nag about this one')
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: same-root stamp with a stale hash still nags (root check is conditional)', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n')
  writeFileSync(
    join(dir, '.growing', '.verify-stamp'),
    JSON.stringify({ head: 'x', hash: 'deadbeef', at: '2026-12-17T00:00:00Z', task: 'stale', root: realpathSync(dir) }),
  )
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-stale'), turn: 1 })
  assert.ok(steer, 'a same-root stale stamp must still hold the turn')
  rmSync(dir, { recursive: true, force: true })
})

test('evidence: legacy stamp without a root field keeps the old behavior', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n')
  writeFileSync(
    join(dir, '.growing', '.verify-stamp'),
    JSON.stringify({ head: 'x', hash: 'deadbeef', at: '2026-12-17T00:00:00Z', task: 'legacy' }),
  )
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-legacy'), turn: 1 })
  assert.ok(steer, 'a root-less (legacy) stamp must behave like any stale stamp')
  rmSync(dir, { recursive: true, force: true })
})

// ── rule 2: unstick (two consecutive failures) ──────────────────────────────

test('unstick: two trailing failures → change-approach steer, wins over evidence', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'x\n') // evidence is ALSO missing: unstick must win
  const events = [
    result(1, 'a', true),
    result(1, 'b', true),
  ]
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-unstick'), turn: 1, events })
  assert.ok(steer)
  assert.match(steer, /连续 2 次工具调用失败/)
  assert.doesNotMatch(steer, /verify 印记/, 'unstick must not be dressed as evidence')
  rmSync(dir, { recursive: true, force: true })
})

test('unstick: one failure does not trip; other turns are not counted', () => {
  const dir = makeProject()
  const events = [
    result(9, 'z', true),
    result(9, 'z2', true),
    result(1, 'a', true),
  ]
  assert.equal(trailingFailStreak(events, 1), 1)
  assert.equal(trailingFailStreak(events, 9), 2)
  const steer = buildTurnGuardSteer({ agent: fakeAgent(dir, 's-one'), turn: 1, events })
  assert.equal(steer, undefined, 'a single failure on a clean tree must not steer')
  rmSync(dir, { recursive: true, force: true })
})

// ── budget: the guard must never become a loop of its own ───────────────────

test('budget: ≤2 steers per session:turn, second worded harder, no re-nudge on same state', () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'x\n')
  const agent = fakeAgent(dir, 's-budget')
  const mkEvents = (n) => Array.from({ length: n }, (_, i) => result(1, `c${i}`, false))
  const first = buildTurnGuardSteer({ agent, turn: 1, events: mkEvents(1) })
  assert.ok(first, 'first violation steers')
  assert.doesNotMatch(first, /（第二次）/)
  // Same state, hook fires again: no second nudge for the same tree.
  assert.equal(buildTurnGuardSteer({ agent, turn: 1, events: mkEvents(1) }), undefined, 'repeated same-state call is a no-op')
  // New activity, still unverified: the harder second nudge.
  const second = buildTurnGuardSteer({ agent, turn: 1, events: mkEvents(2) })
  assert.ok(second, 'new activity gets the second nudge')
  assert.match(second, /（第二次）/)
  // Budget spent: the turn is left alone even if it closes unverified.
  assert.equal(buildTurnGuardSteer({ agent, turn: 1, events: mkEvents(3) }), undefined, 'budget is a hard cap')
  rmSync(dir, { recursive: true, force: true })
})

// ── integration: the real agent/turn-stopping listener ──────────────────────

test('turn-stopping: guard steer suppresses the run-stop steer for that turn; chain resumes after', async () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'export const v = 2\n') // unverified change
  const handlers = new Map()
  const steered = []
  const agent = {
    session: { id: 's-int', header: { cwd: dir } },
    steer: (m) => steered.push(m),
  }
  const ctx = { on: (event, handler) => handlers.set(event, handler), get: () => undefined }
  apply(ctx, { planrunHome: REPO, planPath: join(dir, '.growing', 'plan.md') })
  await handlers.get('agent/turn-stopping')({ agent, turn: 1 })
  assert.equal(steered.length, 1, 'exactly one steer per turn')
  assert.match(steered[0].content[0].text, /回合守卫/)
  assert.doesNotMatch(steered[0].content[0].text, /TASK-001/, 'run-stop chain must not double-steer in the same turn')
  assert.equal(steered[0].source.kind, 'planrun-workflow')
  // A passing verify stamps the tree (as task-verify does); the next turn
  // closes through the guard and the autonomous chain resumes.
  writeStamp(dir)
  await handlers.get('agent/turn-stopping')({ agent, turn: 2 })
  assert.equal(steered.length, 2, 'chain resumes on the next turn')
  assert.match(steered[1].content[0].text, /continue ACTIVE `TASK-001`/)
  rmSync(dir, { recursive: true, force: true })
})

test('turn-stopping: plan mode active → guard stands down with the rest', async () => {
  const dir = makeProject()
  writeFileSync(join(dir, 'lib.js'), 'x\n')
  const handlers = new Map()
  const steered = []
  const agent = {
    session: { id: 's-plan', header: { cwd: dir } },
    steer: (m) => steered.push(m),
  }
  const ctx = {
    on: (event, handler) => handlers.set(event, handler),
    get: () => ({ get: () => ({ active: true }) }),
  }
  apply(ctx, { planrunHome: REPO, planPath: join(dir, '.growing', 'plan.md') })
  await handlers.get('agent/turn-stopping')({ agent, turn: 1 })
  assert.equal(steered.length, 0, 'plan mode owns the turn: no guard, no chain')
  rmSync(dir, { recursive: true, force: true })
})

test('turn-stopping: legacy payload without turn or events still drives the chain', async () => {
  const dir = makeProject()
  const handlers = new Map()
  const steered = []
  const agent = {
    session: { header: { cwd: dir } }, // no id, no events — pre-guard host shape
    steer: (m) => steered.push(m),
  }
  const ctx = { on: (event, handler) => handlers.set(event, handler), get: () => undefined }
  apply(ctx, { planrunHome: REPO, planPath: join(dir, '.growing', 'plan.md') })
  await handlers.get('agent/turn-stopping')({ agent })
  assert.equal(steered.length, 1, 'clean tree, no events: chain steer only')
  assert.match(steered[0].content[0].text, /continue ACTIVE `TASK-001`/)
  rmSync(dir, { recursive: true, force: true })
})
