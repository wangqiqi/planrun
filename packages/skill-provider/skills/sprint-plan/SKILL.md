---
name: sprint-plan
description: >-
  Sprint and multi-task planning for planrun. Use when breaking down goals into
  TASKs, writing .growing/plan.md, or SPIKE/DOC work. Not DSH /plan plan mode
  (single-task design). No business code in this skill.
disable-model-invocation: false
user-invocable: true
---

# sprint-plan

**Not DSH plan mode.** DSH `/plan` explores one task and exits through `exit_plan_mode`. This skill owns **multi-task / Sprint** planning and the `.growing/plan.md` mirror.

Standing discipline: [Discipline](https://znza.top/planrun/en/discipline)

**Persona**: planning tone follows active session persona; technical gates unchanged.

## Scale gate · plan ≥ 5 items

| Condition | Action |
|---|---|
| More than **5** tasks or unclear scope | Write/update `.growing/plan.md` (Goal · Done when · TASK table), get user confirmation, then load **`run`** |
| ≤5 and scope is clear | May execute inline; still prefer a short plan mirror |

Do not keep a 6+ step checklist only in chat.

## Sprint Goal quality

Sprint Goal = **capability / module / user-visible increment**. Not: tag-only, CHANGELOG-only, or verify-only sprints.

## Workflow

1. **Clarify** Goal and Done-when with `ask_user_question` when ambiguous.
2. **Decompose** into TASK rows with IDs (`TASK-001`, `SPIKE-001`, `DOC-001`).
3. **Write** `.growing/plan.md` from `.growing/plan.md` (the seeded template, same path) — include HTML metadata block (`PLANNING`, `PLAN_APPROVED`, `ACTIVE`, `VERIFY`, …).
4. **Set** `<!-- PLANNING: false -->` and `<!-- PLAN_APPROVED: YYYY-MM-DD -->` after user confirms.
5. **Mark** `<!-- ACTIVE: TASK-xxx -->` (and one table row `⬜`/`🔧`) for **`run`**.
6. **Hand off** — user loads **`run`** or continues in the same session.

## Gate before run

```sh
pnpm run gate-check   # BLOCK → stay in sprint-plan
pnpm run plan-check   # handoff structure
```

See [Workflow guard](https://znza.top/planrun/en/workflow-guard). These `pnpm run` gates require a Node project: `install-planrun.sh` merges the guard scripts into the project's `package.json`.

## plan.md mirror format

```markdown
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-09-08 -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: <project verify command> -->

**Goal:** …

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | … | P0 | ⬜ | `<project verify command>` | … |
```

Replace `<project verify command>` with your project's own verify command.

**Acceptance-cell discipline** (learned from sibling projects' incident ledgers):

- **One executable chain per cell** — a natural-language tail makes the guard fall
  through to the heuristic fallback and drag in close-out-scope debt (DLTM: twice
  in one repo). Pure descriptive cells are the manual path — write them on purpose,
  never command + prose mixed.
- **Never reference the guard itself** — an acceptance cell invoking
  `dsh-guard.sh task-verify/verify` is infinite recursion (sais forkbomb: 5511+
  processes in 24 minutes). `plan-check` FAILs it at write time; doc-type tasks use
  grep assertion chains or a deliberate descriptive cell.
- **Cover every gate surface the close-out verify checks** (tests / format / docs) —
  a task green on tests only and red at close-out is the DLTM TASK-1005 accident.
- **A filter that matches nothing is not a pass** — `npm run test -- NoSuchPrefix`
  exits 0 (vitest's multi-filter is a union; a typo'd prefix hits zero and is
  silently ignored). Single-prefix principle: split multi-file runs into
  `… -- A && … -- B` so each segment has its own exit. Before writing a filtered
  acceptance, run it once and count the hits (sais: a Chinese `describe` never
  matched the ASCII `-t` filter → empty run, twice).
- **Quote path globs** — an unquoted `server/test/**/*.test.mjs` under a shell
  without globstar matches ONE level: 7 of 122 cases run, still green (sais gate
  bypass). Quote the specifier and let node/find expand it; never a bare `**`.
- **Acceptance walks the real entry chain** — a test that builds its own ideal
  params bypasses the real param producer and can stay green while the shipped
  path is broken (DLTM capability audit: "unit green ≠ chain through"). Prefer the
  real install / import / CLI / payload producer over a self-made fixture.
- **Task ids are not reused across sprints** — reusing `TASK-001` in the next
  sprint collides with the flat `retros/<id>.md` and the ledger's id key (vlinker:
  an original retro overwritten beyond recovery). Archive the old retro (move to
  `retros/archive-pre-<sprint>/`) or mint a fresh id; `plan-check` now FAILs a
  vanished open-task row and the retro gate FAILs an other-sprint collision.
- **Non-Node project?** The guard ships as plain bash — `bash scripts/dsh-guard.sh
  <cmd>` works with no `package.json` (the installer only merges npm aliases when
  a manifest exists). Don't let a C/C++/Go repo degrade to "manual gate."

**执行顺序**: `TASK-001` → `TASK-002`

Status values: `⬜` · `🔧` · `✅` (or `ACTIVE`/`TODO`/`DONE` in simplified tables)

## SPIKE / DOC

- **SPIKE-*** — read-only research; no production code. Delegate with `subagent_spike` when planrun preset is installed:

```
subagent_spike(
  label: "SPIKE-001 cache backend",
  prompt: "Compare Redis vs in-process LRU for our guard scripts. Table + TASK-* suggestion.",
  run_in_background: false
)
```

- **DOC-*** — documentation-only tasks

## Relationship to DSH plan mode

| Need | Use |
|---|---|
| One feature / one PR design | DSH **`/plan`** + `exit_plan_mode` |
| Multi-day Sprint / many TASKs | **`sprint-plan`** + `.growing/plan.md` |


