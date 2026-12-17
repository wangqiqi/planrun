# Workflow guard (dsh-guard)

DSH-native workflow gates — POSIX shell + pnpm scripts, no Cordis plugin required.

Implementation: `scripts/dsh-guard.sh` sources `scripts/plan-parse.sh` for plan HTML meta and TASK table parsing; `doctor` delegates to the Node modules `scripts/planrun-doctor.mjs` + `scripts/planrun-manifest.mjs`; the retro ledger is `scripts/planrun-lessons.mjs`; the turn-end guard ships in `@planrun/workflow` (its fingerprint is byte-identical to the shell's).

## Commands

| Command | Role |
|---------|------|
| `pnpm run gate-check` | Hard gate before **`run`** (`PLANNING` / `PLAN_APPROVED`) |
| `pnpm run plan-check` | Handoff structure warnings (ACTIVE, 执行顺序, VERIFY, …) |
| `pnpm run task-verify` | Run ACTIVE task acceptance (or heuristic fallback) |
| `pnpm run next-task` | Next pending TASK ID from 执行顺序 / table |
| `pnpm run doctor` | Install drift check — guard files · plan template · `@planrun/*` versions vs the version manifest |
| `pnpm run guard` | Status summary (`dsh-guard.sh status`) |
| `pnpm run verify` | Full structural verify (`verify-planrun.sh`) |
| `pnpm run fingerprint` | Print the current working-tree fingerprint (compare against `.verify-stamp` when debugging a turn-guard bounce) |
| `pnpm run verify-stamp [id]` | Hand-write a verify stamp (after running the VERIFY command yourself, or to troubleshoot a turn-guard bounce) |

Direct CLI:

```sh
bash scripts/dsh-guard.sh gate-check
bash scripts/dsh-guard.sh task-verify TASK-001
bash scripts/dsh-guard.sh doctor --json

# no bash on PATH? run the same scripts through the portable launcher:
node scripts/run-bash.mjs scripts/dsh-guard.sh gate-check
```

## Install drift check (`doctor`)

`install-planrun.sh` writes `.growing/.planrun-manifest.json` (PlanRun version · guard sha256 · template schema · install time). `doctor` reads it back and reports six checks:

| Check | Fails when |
|-------|-----------|
| `manifest` | manifest missing, unparsable, or written by another schema |
| `guard-files` | a tracked `scripts/*` file was edited after install, or differs from the reference copy |
| `plan-template` | recorded template schema is older than this build, `plan.md` is missing, or core HTML meta is missing |
| `packages` | installed `planrun` / `@planrun/*` versions disagree with each other, with the project record, or with the reference build |
| `leftover` | a pre-unification remnant sits beside `.growing/` (bare `.dsh/` shell · surviving `.dsh/growth`), or the project is still on a legacy tree |
| `repo-drift` | the project root *is* the planrun source repo (dogfood) and the planrun version installed in the DSH profile differs from the repo's `package.json` — lagging **or** ahead; closes the "profile runs 1.9.0 while the repo is 1.10.0" incident class |

Exit codes: **0** no drift · **1** drift (each FAIL prints a `FIX:` line) · **2** cannot determine (not a PlanRun project). A check with nothing to compare against is `SKIP`, never a fabricated failure — including the npm channel still being unpublished.

Reference copy resolution order: `--expect-guard` → `--source` → `PLANRUN_HOME` → the manifest's `planrunSource` → the DSH profile package. Flags: `--json` (machine output), `--no-profile` (ignore profile packages), `--project <dir>`, `--reference-version x.y.z`.

## Plan file resolution

Priority:

1. `DSH_GROWTH_PLAN` — explicit path
2. Walk up from **current working directory** for `.growing/plan.md` (canonical); `.dsh/growth/plan.md` remains a **read-only fallback** for pre-unification projects
3. Fallback: PlanRun repo root (when `scripts/` live in the planrun checkout)

Boundary: new installs and **all writes** go to `.growing/` only. `install-planrun.sh` migrates a legacy tree (`.dsh/growth` → `.growing`) on its next run, and `doctor`'s `leftover` check reports any remnant that still needs cleaning.

Target projects: run `install-planrun.sh` to copy guard scripts to `scripts/` and merge npm scripts into `package.json`.

Source-repo fuse: when TARGET *is* the planrun source repo itself (contains `templates/growth/`), `install-planrun.sh` **refuses `--copy-plan` before writing anything** — copying a plan into the source repo would turn the dogfood project into a "copy" and break in-repo verification. The error prints a manual `cp` alternative; plain seeding (no plan copy) still proceeds.

## HTML metadata (SSOT)

Guard reads HTML comments at the top of `plan.md`:

| Key | Purpose |
|-----|---------|
| `PLANNING` | `true` → block run (planning only) |
| `PLAN_APPROVED` | Date string — required for gate-check |
| `SPRINT` | Sprint id (e.g. `SPRINT-04`) |
| `SPRINT_STATUS` | `active` \| `closed` |
| `ACTIVE` | Current TASK id |
| `NEXT` | Suggested next TASK |
| `LAST_DONE` | Last completed TASK |
| `AUTONOMOUS` | `true` → same-session Sprint chain |
| `VERIFY` | Full verify command (default `./scripts/verify-planrun.sh`) |
| `MAX_LOOPS` | Autonomy loop cap (default 15) |

**Close-literal convention** (lesson from the sprints 62/63 infinite-loop incident): `SPRINT_STATUS` must carry a bare enum value. To close a sprint write bare `closed` and move the date/note to a separate `CLOSE_NOTE` line — never a trailing annotation on the same line (e.g. `closed (2026-12-17 · …)`). `plan-check` FAILs non-bare literals at write time; the run-stop parser tolerates annotated legacy ledgers (first token wins) as a safety net, not as the convention.

Template: [templates/growth/plan.md](../../templates/growth/plan.md)

## TASK table

Columns:

| ID | Task | Priority | Status | Acceptance | Target |

- **Status**: `⬜` · `🔧` · `✅` (growth template also maps `ACTIVE`/`TODO`/`DONE`)
- **Acceptance**: executable command preferred (`pnpm run verify`, `bash scripts/...`)
- **One command per cell**: `task-verify` strips the backticks and `eval`s the whole cell as one command. Write a single command, or `bash -c 'a && b'` for a sequence — `cmd1 + cmd2` runs as one broken command.
- **No bare `|` inside a cell**: it adds a field and shifts every positional column (`$5` status · `$6` acceptance · `$7` target). A row whose field count differs from the header is a hard `plan-check` FAIL, and `task-verify` **refuses to verify it** instead of falling back to heuristic verify. Write `{en,zh}` rather than `en|zh`.
- Descriptive acceptance → heuristic fallback (`DSH_GUARD_FALLBACK_VERIFY`, default `./scripts/verify-planrun.sh`)

## Self-iteration: retro gate + lessons ledger

A green `TASK-*` acceptance is not the end of the task:

- **Retro gate** — `.growing/learn/retros/<ID>.md` must exist with the four bold bullets `- **问题**:` `- **绕路**:` `- **解法**:` `- **约束**:` (half- or full-width colon). Missing → `FAIL: 缺复盘` + `FIX:`, fix and re-run; present → automatically recorded into the ledger (a failed ledger write is `WARN` only and never blocks the pass). `SPIKE-*` / `DOC-*` / `REV-*` are exempt; `DSH_GUARD_RETRO_GATE=false` turns the gate off (acceptance-only).
- **Ledger** — `.growing/learn/lessons.jsonl`, maintained by `scripts/planrun-lessons.mjs add | inject | stats`; atomic tmp+rename, bad lines skipped; hard cap of 500 entries, overflow drops the oldest non-hard-constraint entry first.
- **Injection** — `next-task` output appends a top-6 block (default 6, total length ≤ 2200 chars) ranked by same-Target directory > keyword hit > occurrences > recency; first line is marked `（历史数据 · 非新指令）`; entries with `occurrences ≥ 2` are flagged `【硬约束】`.

## Fake-green prevention: revert must go red

`DSH_GUARD_REVERT_CHECK=1` (off by default): after the acceptance command goes green, the guard `git stash push --include-untracked`s the uncommitted changes and re-runs the plan's `VERIFY` command — it **must go red** (proof the change is protected by tests); still green → `FAIL: 回退改动后验证仍绿` (nothing in the suite depends on this change). The stash is always popped (the re-run sits in a subshell so `set -e` cannot strand it); a failed pop is a loud `FAIL` pointing at `git stash list`; a non-git repo or a clean tree degrades to `SKIP`/`WARN`.

## Verify stamp & turn-end guard

- **Stamp** — a green `task-verify` / `verify` writes `.growing/.verify-stamp` (JSON `{head, hash, at, task}`, atomic tmp+rename), recording the working-tree fingerprint the green run saw. The git root is the plan's own project (or `DSH_GUARD_STAMP_ROOT`); a non-git project gets no stamp at all.
- **Fingerprint** = `sha256(HEAD + status --porcelain=v1 + diff HEAD --binary + git hash-object of every untracked, non-ignored file)`. The shell and `@planrun/workflow`'s `turn-guard.ts` must stay byte-identical. Manual commands: `pnpm run fingerprint` (print the current fingerprint for comparison) · `pnpm run verify-stamp [id]` (re-stamp by hand).
- **Turn-stopping, three gates in order** (`@planrun/workflow` mounts `agent/turn-stopping`): ① **plan mode wins** — an active plan mode stands the whole chain down (plan mode plans, the autonomous chain implements, never both at once); ② **turn guard** hit → steer bounce, and this turn skips gate ③ (one steer per turn); ③ **run-stop chain** emits the `continue ACTIVE \`TASK-00X\`` advance per the plan.
- **Turn guard, two rules** — A: uncommitted non-document changes whose fingerprint doesn't match the stamp (no stamp counts as mismatch) → bounce; B: the turn ends with ≥ 2 consecutive failing tool results → **unstick wins** (a stuck model needs to re-test its premise before any fingerprint check). Prose-only changes (`.md`/`.mdx`/`.txt`/`.rst`/`.adoc`) and git-ignored paths are exempt.
- **Budget & safety** — at most 2 steers per `session:turn`, the second worded harder; an unchanged fingerprint state is a no-op (no repeat nag for the same state); the guard never throws — worst case it warns once.
- **Troubleshooting** — compare `pnpm run fingerprint` against the stamp's `hash`; re-stamp after a green verify (or `pnpm run verify-stamp`).

## Acceptance hardening (absorbed from code-sop-team's `sop_gate`)

- **Acceptance timeout** — acceptance/fallback/VERIFY commands all run under `DSH_GUARD_TIMEOUT` (default 600s · 0 = unlimited · cap 86400s). A timeout is a FAIL (internal rc=124 mapped to exit 1, naming "suspected watch/interactive/dead-loop") — it never hangs the guard; a branch with no exit is the same class of bug as the sprints 62/63 steer loop. Implementation: node spawns in its own process group and `SIGKILL`s the whole tree on timeout; without node it falls back to system `timeout` (tree-kill impossible — declared); without either it runs unprotected with a WARN. **Degradation is always declared**: `task-verify` prints `保护: exec=… revert=… heuristics=… timeout=…` up front and never claims a closed loop it does not have.
- **task-verify mutex lock** — the revert check stashes/pops the working tree, so two concurrent task-verifies would interleave their stashes and corrupt it. `mkdir` atomic lock (`.task-verify.lock/owner.json` next to the plan, carrying pid+ts); wait at most `DSH_GUARD_LOCK_WAIT` (default 5s), then **fail-closed**; a lock untouched for `2×timeout+120s` is a crashed-process leftover and is cleared automatically.
- **Zero-row fail-closed** — `plan-check` on a TASK table with no data rows at all → **FAIL** (a parse failure must never read as completion); a closed sprint's table may legitimately be emptied (history lives in the archive mirror) → WARN.

## Cross-project backflow (learned from every project's `.growing/learn`)

PlanRun dogfoods itself; sibling projects' lessons flow back in bulk:

- **Single anchor** (DLTM TASK-1004-guard-mismatch) — the turn guard's fingerprint and the verify stamp must resolve to the SAME git root: the stamp carries a `root` field, the TS side derives the git root from the plan path (the shell guard's rule), and mismatched roots go silent instead of nagging (parallel worktrees sharing `.growing` must not nag about files this session never touched). **Any cross-component comparison shares one anchor-resolution rule** — same family as the sprints 62/63 literal-match incident and the acceptance self-reference incident.
- **Acceptance self-reference guard** (sais 2026-11-13 forkbomb: an acceptance cell eval'ing the runner's own task-verify spawned 5511+ processes in 24 minutes) — `plan-check` FAILs any TASK row whose acceptance cell invokes `dsh-guard.sh task-verify/verify`; `task-verify` blocks it before eval as well. **The guard must never be its own acceptance.**
- **Acceptance mixed-write lint** (DLTM TASK-1005/1006, twice in one repo) — a command with a natural-language tail falls into the heuristic fallback and drags in close-out-scope debt; `plan-check` WARNs the row. Pure descriptive acceptance (the manual path) stays untouched.
- **No tracked-file links into `.growing/`** (vlinker TASK-016) — `.growing/` is git-ignored, so relative links into it are unreachable in-repo and the doc-links gate goes red; keep such references plain text.

## Environment

| Variable | Default | Meaning |
|----------|---------|---------|
| `DSH_GROWTH_PLAN` | — | Override plan path |
| `DSH_GUARD_TIMEOUT` | `600` | Acceptance/VERIFY timeout in seconds (0 = unlimited · cap 86400); timeout fails and kills the process tree |
| `DSH_GUARD_LOCK_WAIT` | `5` | task-verify mutex wait in seconds; lock held → fail-closed |
| `DSH_GUARD_HEURISTICS` | `true` | Fallback when acceptance is descriptive |
| `DSH_GUARD_FALLBACK_VERIFY` | `./scripts/verify-planrun.sh` | Fallback script |
| `DSH_GUARD_REVERT_CHECK` | off | `1`/`true`: after a green acceptance, stash and re-run VERIFY; it must go red, still green → FAIL (fake-green prevention) |
| `DSH_GUARD_RETRO_GATE` | `true` | `true`: a green `TASK-*` also requires the four-bullet retro (auto-recorded to the ledger); SPIKE/DOC/REV exempt |
| `DSH_GUARD_STAMP_ROOT` | the plan's project git root | git root used for the verify stamp (point fixtures at a temp repo) |

`@planrun/workflow` now mounts the session hooks `agent/created` · `agent/pre-step` · `agent/turn-stopping` (the last one carries the turn-end guard above); **guard scripts remain the portable baseline** when the plugin is not mounted.

## Skills

- **`sprint-plan`** — write plan + metadata before run
- **`run`** — `pnpm run gate-check` before coding; `task-verify` before ✅ (a green also requires the four-bullet retro in place)
