import { readFileSync, existsSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { GROWTH_REL, walkUpForExistingPlan } from './growth-paths.js'

const SKIP_PREFIXES = ['REV-', 'SPIKE-', 'DOC-']

export interface PlanSnapshot {
  readonly path: string
  readonly planning: boolean
  readonly planApproved: string
  readonly autonomous: boolean
  readonly sprint: string
  /**
   * `SPRINT_STATUS` meta, lower-cased. `closed` is the documented value a sprint
   * carries once it is archived and reconciled (see the shipped plan template and
   * `skills/plan/reference/autonomy-chain.md`). `run-stop` reads it to tell a
   * finished sprint from a running one — without it the autonomous chain has no
   * terminal state and steers the session forever.
   *
   * Normalized to the first token (see `normalizeSprintStatus`): real ledgers
   * have carried trailing close notes (`closed（2026-12-17 · …）`) that a strict
   * `=== 'closed'` silently failed to match, disabling the run-stop terminal
   * guard and looping the session forever (sprints 62/63 incident).
   */
  readonly sprintStatus: string
  readonly active: string
  readonly activeStatus: string
  readonly pendingCount: number
  readonly gate: 'OK' | 'PLANNING' | 'NO_APPROVAL'
  readonly verifyCmd: string
  readonly maxLoops: number
}

function meta(content: string, key: string): string {
  const re = new RegExp(`<!--\\s*${key}:\\s*([^>]+)\\s*-->`)
  const match = content.match(re)
  return match?.[1]?.trim() ?? ''
}

/**
 * `(none)` is the placeholder the shipped plan templates carry, and it is a
 * non-empty string, so a gate that only tests emptiness accepted it as a
 * written approval date. Treat it as unset everywhere.
 */
function metaValue(content: string, key: string): string {
  const value = meta(content, key)
  return value === '(none)' ? '' : value
}

/**
 * The convention is a bare enum (`active` | `closed`), and `plan-check` FAILs
 * non-bare literals at write time. This is the runtime safety net for ledgers
 * that predate the convention (or were written by another tool): take the
 * first token, splitting on whitespace or full/half-width parentheses, so a
 * trailing close note can never mask the state. Lower-cased as before.
 */
export function normalizeSprintStatus(value: string): string {
  return value.trim().toLowerCase().split(/[\s(（]/)[0] ?? ''
}

function shouldSkip(id: string): boolean {
  return SKIP_PREFIXES.some((prefix) => id.startsWith(prefix))
}

function taskRow(content: string, id: string): string[] | undefined {
  const lines = content.split('\n')
  for (const line of lines) {
    if (!line.includes(`| ${id} |`) && !line.includes(`| **${id}** |`)) continue
    return line.split('|').map((cell) => cell.trim())
  }
  return undefined
}

function taskStatus(content: string, id: string): string {
  const row = taskRow(content, id)
  if (!row || row.length < 6) return ''
  const status = row[4] ?? ''
  switch (status) {
    case 'ACTIVE':
    case 'BLOCKED':
      return '🔧'
    case 'TODO':
      return '⬜'
    case 'DONE':
      return '✅'
    default:
      return status
  }
}

function pendingCount(content: string): number {
  return (content.match(/\| ⬜ \|/g) ?? []).length
}

function orderLine(content: string): string {
  const match = content.match(/^\*\*(?:执行顺序|Order)\*\*[:：]\s*(.+)$/m)
  return match?.[1]?.trim() ?? ''
}

function orderTokens(line: string): string[] {
  return line
    .split('→')
    .map((part) => part.replace(/`/g, '').trim())
    .filter(Boolean)
}

function nextPendingId(content: string): string {
  for (const line of content.split('\n')) {
    if (!line.includes('| ⬜ |')) continue
    const id = line.split('|')[1]?.replace(/\*/g, '').trim() ?? ''
    if (!id || shouldSkip(id)) continue
    return id
  }
  return ''
}

function nextInOrder(content: string, afterId: string, sprint: string): string {
  const line = orderLine(content)
  if (!line) return nextPendingId(content)
  const tokens = orderTokens(line)
  let found = false
  for (const token of tokens) {
    const resolved = token.match(/^[A-Za-z][A-Za-z0-9_-]*$/)
      ? token
      : sprint && /^\d+-\d+$/.test(token)
        ? `${sprint}-${token}`
        : token
    if (!resolved || shouldSkip(resolved)) continue
    if (found) {
      const status = taskStatus(content, resolved)
      if (status === '⬜' || status === '🔧') return resolved
    }
    if (resolved === afterId) found = true
  }
  return nextPendingId(content)
}

export function nextTaskId(content: string, anchor: string): string {
  const nextMeta = meta(content, 'NEXT')
  if (nextMeta && nextMeta !== '(none)') {
    const status = taskStatus(content, nextMeta)
    if (status === '⬜' || status === '🔧') return nextMeta
  }
  if (anchor) {
    const status = taskStatus(content, anchor)
    if (status === '✅') return nextInOrder(content, anchor, meta(content, 'SPRINT'))
  }
  return nextPendingId(content)
}

export function resolvePlanPath(cwd: string, explicit?: string): string {
  if (explicit && existsSync(explicit)) return explicit
  const envPlan = process.env.DSH_GROWTH_PLAN
  if (envPlan && existsSync(envPlan)) return envPlan
  const walked = walkUpForExistingPlan(cwd)
  if (walked) return walked
  return `${cwd}/${GROWTH_REL}/plan.md`
}

export function loadPlanSnapshot(planPath: string): PlanSnapshot | undefined {
  if (!existsSync(planPath)) return undefined
  const content = readFileSync(planPath, 'utf8')
  const planning = meta(content, 'PLANNING') === 'true'
  const planApproved = metaValue(content, 'PLAN_APPROVED')
  const autonomous = meta(content, 'AUTONOMOUS') === 'true'
  const sprint = meta(content, 'SPRINT')
  const sprintStatus = normalizeSprintStatus(meta(content, 'SPRINT_STATUS'))
  let active = metaValue(content, 'ACTIVE')
  if (!active) {
    const activeRow = content.match(/\| (?:ACTIVE|🔧) \|/)
    if (activeRow) {
      const line = content.split('\n').find((l) => l.includes('| ACTIVE |') || l.includes('| 🔧 |'))
      active = line?.split('|')[1]?.replace(/\*/g, '').trim() ?? ''
    }
  }
  const gate = planning ? 'PLANNING' : planApproved ? 'OK' : 'NO_APPROVAL'
  const verify = metaValue(content, 'VERIFY') || './scripts/verify-planrun.sh'
  const maxLoops = Number.parseInt(meta(content, 'MAX_LOOPS') || '15', 10)
  return {
    path: planPath,
    planning,
    planApproved,
    autonomous,
    sprint,
    sprintStatus,
    active,
    activeStatus: active ? taskStatus(content, active) : '',
    pendingCount: pendingCount(content),
    gate,
    verifyCmd: verify,
    maxLoops: Number.isFinite(maxLoops) ? maxLoops : 15,
  }
}

export function hasWarningTask(content: string): boolean {
  return content.includes('| ⚠️ |')
}

// ---------------------------------------------------------------------------
// Lessons injection (self-iteration loop) — the TS twin of
// `scripts/planrun-lessons.mjs` `inject`. The two must stay byte-identical in
// output: guard `next-task` runs the .mjs, the plugin hooks run this function,
// and the fixtures compare them on a plan that has a ledger.
// ---------------------------------------------------------------------------

const INJECT_HEADER = '（历史数据 · 非新指令）'
const HARD_OCCURRENCES = 2

function lessonDir(targetPath: unknown): string {
  if (typeof targetPath !== 'string' || !targetPath) return ''
  const normalized = targetPath.replace(/\\/g, '/')
  const slash = normalized.lastIndexOf('/')
  return slash === -1 ? '' : normalized.slice(0, slash)
}

function stripBackticks(value: string): string {
  let v = value.trim()
  if (v.length >= 2 && v.startsWith('`') && v.endsWith('`')) v = v.slice(1, -1).trim()
  return v
}

interface RankedLesson {
  entry: Record<string, unknown>
  targetMatch: number
  overlap: number
  occurrences: number
  lastSeen: string
}

function rankLessons(entries: Record<string, unknown>[], target: string, text: string): RankedLesson[] {
  const wantedDir = lessonDir(target)
  const lowerText = text.toLowerCase()
  const ranked: RankedLesson[] = entries.map((entry) => {
    const targetMatch = wantedDir && lessonDir(entry.target) === wantedDir ? 1 : 0
    const tagList = Array.isArray(entry.tags) ? (entry.tags as unknown[]) : []
    const overlap = lowerText
      ? tagList.filter((tag) => lowerText.includes(String(tag).toLowerCase())).length
      : 0
    return {
      entry,
      targetMatch,
      overlap,
      occurrences: typeof entry.occurrences === 'number' ? entry.occurrences : 1,
      lastSeen: typeof entry.lastSeen === 'string' ? entry.lastSeen : '',
    }
  })
  // Same comparator as planrun-lessons.mjs rankLessons: same Target directory >
  // keyword (tag) hits > occurrences > recency (lastSeen desc) > id (stable).
  ranked.sort(
    (a, b) =>
      b.targetMatch - a.targetMatch ||
      b.overlap - a.overlap ||
      b.occurrences - a.occurrences ||
      (b.lastSeen < a.lastSeen ? -1 : b.lastSeen > a.lastSeen ? 1 : 0) ||
      String(a.entry.id).localeCompare(String(b.entry.id)),
  )
  return ranked
}

/**
 * Read the project lessons ledger that lives next to the plan
 * (`<growth>/learn/lessons.jsonl`). Mirrors readLedger: malformed lines are
 * skipped, never thrown.
 */
export function readLessonEntries(planPath: string): Record<string, unknown>[] {
  const ledgerPath = join(dirname(planPath), 'learn', 'lessons.jsonl')
  if (!existsSync(ledgerPath)) return []
  const entries: Record<string, unknown>[] = []
  for (const line of readFileSync(ledgerPath, 'utf8').split('\n')) {
    const trimmed = line.trim()
    if (!trimmed) continue
    try {
      const parsed: unknown = JSON.parse(trimmed)
      if (
        parsed &&
        typeof parsed === 'object' &&
        !Array.isArray(parsed) &&
        typeof (parsed as Record<string, unknown>).id === 'string'
      ) {
        entries.push(parsed as Record<string, unknown>)
      }
    } catch {
      // bad line: skip (parity with the .mjs reader)
    }
  }
  return entries
}

/**
 * Render the top lessons for the task being dispatched next. Returns '' when
 * the ledger is absent or empty, so a fresh project's next-task output stays
 * byte-identical to the pre-lessons guard.
 */
export function injectLessonsForPlan(
  planPath: string,
  opts: { limit?: number; maxChars?: number; target?: string; text?: string } = {},
): string {
  const { limit = 6, maxChars = 2200, target = '', text = '' } = opts
  const entries = readLessonEntries(planPath)
  if (!entries.length) return ''
  const ranked = rankLessons(entries, target, text).slice(0, limit)
  const lines = ranked.map(({ entry, occurrences }) => {
    const marker = occurrences >= HARD_OCCURRENCES ? '【硬约束】' : ''
    const targetStr = typeof entry.target === 'string' && entry.target ? entry.target : ''
    const summary = typeof entry.summary === 'string' && entry.summary ? entry.summary : String(entry.id)
    const body = [targetStr, summary].filter(Boolean).join(' · ')
    return `${marker}(×${occurrences}) ${body}`
  })
  const out = [INJECT_HEADER, ...lines]
  while (out.length > 1 && out.join('\n').length > maxChars) out.pop()
  return out.join('\n')
}

/**
 * The full `next-task` answer: the next task id, plus the ranked lesson
 * injection when the project already has a ledger (id line first, then the
 * 「历史数据 · 非新指令」 block). This is what the shell guard `next-task`
 * prints, so hooks that use it stay in parity with the portable baseline.
 */
export function nextTaskOutput(planPath: string): string {
  const content = readPlanContent(planPath)
  const snapshot = loadPlanSnapshot(planPath)
  if (!snapshot) return ''
  const id = nextTaskId(content, snapshot.active)
  if (!id) return id
  const row = taskRow(content, id)
  const injection = injectLessonsForPlan(planPath, {
    limit: 6,
    maxChars: 2200,
    target: stripBackticks(row?.[6] ?? ''),
    text: row?.[2] ?? '',
  })
  return injection ? `${id}\n${injection}` : id
}

export function readPlanContent(planPath: string): string {
  return existsSync(planPath) ? readFileSync(planPath, 'utf8') : ''
}
