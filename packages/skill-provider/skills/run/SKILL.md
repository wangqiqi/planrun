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
3. **Re-check the acceptance baseline before starting** (sais NEXT-16 lesson: what the ledger says ≠ the current state): run the task's acceptance command once — is it red or green right now? If the reality disagrees with the plan description → stop and ask. First red → triage first: baseline also red = pre-existing (fix independently); baseline green, now red = regression of this submission (investigate this one).
4. Run task verify **before** marking DONE:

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
| Freeze window | 验收运行期间**别写任何文件**（下一任务的预写放树外）——守卫在验收前后各取一次工作区指纹，窗口里树动了 → 本轮作废重跑（T8 · DLTM：验收中途预写的新测试文件被 pytest collection 扫进来，整轮红烧 12 分钟）。验收命令的 cwd 是仓库根，写文件用绝对路径 |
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
- **Every ✅ carries an evidence pointer** (plan/ROADMAP status cites the verify result or CHANGELOG version section — "looks done" is not done; OpenAudio sprint-03: version attribution lives in CHANGELOG, not in a ROADMAP section position).
- **Audit conclusions need a second method** — token/regex-level static scans are triage signals, not verdicts; confirm key findings with one independent method (raw grep / real run / verbose reporter) before acting on them (vlinker 3×: token coverage ≠ value completeness, false greens both ways).
- **Re-runs use the repo's own entry** (package.json scripts / Makefile) — never copy a command line from a report or a diagnostic; receive a report, reproduce it yourself, then adopt (Octop TASK-117/301: the diagnostic in the report was wrong).

## Delegation

| Need | Tool / preset |
|------|----------------|
| Readonly code review (`REV-*`) | `subagent_review` or preset **planrun-review** |
| Readonly SPIKE before TASK split | `subagent_spike` or preset **planrun-spike** |
| Implement fixes from review | stay on **`run`** — subagents do not write |

Presets ship with `@planrun/bundle` → see [Subagents](https://znza.top/planrun/en/subagents).

### Delegation contract (DLTM sprint34/35: 6 consecutive delegated tasks, zero rework)

Task-brief five essentials — write them explicitly, never assume the subagent thinks of them:

1. **Anchor pack from real reading** — verify file:line anchors by reading the code before delegating; don't let it start on the wrong file.
2. **Full gate list** — format/lint/test gates named in the brief (DLTM sprint19: the agent's checklist missed prettier; you can't assume it thinks of gates).
3. **Red lines** — written as "backslide = FAIL" (e.g. "no hand-written inline mocks").
4. **Reporting discipline** — out-of-task changes must be disclosed; blockers reported, not overstepped; verify/stamp boundaries stated. The **complete delivery report lands in the final message body** (vlinker: 7 times reports never arrived — mid-turns carry progress only).
5. **Owner diff review** — the owner verifies by diff before closeout; a subagent's self-report is not delivery (check the paths on disk too — vlinker: brief path vs flat path collision lost a file).

**Mid-run failure = autopsy, not restart**: diff structure + minimal test proving the API layer intact, then `send_message` recall and continue from the stuck point. Half-finished work is not trash (DLTM sprint35: +236 lines recovered this way).

### Parallel dispatch discipline (vlinker 7+ times · Octop independent)

- Same tree, multiple subagents: **subagents never `git commit` / `task-verify` / whole-tree verify** — the single `.verify-stamp` gets overwritten and git indices fight. The **lead stamps and commits for everyone**; subagents self-verify only their own partition's tests.
- If a subagent must task-verify: stash-snapshot the sibling WIP first (`git stash push --include-untracked -- <sibling paths>`, pop after verify+commit), or converge the wave then stamp once.
- During parallel waves the stamp records the LAST task only — it is not per-task pass evidence.
- Subagent commits in a shared worktree sweep other agents' WIP through format hooks (Octop TASK-115) — if per-task commits are unavoidable: `SKIP_PRECOMMIT=1` + explicit pathspec, full gates at integration.

## Verify commands

Prefer project-native scripts:

| Project | Suggested |
|---|---|
| deepseek-harness | `pnpm run test` (focused), `pnpm run doc-sync` for docs |
| Generic | `package.json` scripts, `./scripts/test.sh` |

Use [dsh-pre-push-checks](https://github.com/deepseek-ai/deepseek-harness/blob/main/.agents/skills/dsh-pre-push-checks/SKILL.md) when working in deepseek-harness.

**Long commands land on disk first**: `cmd > /tmp/x.log 2>&1; echo "EXIT=$?"; tail -40 /tmp/x.log` — `cmd | tail` hands you tail's exit code (the guard now runs pipefail, but your own hands don't). Acceptance that starts a service: start/stop within the same bash call, capture the pid precisely (`&&` chains hand you the subshell's pid), `pkill -f` with a bracket pattern so it never matches your own shell (sais · OpenAudio · orgcore — all three paid for this).

## Autonomous Sprint

When `<!-- AUTONOMOUS: true -->` in plan.md and user asked for full Sprint execution:

- Continue to next `pnpm run next-task` in the **same session** after each TASK ✅ + commit
- Only interrupt on decisions listed in plan or scope expansion (`⚠️` → **`sprint-plan`**)
- **MAX_LOOPS exhausted / chain stops → drop a handoff brief** (DLTM sprint09): every TASK's status re-verified on the spot, red-dot list, decisions pending (say whose they are), next steps + dependencies, session boundaries. The next session should not start from zero archaeology.

Cordis `@planrun/workflow` plugin provides session hooks (growth-init · run-start · turn-end guard · run-stop); **guard scripts remain the portable baseline** when the plugin is not mounted.

## Closeout

When all TASKs are DONE: update CHANGELOG if user-visible, archive notes to `.growing/archive/`, load **`release`** (v0.2).

**Closeout runs the FULL verify — `task-verify` green ≠ closeable** (DLTM: narrow per-task acceptance skips lint/format/static gates; debt stacks until the full gate explodes it — five independent sprints). Cross-cutting changes: their acceptance cells carry the full regression, not just the targeted cases. Delete your own TEMP/diagnostic probe blocks before committing; never commit a known red.
