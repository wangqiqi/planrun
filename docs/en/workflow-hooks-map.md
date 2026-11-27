# PlanRun workflow hooks map

Super Cursor `hooks.json` → DSH Cordis extension points via **`@planrun/workflow`**.

| Super Cursor | DSH event (`@planrun/workflow`) | Handler | Behavior |
|---|---|---|---|
| `beforeSubmitPrompt` → `growth-init.sh` | `agent/pre-step` | `ensureGrowth()` | Idempotent `.growing/` seed from `templates/growth` |
| `sessionStart` → `run-start.sh` | `agent/created` | `buildRunStartContext()` + `buildPersonaStartContext()` | Inject plan gate / ACTIVE / AUTONOMOUS + **Persona hint** |
| `stop` → `run-stop.sh` | `agent/turn-stopping` | plan-mode stand-down → `buildTurnGuardSteer()` → `buildRunStopSteer()` | Plan mode active → no steer at all. Otherwise the **turn-end guard** runs first: an unverified working tree or a two-failure streak is held with `agent.steer()` (max 2 steers per turn, second one harder-worded). Only when the guard lets the turn go does the run-stop chain steer the next TASK when `AUTONOMOUS:true` — one steer per turn, never both |

> DSH renamed this hook from `agent/session-start` to `agent/created` on 2026-09-09
> (commit `9b7a8ccc9f`). The old event name is never emitted, so a listener on it
> stays silent instead of failing — keep this table in sync with
> `packages/workflow/src/index.ts`.

## DSH plan mode wins

While `ctx.planMode` reports `active` — or a `/plan` selection is still pending — PlanRun stands
down: `agent/created` injects a "paused for DSH plan mode" block instead of the AUTONOMOUS
chain, and `agent/turn-stopping` does not steer. Plan mode means "explore and plan"; the
autonomous chain means "implement and commit". Running both inside one turn makes the model
fight the plan-mode policy. Leave plan mode (`exit_plan_mode` or `/plan off`) and the chain
resumes on its own. Covered by `packages/workflow/tests/workflow.test.mjs`.

## Turn-end guard (verify stamp)

The guard decides "has the last successful verify covered the current tree?" from a file, not
memory: a passing verify writes `.growing/.verify-stamp` —
`{"head","hash","at","task"}` — where `hash` is the working-tree fingerprint

```
sha256( git rev-parse HEAD
     + git -c core.quotePath=false status --porcelain=v1
     + git diff HEAD --binary
     + git hash-object of every untracked, non-ignored file )
```

- **Who writes**: `dsh-guard.sh` — `task-verify` green (acceptance or fallback), full `verify`
  green when it actually ran on the project tree, or manual `verify-stamp [id]`. Diagnose with
  `dsh-guard.sh fingerprint` (prints the current hash for comparison).
- **Who reads**: `packages/workflow/src/turn-guard.ts` `workingTreeFingerprint()` — the same
  recipe over raw buffers (a `--binary` diff is not valid UTF-8; a string path would corrupt
  the digest). Shell writes, TS reads: the two must hash the same stream or every turn is
  judged unverified. Parity is pinned by `scripts/guard-fixtures.sh verify-stamp` and the
  fingerprint test in `packages/workflow/tests/turn-guard.test.mjs`.
- **Rules** (absorbed from dsh-stack's st-loop, git-flavored): unstick — a trailing run of ≥2
  failing tool results in the turn steers "stop the third variant of the same idea, test the
  shared premise, change approach"; evidence — uncommitted changes the stamp does not cover
  steer "run the verify / task-verify first, or say in one line what cannot be verified".
  Unstick wins. Non-git projects and prose-only trees (`.md` & co., gitignored paths) never
  trip it.
- **Budget**: ≤2 steers per `session:turn`, keyed claim, no re-nudge when the turn's event
  count has not grown since the last nudge, second nudge harder-worded. A throwing guard
  warns once and lets the turn close — it protects the loop and must never kill a turn.

Full design: `packages/workflow/README.md` (hooks map + guard + stamp contract, Chinese).

## Plan file resolution (same as `dsh-guard.sh`)

1. `DSH_GROWTH_PLAN` env (absolute path)
2. `<cwd>/.growing/plan.md`
3. `<cwd>/.growing/plan.md` (PlanRun mother-repo dev)

## Growth templates

`PLANRUN_HOME` or package-relative repo root → `templates/growth/`.

## Portable baseline

`scripts/dsh-guard.sh` remains the CLI gate when the workflow plugin is not mounted.

## Related

- `docs/en/workflow-guard.md` — guard commands
- `autonomy-chain.md` — AUTONOMOUS followup matrix (Super Cursor mother pack · separate repo)
