/**
 * Turn-end guard — the harness half of PlanRun's "verify before you close".
 *
 * Two rules, both evaluated on `agent/turn-stopping` (hook map in README):
 *
 *  1. evidence — uncommitted working-tree changes exist and the verify stamp
 *     does not cover the current tree (the last successful verify predates
 *     them). dsh-stack's st-loop judges "edited but not verified" from the
 *     turn's tool events; PlanRun judges it from git, because the project's
 *     verify command is project-specific (the plan's VERIFY meta) and the
 *     stamp is written by dsh-guard when a real verify passes.
 *  2. unstick — the turn ends with two or more consecutive failing tool
 *     results (st-loop's rule, ported from its analyzeTurn): stop trying a
 *     third variant of the same fix, test the shared premise, change course.
 *
 * Deliberate limits (st-loop's, kept on purpose):
 *  - At most MAX_STEERS_PER_TURN steers per session:turn, the second worded
 *    harder. A steer re-triggers turn-stopping, so without the budget the
 *    guard would become a loop of its own.
 *  - A `seen` counter: a repeated hook call with no new turn activity is a
 *    no-op, never a second nudge for the same state.
 *  - Prose-only changes (.md/.mdx/.txt/.rst/.adoc) are exempt: no command can
 *    prove a documentation edit. `.growing/` is git-ignored, so plan/retro/
 *    ledger writes never trip the guard at all.
 *  - A failure inside this module never fails the turn: the caller catches,
 *    warns once, and leaves the turn to close (a throwing listener would end
 *    the turn as an error while the loop survives — the guard must never be
 *    the reason a turn dies).
 */

import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import type { Agent } from './dsh-shim.js'
import { resolvePlanPath } from './plan-parser.js'

/** Stamp file name, inside the project's growth dir (git-ignored). */
export const STAMP_FILE = '.verify-stamp'
/** Per session:turn nudge budget (st-loop: one turn end is worth at most two). */
export const MAX_STEERS_PER_TURN = 2
/** Consecutive failing tool results that trigger the unstick rule. */
export const FAIL_STREAK_LIMIT = 2
/** Paths with no command that can prove the change (st-loop's exemption). */
export const DOC_SUFFIXES = ['.md', '.mdx', '.txt', '.rst', '.adoc']
/** LRU bound for the claim ledger (st-loop's CLAIM_LIMIT). */
const CLAIM_LIMIT = 200

/**
 * Run git and return the raw stdout as a byte-exact Buffer. No trimming, no
 * lossy utf8 decode: the fingerprint is a sha256 over git's exact bytes, and
 * `git diff --binary` output is not guaranteed to be valid UTF-8.
 */
function git(cwd: string, ...args: string[]): Buffer {
  return execFileSync('git', ['-C', cwd, ...args], {
    encoding: 'buffer',
    stdio: ['ignore', 'pipe', 'ignore'],
  })
}

export interface VerifyStamp {
  head: string
  hash: string
  at: string
  task: string
  /**
   * Git root the fingerprint was computed against (dsh-guard writes it since
   * the DLTM worktree incident). Empty/absent = legacy stamp, tolerated.
   */
  root?: string
}

/** Read `.verify-stamp` from a growth dir; malformed or missing → null. */
export function readVerifyStamp(growthDir: string): VerifyStamp | null {
  try {
    const parsed: unknown = JSON.parse(readFileSync(join(growthDir, STAMP_FILE), 'utf8'))
    if (typeof parsed === 'object' && parsed !== null) {
      const record = parsed as Record<string, unknown>
      if (typeof record.hash === 'string' && record.hash.length > 0) {
        return {
          head: typeof record.head === 'string' ? record.head : '',
          hash: record.hash,
          at: typeof record.at === 'string' ? record.at : '',
          task: typeof record.task === 'string' ? record.task : '',
          root: typeof record.root === 'string' ? record.root : '',
        }
      }
    }
    return null
  } catch {
    return null
  }
}

/** `git -C dir rev-parse --show-toplevel`, or null outside a repo. */
function gitRootOf(dir: string): string | null {
  try {
    const out = git(dir, 'rev-parse', '--show-toplevel').toString('utf8').trim()
    return out || null
  } catch {
    return null
  }
}

/**
 * The working-tree fingerprint the turn guard compares against the stamp.
 *
 * Byte-exact twin of `verify_stamp_hash` in scripts/dsh-guard.sh (the shell
 * writes, this reads — the two must hash the same stream or every turn would
 * be judged unverified): sha256 over, in order,
 *   1. `git rev-parse HEAD` (or `(no HEAD)` for a repo without commits)
 *   2. `git -c core.quotePath=false status --porcelain=v1`
 *   3. `git diff HEAD --binary`
 *   4. `git hash-object` of every untracked, non-ignored file (NUL-listed)
 * Returns null when cwd is not inside a git repo (or the tree cannot be
 * hashed) — the guard then declines to claim evidence, never guesses.
 */
export function workingTreeFingerprint(cwd: string): string | null {
  let root: string
  try {
    root = git(cwd, 'rev-parse', '--show-toplevel').toString('utf8').trim()
  } catch {
    return null
  }
  const stream: Buffer[] = []
  try {
    stream.push(git(root, 'rev-parse', 'HEAD'))
  } catch {
    stream.push(Buffer.from('(no HEAD)\n'))
  }
  try {
    stream.push(git(root, '-c', 'core.quotePath=false', 'status', '--porcelain=v1'))
  } catch {
    stream.push(Buffer.alloc(0))
  }
  try {
    stream.push(git(root, 'diff', 'HEAD', '--binary'))
  } catch {
    stream.push(Buffer.alloc(0))
  }
  let untracked: Buffer = Buffer.alloc(0)
  try {
    untracked = git(root, 'ls-files', '--others', '--exclude-standard', '-z')
  } catch {
    // Tree then stamps without untracked content; the shell side degrades the
    // same way (an empty list feeds the while loop).
  }
  for (const file of untracked.toString('utf8').split('\0')) {
    if (file === '') continue
    try {
      stream.push(git(root, 'hash-object', file))
    } catch {
      // A file that vanished between listing and hashing (or a broken
      // symlink) invalidates the fingerprint instead of hashing a guess:
      // null → the guard declines to claim evidence.
      return null
    }
  }
  return createHash('sha256').update(Buffer.concat(stream)).digest('hex')
}

/**
 * Working-tree paths that differ from HEAD (porcelain, rename-aware).
 * Ignored paths — including all of `.growing/` — never appear.
 */
export function changedPaths(cwd: string): string[] {
  let out: string
  try {
    out = git(cwd, '-c', 'core.quotePath=false', 'status', '--porcelain=v1').toString('utf8')
  } catch {
    return []
  }
  const paths: string[] = []
  for (const line of out.split('\n')) {
    // Porcelain v1: "XY PATH" (or "XY OLD -> NEW" for renames); XY + space = 3.
    if (line.length < 4) continue
    const pathPart = line.slice(3)
    const arrow = pathPart.indexOf(' -> ')
    const target = (arrow >= 0 ? pathPart.slice(arrow + 4) : pathPart).trim()
    if (target !== '') paths.push(target)
  }
  return paths
}

/** True when no command can prove the change (st-loop's prose exemption). */
export function isDocumentationPath(path: string): boolean {
  const lower = path.toLowerCase()
  return DOC_SUFFIXES.some(suffix => lower.endsWith(suffix))
}

interface ToolResultEvent {
  type?: unknown
  data?: { turn?: unknown; message?: { isError?: unknown } }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

/**
 * Trailing consecutive failing tool results of one turn (st-loop's unstick
 * rule, ported): events are the session's durable log; only this turn's
 * `tool/result` events count, in order.
 */
export function trailingFailStreak(events: readonly unknown[] | undefined, turn: number): number {
  if (!Array.isArray(events)) return 0
  const failing: boolean[] = []
  for (const raw of events) {
    if (!isRecord(raw)) continue
    const event = raw as unknown as ToolResultEvent
    if (event.type !== 'tool/result') continue
    if (event.data?.turn !== turn) continue
    failing.push(event.data?.message?.isError === true)
  }
  let streak = 0
  for (let index = failing.length - 1; index >= 0; index -= 1) {
    if (!failing[index]) break
    streak += 1
  }
  return streak
}

/** How many durable events belong to this turn (the claim's `seen` value). */
function turnEventCount(events: readonly unknown[] | undefined, turn: number): number {
  if (!Array.isArray(events)) return 0
  let count = 0
  for (const raw of events) {
    if (!isRecord(raw)) continue
    const event = raw as unknown as ToolResultEvent
    if (event.data?.turn === turn) count += 1
  }
  return count
}

/** The nudge for a turn that edited the tree and tried to close unverified. */
export function evidenceText(files: string[], attempt: number): string {
  const names = files.slice(0, 3).map(file => `\`${file}\``).join(', ')
  const where = names === '' ? '有未提交改动' : `未提交改动（${names}）`
  // Handling guidance (backflow D9 · Octop 4×): the guard watches the plan's
  // tree; parallel worktrees and sibling workflows leave WIP there that this
  // session never touched. Teach the exit instead of letting agents chase the
  // noise — "fix" a file you never opened and you break someone else's work.
  const notMine =
    '若这些变更非本会话所出（并行 worktree / 兄弟工作流的 WIP）：git status 核实非你所改后，一行声明跳过即可——不要去「修」没碰过的文件。'
  if (attempt > 1) {
    return [
      `PlanRun 回合守卫（第二次）—— ${where}，依然没有成功 verify 印记盖住当前工作区。`,
      '现在跑一条命令证明它（plan 的 VERIFY 命令或最小的测试），或一行说清卡在哪、没验到什么，然后收尾。',
      notMine,
    ].join(' ')
  }
  return [
    `PlanRun 回合守卫 —— ${where}，但最后一次成功 verify 的印记盖不到当前工作区。`,
    '先跑 `pnpm run task-verify`（验收绿后守卫自动写 verify 印记）或 plan 的 VERIFY 命令再收尾；确实没法验证就用一行说明无法验证的是什么。',
    notMine,
  ].join(' ')
}

/** The nudge for a turn that closed after repeating a failing idea. */
export function unstickText(streak: number): string {
  return [
    `PlanRun 回合守卫 —— 本回合尾部连续 ${streak} 次工具调用失败。`,
    '别再试同一条路子的第三个变体：先点名这些尝试共享的前提，直接验证那个前提，然后换路子并说清改了什么。',
  ].join(' ')
}

interface Claim {
  count: number
  seen: number
}

const claims = new Map<string, Claim>()
const anonymousAgents = new WeakMap<Agent, string>()
let anonymousCounter = 0

/**
 * Claim key per session:turn. Sessions without an id (minimal test agents)
 * fall back to a per-agent anonymous id so two agents never share a budget.
 */
function claimKey(agent: Agent, turn: number): string {
  const sessionId = agent.session?.id
  if (typeof sessionId === 'string' && sessionId.length > 0) return `${sessionId}:${turn}`
  let anonymous = anonymousAgents.get(agent)
  if (anonymous === undefined) {
    anonymous = `anon-${++anonymousCounter}`
    anonymousAgents.set(agent, anonymous)
  }
  return `${anonymous}:${turn}`
}

/**
 * Per session:turn nudge budget (st-loop's claim, ported): returns the 1-based
 * nudge number this call spends, or 0 when the budget is gone or the turn has
 * no new activity since the last nudge (a repeated hook call with the same
 * state must be a no-op, never a second nudge).
 */
export function claimNudge(key: string, seen: number): number {
  const entry = claims.get(key)
  if (entry !== undefined && (entry.count >= MAX_STEERS_PER_TURN || seen <= entry.seen)) return 0
  const count = (entry?.count ?? 0) + 1
  claims.set(key, { count, seen })
  if (claims.size > CLAIM_LIMIT) {
    const oldest = claims.keys().next().value
    if (oldest !== undefined) claims.delete(oldest)
  }
  return count
}

export interface EvidenceState {
  missing: boolean
  files: string[]
}

/**
 * Rule 1, evaluated: do uncommitted changes exist that the last successful
 * verify has not stamped? Non-git projects and prose-only trees never report
 * missing — there is no tree the stamp could cover, and no command proves
 * documentation anyway.
 */
export function evidenceState(cwd: string, planPathOverride?: string): EvidenceState {
  // The stamp lives beside the plan (growth dir), exactly where dsh-guard
  // writes it — dirname of the resolved plan path.
  const growthDir = dirname(resolvePlanPath(cwd, planPathOverride))
  // Single-anchor rule (DLTM TASK-1004-guard-mismatch): the tree this guard
  // fingerprints must be the tree the plan lives in — the same anchor
  // dsh-guard uses when it writes the stamp. The session's frozen cwd can be
  // a different worktree (parallel worktrees can share .growing); comparing
  // one tree's stamp against another tree's fingerprint nags about files this
  // session never touched.
  const root = gitRootOf(growthDir) ?? gitRootOf(cwd)
  const anchor = root ?? cwd
  const files = changedPaths(anchor)
  if (files.length === 0) return { missing: false, files }
  if (files.every(file => isDocumentationPath(file))) return { missing: false, files }
  const fingerprint = workingTreeFingerprint(anchor)
  if (fingerprint === null) return { missing: false, files }
  const stamp = readVerifyStamp(growthDir)
  if (stamp?.root && root && stamp.root !== root) {
    // The stamp covers a different git root — never nag about a tree this
    // session cannot verify (the unstick rule still guards tool failures).
    return { missing: false, files }
  }
  return { missing: stamp === null || stamp.hash !== fingerprint, files }
}

export interface TurnGuardOptions {
  agent: Agent
  turn: number
  /** Durable session events (`session.snapshotEvents()` or `.events`). */
  events?: readonly unknown[]
  /** plan.md path override (same semantics as the plugin config). */
  planPath?: string
}

/**
 * The turn-end decision. Returns steer text when the turn must not close,
 * undefined when the turn is allowed to. Order follows st-loop: unstick wins
 * over evidence (a stuck model needs the premise test first), and the nudge
 * budget is claimed only after a violation was found — a clean turn keeps its
 * whole budget.
 */
export function buildTurnGuardSteer(options: TurnGuardOptions): string | undefined {
  const { agent, turn, events } = options
  const cwd = agent.session.header.cwd
  const streak = trailingFailStreak(events, turn)
  const evidence = evidenceState(cwd, options.planPath)
  if (streak < FAIL_STREAK_LIMIT && !evidence.missing) return undefined

  const attempt = claimNudge(claimKey(agent, turn), turnEventCount(events, turn))
  if (attempt === 0) return undefined

  if (streak >= FAIL_STREAK_LIMIT) return unstickText(streak)
  return evidenceText(evidence.files, attempt)
}
