/**
 * PlanRun workflow Cordis plugin — DSH hooks parity for growth-init, run-start, run-stop.
 *
 * @module @planrun/workflow
 */

import type { Agent, Context } from './dsh-shim.js'
import { createUserMessage } from './dsh-shim.js'
import { ensureGrowth, resolvePlanrunHome } from './growth.js'
import { buildRunStartContext } from './run-start.js'
import { buildRunStopSteer } from './run-stop.js'
import { loadPlanSnapshot, resolvePlanPath } from './plan-parser.js'
import { buildPersonaStartContext } from './persona.js'
import { buildTurnGuardSteer } from './turn-guard.js'

// Session format v4 refuses the retired catch-all `kind: 'plugin'` wrapper and
// requires a producer-owned kind; see assertV4MessageSources in dsh itself.
const PLUGIN_SOURCE = { kind: 'planrun-workflow' } as const

export interface Config {
  /** When false, register no listeners (guard scripts remain baseline). */
  enabled?: boolean
  /** Override PlanRun repo root for growth templates. */
  planrunHome?: string
  /** Explicit plan.md path override. */
  planPath?: string
}

export const name = 'planrun-workflow'

/** DSH's plan-mode exit tool (`@deepseek-ai/dsh-plan-mode`). */
const EXIT_PLAN_MODE = 'exit_plan_mode'

const loopCounts = new WeakMap<Agent, number>()

/** The slice of DSH's `ctx.planMode` service this plugin reads. */
interface PlanModeService {
  get(agent: Agent): { active: boolean; pending?: boolean }
}

function projectCwd(agent: Agent): string {
  return agent.session.header.cwd
}

/**
 * Whether DSH plan mode owns this agent's turn.
 *
 * Plan mode's policy is "explore and plan, do not implement". PlanRun's
 * autonomous chain says the opposite ("continue ACTIVE, commit"), so both the
 * run-start injection and the turn-stopping steer must stand down while plan
 * mode is in force — otherwise the two policies fight inside one turn.
 *
 * Looked up through `ctx.get` instead of `inject`: a profile without
 * `@deepseek-ai/dsh-plan-mode` must still mount the workflow plugin. A pending
 * `/plan on` counts as active so the turn it applies to is not steered.
 */
function planModeActive(ctx: Context, agent: Agent): boolean {
  const planMode = ctx.get('planMode') as PlanModeService | undefined
  if (planMode === undefined) return false
  try {
    const state = planMode.get(agent)
    return state.active || state.pending === true
  } catch {
    return false
  }
}

/** What PlanRun injects at `agent/created`, given the current mode. */
function startBlocks(ctx: Context, agent: Agent, planrunHome: string | undefined, config: Config): string[] {
  const cwd = projectCwd(agent)
  const persona = buildPersonaStartContext(cwd, planrunHome)
  if (planModeActive(ctx, agent)) {
    return [
      persona,
      '## PlanRun · paused for DSH plan mode\n'
      + '- Plan mode owns this turn: plan only, do not implement\n'
      + '- PlanRun will not push the autonomous Sprint chain until plan mode ends\n'
      + `- Finish the plan, exit plan mode (\`${EXIT_PLAN_MODE}\` or \`/plan off\`), then load \`run\``,
    ].filter(Boolean) as string[]
  }
  const planPath = resolvePlanPath(cwd, config.planPath)
  return [persona, buildRunStartContext(loadPlanSnapshot(planPath))].filter(Boolean) as string[]
}

function steerContext(agent: Agent, text: string): void {
  agent.steer(
    createUserMessage({
      content: [{ type: 'text', text }],
      source: PLUGIN_SOURCE,
    }),
  )
}

function injectContext(agent: Agent, text: string): void {
  agent.inject(
    createUserMessage({
      content: [{ type: 'text', text }],
      source: PLUGIN_SOURCE,
    }),
  )
}

export function apply(ctx: Context, config: Config = {}): void {
  if (config.enabled === false) return
  const planrunHome = resolvePlanrunHome(config.planrunHome)
  // warn-once flag for the turn guard: the guard must never spam a host log
  // with the same failure on every turn-stopping.
  let guardWarned = false

  // DSH renamed this lifecycle hook from `agent/session-start` to
  // `agent/created` on 2026-09-09; the old name is never emitted.
  ctx.on('agent/created', ({ agent }) => {
    loopCounts.set(agent, 0)
    ensureGrowth(projectCwd(agent), planrunHome)
    const blocks = startBlocks(ctx, agent, planrunHome, config)
    if (blocks.length) injectContext(agent, blocks.join('\n\n'))
  })

  ctx.on('agent/pre-step', async ({ agent }, next) => {
    ensureGrowth(projectCwd(agent), planrunHome)
    return next()
  })

  ctx.on('agent/turn-stopping', async ({ agent, turn }) => {
    // Plan mode plans; the autonomous chain implements. Never both.
    if (planModeActive(ctx, agent)) return
    // Turn-end guard first: an unverified tree (or a two-failure streak) is
    // held for exactly one (or two) steer(s), and the run-stop chain below is
    // NOT steered in the same turn — one steer per turn, or the two would
    // fight inside a single loop step.
    const turnNumber = typeof turn === 'number' ? turn : 0
    try {
      const session = agent.session
      const events = typeof session.snapshotEvents === 'function'
        ? session.snapshotEvents()
        : session.events
      const guardSteer = buildTurnGuardSteer({
        agent,
        turn: turnNumber,
        events: Array.isArray(events) ? events : undefined,
        planPath: config.planPath,
      })
      if (guardSteer !== undefined) {
        steerContext(agent, guardSteer)
        return
      }
    } catch (error) {
      // A throwing listener ends the turn as an error (the loop survives, the
      // turn dies). The guard exists to protect the loop, never to be the
      // reason a turn dies: warn once, leave the turn to close.
      if (!guardWarned) {
        guardWarned = true
        try {
          ctx.logger?.warn(`planrun-workflow turn guard failed, leaving the turn to close: ${String((error as Error)?.message ?? error)}`)
        } catch {
          // No logger on this host — silence is the last resort, still no throw.
        }
      }
    }
    const planPath = resolvePlanPath(projectCwd(agent), config.planPath)
    const loops = (loopCounts.get(agent) ?? 0) + 1
    loopCounts.set(agent, loops)
    const steer = buildRunStopSteer({ planPath, loopCount: loops })
    if (steer) steerContext(agent, steer)
  })
}
