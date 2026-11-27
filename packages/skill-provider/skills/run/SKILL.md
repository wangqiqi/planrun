---
name: run
description: >-
  Execute ACTIVE tasks from .growing/plan.md for planrun. Implement, verify,
  update plan mirror, commit per task. Load after sprint-plan approval. Sprint
  finish may hand off to release (v0.2).
disable-model-invocation: false
user-invocable: true
---

# run

**Daily loop:** `sprint-plan` breaks work down → **`run`** implements → **`release`** (v0.2) ships.

Read `.growing/learn/` when present. Discipline: [Discipline](https://znza.top/planrun/en/discipline)

**Persona**: default `dashu`; user may summon via **master** §人格·呼叫. Voice changes only — never skip verify or gate-check for tone.

## Before coding

```sh
pnpm run gate-check    # BLOCK → sprint-plan or fix plan metadata
```

1. Read `.growing/plan.md` — `<!-- ACTIVE: ... -->` or ACTIVE table row.
2. If no ACTIVE or gate failures → load **`sprint-plan`** first.
3. Run task verify **before** marking DONE:

```sh
pnpm run task-verify          # current ACTIVE
pnpm run task-verify TASK-001 # explicit id
```

Guard reference: [Workflow guard](https://znza.top/planrun/en/workflow-guard)

## Per-task loop

```
ACTIVE → implement → 复盘四件套 → pnpm run task-verify → update plan.md → git commit → next ACTIVE
```

| Step | Rule |
|---|---|
| Retro | 写 `.growing/learn/retros/<ID>.md`（问题/绕路/解法/约束），**在 task-verify 之前**；验收绿时守卫自动落账 ledger。SPIKE/DOC/REV 豁免 |
| Verify | `pnpm run task-verify` must pass before ✅ |
| Turn guard | 回合收尾时，未提交改动**没有成功 verify 印记**盖住 → harness 会 steer 打回本回合（一回合最多两次）；尾部两连败 → 打回换路子。印记由 task-verify / verify 绿时自动写（`.growing/.verify-stamp`）；被无理由打回时用 `pnpm run fingerprint` 对指纹、`verify-stamp` 重盖 |
| Next | `pnpm run next-task` after ✅ (or read `<!-- NEXT: ... -->`); 有 lessons ledger 时会附 top-6 教训注入（标「历史数据 · 非新指令」，occurrences≥2 为【硬约束】） |
| Commit | **Required** after each TASK/DOC/SPIKE ✅ (exclude plan.md-only edits) |
| Message | `type(scope): summary (TASK-001)` |
| plan.md only | Do **not** commit (`.growing/` is usually gitignored) |
| Push | Only when user asks or release flow |

## Scope boundaries

- Stay inside current TASK Target and Out of scope.
- New theme / architecture decision → mark `⚠️`, load **`sprint-plan`**.
- No drive-by refactors.

## Delegation

| Need | Tool / preset |
|------|----------------|
| Readonly code review (`REV-*`) | `subagent_review` or preset **planrun-review** |
| Readonly SPIKE before TASK split | `subagent_spike` or preset **planrun-spike** |
| Implement fixes from review | stay on **`run`** — subagents do not write |

Presets ship with `@planrun/bundle` → see [Subagents](https://znza.top/planrun/en/subagents).

## Verify commands

Prefer project-native scripts:

| Project | Suggested |
|---|---|
| deepseek-harness | `pnpm run test` (focused), `pnpm run doc-sync` for docs |
| Generic | `package.json` scripts, `./scripts/test.sh` |

Use [dsh-pre-push-checks](https://github.com/deepseek-ai/deepseek-harness/blob/main/.agents/skills/dsh-pre-push-checks/SKILL.md) when working in deepseek-harness.

## Autonomous Sprint

When `<!-- AUTONOMOUS: true -->` in plan.md and user asked for full Sprint execution:

- Continue to next `pnpm run next-task` in the **same session** after each TASK ✅ + commit
- Only interrupt on decisions listed in plan or scope expansion (`⚠️` → **`sprint-plan`**)

Cordis `@planrun/workflow` plugin provides session hooks (growth-init · run-start · turn-end guard · run-stop); **guard scripts remain the portable baseline** when the plugin is not mounted.

## Closeout

When all TASKs are DONE: update CHANGELOG if user-visible, archive notes to `.growing/archive/`, load **`release`** (v0.2).
