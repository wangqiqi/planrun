# Changelog

## [1.12.0] - 2026-12-17

### Added

- **Cross-project learn backflow** — hardened from sibling projects' `.growing/learn` ledgers
  (DLTM · sais · vlinker), each with regression coverage:
  - **Single anchor for the turn guard** (DLTM TASK-1004-guard-mismatch) — the verify stamp now
    carries the git root it was computed against (`root` field); the TS turn guard resolves the
    fingerprint root from the plan path (the shell guard's rule) and stays silent when a stamp
    covers a different worktree — parallel worktrees sharing `.growing` no longer nag about
    files this session never touched. Legacy root-less stamps keep the old behavior.
  - **Acceptance self-reference guard** (sais 2026-11-13 forkbomb: an acceptance cell eval'ing
    the runner's own task-verify spawned 5511+ processes in 24 minutes) — `plan-check` FAILs any
    TASK row whose acceptance cell invokes `dsh-guard.sh task-verify/verify`, and `task-verify`
    blocks it before eval. The guard is never its own acceptance.
  - **Acceptance mixed-write lint** (DLTM TASK-1005/1006, twice in one repo) — a command with a
    natural-language tail falls into the heuristic fallback and drags in close-out-scope debt;
    `plan-check` WARNs the row (pure descriptive acceptance stays untouched).
  - **Skills + docs** — sprint-plan gains acceptance-cell discipline (one executable chain, no
    guard self-reference, cover every close-out gate surface); release gains flake
    fix-or-disclose; docs gain the single-anchor/self-reference/mixed-write rules and the
    no-tracked-links-into-`.growing/` rule (vlinker TASK-016).

- **Acceptance hardening absorbed from code-sop-team's `sop_gate`** — three borrowed robustness
  rules for the guard gates, each with a `guard-fixtures.sh hardening` regression (7 cases):
  - **Acceptance timeout + process-group kill** — acceptance/fallback/VERIFY run under
    `DSH_GUARD_TIMEOUT` (default 600s · 0 = unlimited · cap 86400s). A hung command (watch mode,
    interactive prompt, dead loop) now FAILs instead of holding the guard forever; node spawns in
    its own process group and SIGKILLs the tree on timeout, degrading loudly (declared, never
    silent) when neither node nor system `timeout` exists. `task-verify` prints its protection
    state up front — a degraded gate says so and never claims a closed loop.
  - **task-verify mutex lock** — the revert check's stash/pop dance can no longer run concurrently
    with itself: `mkdir` atomic lock next to the plan, `owner.json` pid+ts, wait at most
    `DSH_GUARD_LOCK_WAIT` (default 5s) then fail-closed; locks untouched past `2×timeout+120s`
    self-clear as crashed-process leftovers.
  - **Zero-row fail-closed** — `plan-check` FAILs a TASK table with no data rows (a parse failure
    must never read as completion); a closed sprint's emptied table WARNs instead.

- **Guard hardening waves — acceptance integrity & plan structure (backflow T1-T10)** — mined
  from sibling ledgers (DLTM · sais · vlinker · OpenAudio), each with `guard-fixtures.sh hardening`
  regressions:
  - Acceptance whitelist grows `node`/`vitest`/`test`/`sh`/`uv run`; a cell matching no prefix now
    DECLARES it (WARN) instead of silently falling through to the broad VERIFY fallback — planrun's
    own tests are `node --test`, one typo away from stamping an acceptance that never ran.
  - `GUARD_TIMEOUT_JS` spawns under `set -o pipefail`, matching the eval path — the timeout and
    normal paths no longer disagree about a trailing `| tail`.
  - plan-check lints: backtick pairs ≠ 1 FAIL, `|| true` FAIL, trailing `| tail|head|grep` WARN,
    acceptance path tokens vs existing top dirs WARN, multiple `cd` WARN.
  - TASK header column order validated against the template (zh/en aliases; extra columns append
    after Target) — a consistently wider table used to sail through the shape check while
    positional parsing shifted globally (DLTM SPRINT-57/63).
  - Task-retention guard: worktree plan vs HEAD diffed by task id on the plan's own git root; a
    vanished open task row FAILs, ✅ conversion is progress, removals need `DSH_GUARD_TASK_DROP=1`.
  - The template's verify placeholder is an explicit `<...>` that plan-check FAILs until filled.
  - planrun-lessons dedupe keys on id + sprint (vlinker: ids reset per sprint; a pure-id key
    silently skipped five records and overwrote a flat retro); retro_gate FAILs a cross-sprint
    ledger collision unless provenance is confirmed (`DSH_GUARD_RETRO_CONFIRM=1`); a manual
    verify-stamp without a retro DECLARES 学习环断裂 instead of silently breaking injection.
  - Acceptance-window drift guard: task-verify fingerprints the plan's git root before/after the
    acceptance command; a mismatch invalidates the round (DLTM TASK-006: a pre-written next-task
    file collected mid-acceptance burned 12 minutes). `DSH_GUARD_DRIFT_CHECK=false` exempts
    deterministic artifact regenerators.

- **doctor: runtime health + acceptance coverage (backflow Tier 3 E1-E4)** — plugin import smoke
  (boot green ≠ plugin alive: count surface → import smoke → suspect code), dangling-symlink walk
  (depth ≤ 6, cap 8), stale flat-retro collision check (only when the id is a current plan task and
  the ledger sprint differs), and an informational acceptance-coverage report — test assets whose
  basename never appears in the plan; humans decide wiring vs exemption. Doctor now runs 8 checks.

- **CI: e2e gate + gate-reachability audit (backflow T11)** — verify.yml gains an e2e job that
  BUILDS the harness CLI (clone-only would silently SKIP exit 0) and runs verify:e2e against it;
  continue-on-error until one green run, then promote. `verify-ci-workflow.mjs` audits every
  `scripts/verify-*.sh` for reachability — automatic (CI / verify chain), documented (publish docs /
  skills), or orphan-FAIL; `verify-release.sh` wired into the publish docs. Result: 8/8 gates
  reachable.

### Changed

- **Skills + turn-guard discipline (backflow Tier 2 D1-D10)** — run: baseline re-check before
  starting, acceptance-window freeze row, delegation contract (five essentials · autopsy-not-restart
  · final-message-body rule), parallel-dispatch discipline (lead stamps for everyone; subagents never
  git/task-verify), land-on-disk + service-pid discipline, MAX_LOOPS handoff brief, closeout = FULL
  verify; release: tag hygiene (global ref space via `sort -V`, lineage check, three-source
  reconciliation, fixed commit→verify→stamp→tag order, CHANGELOG-in-commit) and the flake evidence
  chain (signature + isolated re-run + code exclusion; timeout bumps forbidden); sprint-plan:
  single-prefix principle, quoted globs, real entry chain, task ids not reused across sprints,
  non-Node projects run the guard as plain bash; turn-guard steer text teaches the 'not mine' exit —
  verify with git status, declare skip, never 'fix' files you never opened.

### Fixed

- **Death loop on close note ended — terminal-guard hardening (INC-6263)** — sprints 62/63:
  SPRINT_STATUS carried a trailing close note (`closed（2026-12-17 · …）`); the strict
  `=== 'closed'` match silently failed, the run-stop terminal guard never fired, and every steer
  re-triggered turn-stopping — 13 rounds in 62, a full loop in 63. `run-stop`'s MAX_LOOPS is now
  one-shot (hand off once at the cap, silent past it — a branch that steers every turn past the cap
  is an infinite loop by construction); the plan parser normalizes SPRINT_STATUS to its first token
  (regression tests feed the exact literals that broke the guard); the shell guard mirrors the
  normalizer and plan-check FAILs non-bare SPRINT_STATUS literals at write time (bare `active|closed`
  only, close notes move to a CLOSE_NOTE line); docs + plan template pin the convention.

## [1.11.0] - 2026-12-02

### Changed

- **Early-prototype references scrubbed repo-wide** — planrun is standalone DSH-native and no
  longer mentions the early IDE prototype: docs, bundled skills, and this changelog's
  historical entries are reworded; the verify guard's forbidden-token scan drops the legacy
  growth-path token (the `AskQuestion` / `runner.sh` retirement bans stay).

### Removed

- **Legacy early-growth fallbacks and auto-migration** — the earliest untracked growth stub is
  no longer detected, read, or migrated by `install-planrun.sh`, the runtime growth-path
  resolver, the guard's plan candidate list, or doctor/manifest; projects still carrying it
  move it to `.growing/` by hand. `doctor`'s leftover check reports only `.dsh/` remnants.

## [1.10.3] - 2026-12-02

### Changed

- **Single merged bundle patch per install surface** — the former `cordis.patch.yml` +
  `presets.patch.yml` pair (a `dsh.bundle.patch` array) is now merged into one generated
  `cordis.patch.yml` each for the root git channel and `@planrun/bundle`: hand-written
  base rows first, the four generated agent-preset rows after. `dsh.bundle.patch` is a
  single non-empty string again, which the catalog static review
  (imsai-sh/awesome-deepseek-harness-plugins) requires — the DSH runtime accepts an array
  too, so install semantics are unchanged (patch rows still apply in the same order;
  proven by `verify:github` e2e through the real composer). Base rows live in
  `cordis.base.patch.yml`; `scripts/gen-presets.mjs` writes both merged files and
  `--check` guards staleness. `verify-planrun.sh` now fails on a stale
  `presets.patch.yml` and on a `dsh.bundle.patch` that regresses to an array.

## [1.10.2] - 2026-11-27

### Fixed

- CI: the lessons-injection guard fixture now measures output length with JS
  `String.length` instead of bash `${#out}`, which counts bytes under the C
  locale and made `verify (windows-latest)` fail on every push since v1.10.0
  while ubuntu/macOS stayed green. Repo-internal test fix; no product change.

## [1.10.1] - 2026-11-27

### Docs

- `docs/{en,zh}/workflow-guard.md` now covers the full v1.10.0 guard capability set:
  the six-check `doctor` (including the new `repo-drift` check and the install fuse),
  the retro gate, the lessons ledger + ranked `next-task` injection,
  revert-must-go-red (opt-in fake-green check), and the verify-stamp + turn-end
  steering guard (with `fingerprint` / `verify-stamp` aliases and the `DSH_GUARD_*`
  environment matrix). Deployed to znza.top/planrun/ via docs.yml and verified live.

## [1.10.0] - 2026-11-27

### Added

- **`doctor` leftover check** — reports pre-unification growth remnants next to `.growing/`
  (bare `.dsh/` shell · surviving `.dsh/growth`, and un-migrated legacy trees)
  with a `FIX:` line. Guard fixture matrix gains three cases:
  `leftover-shell` · `leftover-coexist` · `legacy-only`.
- **`doctor` repo-drift check (sixth check)** — when the project root *is* the planrun source
  repo (dogfood), the repo's own `package.json` version is the mandatory reference: a profile
  with an installed planrun older than the repo is drift → FAIL with a `FIX:` line (reinstall
  the bundle). A fixture simulates a stale profile.
- **Lessons ledger** (`scripts/planrun-lessons.mjs`, mirrored in `templates/growth/scripts/`) —
  per-project `.growing/learn/lessons.jsonl` with `add` / `inject` / `stats` subcommands:
  atomic tmp+rename writes, bad-line skipping, 500-entry cap, per-lesson occurrence counts used
  for ranking. The byte-identical manifest grows to five files (guard `cmp` · `TRACKED_FILES` ·
  install copy list).
- **Retro gate on `task-verify`** — after acceptance passes, `TASK-*` tasks must carry
  `.growing/learn/retros/<ID>.md` with the four bullets (问题 / 绕路 / 解法 / 约束); missing →
  FAIL + FIX, present → the task's lesson is auto-appended to the ledger. SPIKE / DOC / REV
  tasks are exempt.
- **Next-task lesson injection** — `task-verify` output now opens with the top 6 lessons ranked
  same-target-directory > same-project > keyword > occurrences > recency, capped at 2200 chars
  and marked 「历史数据 · 非新指令」; a lesson with occurrences ≥ 2 gets a hard-constraint line.
  Only active when the ledger exists, so parity with ledger-less projects is preserved.
- **Revert-must-go-red (fake-green guard)** — opt-in via `DSH_GUARD_REVERT_CHECK=1`: after
  acceptance goes green, `task-verify` stashes the uncommitted changes and re-runs VERIFY, which
  must go red; still green → FAIL 「测试不保护这个改动」, and the stash is always popped. A
  `fake-green` fixture covers both branches.
- **Verify stamp + turn-end guard** — `dsh-guard.sh` gains `verify-stamp [id]` and
  `fingerprint` subcommands (plus `DSH_GUARD_STAMP_ROOT` override); `task-verify` green and
  project-tree `verify` green now write `.growing/.verify-stamp` (tmp+rename) — JSON
  `{head, hash, at, task}` where `hash` = sha256 over `git rev-parse HEAD` + porcelain status +
  `git diff HEAD --binary` + `hash-object` of every untracked non-ignored file.
  `@planrun/workflow` rewires `agent/turn-stopping` into a three-gate chain (plan-mode
  stand-down → turn guard → run-stop) that steers the agent back when (A) uncommitted
  non-prose changes are not covered by a fresh stamp, or (B) the turn trails two consecutive
  tool failures (unstick wins over evidence). Budget: ≤ 2 steers per `session:turn`, no
  re-nudge when nothing changed, second nudge harder-worded; prose-only, gitignored, and
  non-git trees are exempt; the handler never throws (warn-once logging).
  `pnpm run fingerprint` / `pnpm run verify-stamp` aliases added at the root. Guard fixture
  suite grows 65 → 76 (the `verify-stamp` case checks determinism, that tracked / untracked /
  HEAD moves move the fingerprint, that `.growing/`-only changes do not, auto-stamping, and
  non-git behaviour); workflow tests grow 21 → 35, including shell/TS fingerprint parity. The
  stamp contract and the three gates are documented in the new `packages/workflow` README and
  in a new `docs/en/workflow-hooks-map.md` section.

### Changed

- **`.growing` is now the documented canonical growth path** — stale comments/usage that called
  `.dsh/growth/` the primary location are reworded in `planrun-manifest.mjs`,
  `planrun-doctor.mjs`, `copy-templates.mjs`, and the en/zh docs. Boundary: new installs and
  **all writes** go to `.growing/` only; `.dsh/growth/` stays a **read-only fallback** for
  pre-unification projects, which `install-planrun.sh` auto-migrates on its next run.
- **README verified-scope sections (en + zh)** — a four-dimension table (install channel ·
  platform · DSH version · Node) separating what is verified from what is not, plus a
  「known unverified」 list: the npm channel is unpublished, Win/macOS interactive sessions,
  DSH versions past the current rc line, and offline/air-gapped installs (runtime deps are
  fetched from the registry at install time).
- **13 stale "current release" doc references** bumped from `#v1.9.2` to `#v1.9.3` across
  `README.md`, `README.zh.md`, and `docs/{en,zh}/{install,publish,quickstart,subagents}.md`.
- **`run` skill task loop** gains a turn-guard row: how to answer a steer — `pnpm run
  fingerprint` to compare against the stamp, `verify-stamp` to re-stamp after a green verify.

### Fixed

- **`install-planrun.sh --copy-plan` can no longer overwrite the planrun source
  repo's own active plan** — when the resolved target *is* the planrun source repo
  (detected by `templates/growth/`), the installer now refuses `--copy-plan` before
  any write and prints the manual-`cp` alternative; plain seeding (no `--copy-plan`)
  still passes. Regression fixtures (`install-fuse`) cover both branches.

### Removed

- **Early-prototype IDE pack dropped from this repo** — PlanRun is DSH-native: the bundle
  ships from `packages/*` (skill-provider · workflow · bundle-planrun) and nothing in the DSH
  install path reads the pack. The pack (rules · skills · agents · templates · IDE adaptors)
  now lives in its own repo; README/docs/bundled skills that pointed at pack paths inside this
  checkout are reworded to the separate mother repo. The pack's ignore file and the legacy
  untracked early-growth working-copy stub are removed with it; guard/install scripts keep
  their read fallbacks for older user projects.
- **Leftover empty `.dsh/` directory in the repo root** — residue of the pre-unification install
  (its contents were `mv`'d to `.growing/`, the empty shell stayed). `.gitignore` now ignores
  `.dsh/` wholesale instead of only `.dsh/growth/`, so a stray remnant can never reappear as an
  untracked file.

## [1.9.3] - 2026-11-11

### Fixed

- **DSH 0.2 compatibility: the four `planrun*` agent presets no longer mount** — they were
  written against DSH 0.1-era surfaces and broke on DSH 0.2 (`0.2.2-rc.1`), which the shipped
  `planrun` bundle still resolves:

  - `@deepseek-ai/dsh-tool-subagent` removed the per-tool `persona` and `toolFilter` config and
    throws at mount time (`persona is no longer supported`), so `subagent_review` /
    `subagent_spike` / `subagent_ship` never activated. Each named tool now selects its child
    preset with `agentPreset: planrun-{review,spike,ship}`; the readonly guarantee (no
    write/bash/delegation rows) lives in those presets' plugin lists instead.
  - `@deepseek-ai/dsh-tool-subagent-control/list-agents` is no longer a subpath export — the
    control plugin registers `list_agents` (with `send_message` / `interrupt_agent`) from its
    main entry, so the extra insert row was dropped.
  - `{{cwd}}` is no longer a prompt variable (only `provider` / `model` interpolate strictly);
    the working directory is injected by the host as the `working-directory:current` context
    section, so the persona suffix no longer references it.
  - `backgroundMode` / `enableRunInBackground` config keys are gone; continuability now follows
    the spawn provider's capability.

  `scripts/verify-planrun.sh` now fails on the retired keys and the retired variable token, so
  a future DSH rename cannot silently reintroduce them.

### Changed

- **`verify-plugin-e2e.sh` smoke import** — the throwaway-profile smoke script now lives inside
  the profile instead of the work root, so `@planrun/skill-provider` resolves through the
  profile's `node_modules` (ESM resolves beside the importing file, not the process cwd). The
  catalog assertion (shared `SKILL_COUNT` manifest, `master` body) now actually runs.
- **`pack-local.sh` rewrites `workflow`'s own `@planrun/skill-provider` range** — `@planrun/workflow`
  resolves `@planrun/skill-provider/config/roles.json` through `createRequire`, so its
  `workspace:^` dependency must become `file:../skill-provider` in the staged layout; the new
  staging guard otherwise aborts the e2e with `workflow/package.json 仍含 workspace: 协议`.
- **docs/{en,zh}/subagents.md** — delegation table now documents the child-preset mapping and
  current tool parameters (`description` / `prompt`); retired `label` / `run_in_background`
  examples replaced.

## [1.9.2] - 2026-10-28

### Changed

- **Growth 目录统一到 `.growing/`** — `install-planrun.sh`、`@planrun/workflow`、`dsh-guard`、doctor/manifest
  与 28 个 bundled skills 均以 `.growing/` 为写入真源；`.dsh/growth/`
  保留只读回退，安装时自动迁移到 `.growing/`（**不会**在 `git pull` 时改你本机 growth 目录）。

## [1.9.1] - 2026-10-28

### Changed

- **Growth pack layout synced from the mother repo** — harness pack layout, growth coordinates
  moved to `.growing/` (installer migrates the legacy early-growth directory), refreshed hooks,
  verify gates, and templates. PlanRun continues to ship the same DSH bundle; this bump aligns
  the in-repo SOP with the current mother template.

### Added

- **`doctor` proves what an install actually is.** `install-planrun.sh` now records
  `.dsh/growth/.planrun-manifest.json` (PlanRun version · guard sha256 · template schema ·
  install time), and `pnpm run doctor` reads it back to report whether the installed guard
  scripts, the growth template, the installed `planrun` / `@planrun/*` packages and that
  record still agree. Exit codes are `0` no drift · `1` drift · `2` cannot determine; every
  FAIL prints a `FIX:` line, and a check with no reference to compare against is `SKIP`
  rather than a fabricated failure — the unpublished npm channel must not read as drift.
  This closes the gap that started the sprint: a DSH profile running 1.9.0 alongside 1.8.1
  guard scripts had no way to say so. Covered by seven new guard fixtures
  (`guard-fixtures.sh doctor`) and the `verify:dogfood` install-seed check.

### Fixed

- **A finished sprint no longer steers the session forever.** `buildRunStopSteer` had no
  terminal state: a plan carrying `<!-- SPRINT_STATUS: closed -->` with no pending tasks still
  returned a steer on **every** `agent/turn-stopping` — and every steer starts another turn.
  The session therefore looped endlessly, first on "sprint complete — verify, archive,
  reconcile plan", then, once `loopCount` reached `MAX_LOOPS`, on "MAX_LOOPS=… Review plan and
  continue manually" with no way out. The prototype pack's `run-stop.sh` hook guards exactly this with
  `plan_autonomous_chain_idle`, placed **before** the MAX_LOOPS branch ("避免收尾后反复
  followup"); the TS hook never had that guard, and `PlanSnapshot` had no `SPRINT_STATUS`
  field to test. `run-stop` now returns `undefined` for `closed` + zero pending, ahead of the
  MAX_LOOPS check, so a live chain is still capped while a finished one goes quiet. Covered by
  six tests, including 20 consecutive turn-stops on a closed plan producing zero steers.

- **A TASK row whose field count drifts from the header now fails closed.** A bare `|`
  inside a cell (`docs/en|zh`) added a field and shifted the positional columns, so
  `task-verify` read the status cell as the acceptance, skipped the executable-command
  branch and reported a passing heuristic fallback — "acceptance never ran" read as
  "passed". `plan-check` had only looked for *missing* columns (`NF < 8`) and let the extra
  one through. Both now compare every row against the header: `plan-check` prints the line,
  the TASK id and the field counts, and `task-verify` refuses to verify that row instead of
  guessing which column was meant. Covered by the `table-shape` guard fixtures.

- **All four planrun agent presets showed 「加载失败」 in the DSH Web UI.** The
  `@deepseek-ai/dsh-tool-fs-search` row omitted `sampleOverCapGlobResults`, which the plugin
  declares as `z.boolean().required()` — no default. Every preset naming it therefore failed
  to mount with `invalid config: $.sampleOverCapGlobResults missing required value`, and the
  registry reported the whole preset as broken. The row now passes `false` (keep the
  modification-time head page rather than sampling across top-level entries).
  `pnpm run verify` gained `verify-preset-required-config.mjs`, which scans the preset sources
  for the required config keys of every tracked `@deepseek-ai/*` plugin, so the next such
  drift fails the build instead of the UI.

- **The macOS verify job and the docs workflow went red on every push.** Three causes, all of
  them silent-failure shaped. `guard-fixtures.sh` interpolated a variable directly before a
  full-width character (`$RC）`), and bash 3.2 folds those bytes into the variable name, so
  `set -u` killed the fixture matrix on macOS only. `planrun-manifest.mjs` and
  `planrun-doctor.mjs` decided whether they had been invoked as a CLI with a path `resolve()`
  comparison; the ESM loader canonicalizes module URLs while `process.argv[1]` keeps the path
  as typed, so behind a symlink (`/var` → `/private/var` on macOS) both exited 0 having done
  nothing — the install wrote no manifest and `doctor` reported a clean project it had never
  inspected. They now compare real paths, and a `path-canon` fixture covers it. Separately,
  `docs.yml` pinned pnpm 9 while the root manifest requires pnpm `>= 10`, so `pnpm install`
  aborted before VitePress ever ran; it now pins pnpm 11 like `verify.yml`.

## [1.9.0] - 2026-10-09

### Fixed

- **The plan gates could not fail** — four independent holes let a plan pass that should have
  blocked. `PLAN_APPROVED: (none)` (the placeholder the shipped templates carry) is a non-empty
  string, so `gate-check` reported `OK: PLAN_APPROVED=(none)`; a task id with no table row made
  `plan_task_row_field`'s pipeline return 1 under `set -euo pipefail`, killing `task-verify` with
  exit 1 and *zero output*; `plan-check` printed its `FAIL:` lines and then returned 0, so the
  documented handoff gate could not block; and `task-verify` reported `SKIP` with exit 0 when its
  heuristic fallback verify had actually failed — "verify never ran" read as "verify passed".
  `(none)` is now normalized to unset in both the shell and TypeScript parsers, the row lookup is
  awk-based and reports a missing row, `plan-check` exits non-zero on a hard failure, and a failed
  fallback propagates its exit code.
- **`pnpm run verify` did not run on Windows** — `verify-planrun.sh` aborted at the persona check
  because `python3` resolves to the Microsoft Store stub there (exit 49, every later check skipped);
  POSIX `$ROOT` was embedded inside `node -e` script text (Node resolves `/e/repo/...` against the
  current drive root); `core.autocrlf` made `gen-presets --check` report a false "stale"; and
  `pnpm run verify` / `verify:publish` / `verify:dogfood` used bare `./scripts/x.sh` paths, which
  cmd.exe cannot execute. The checks now use `node`, pass paths as argv, normalize CRLF before
  comparing, ship a `.gitattributes` that keeps sources LF, and name `bash` explicitly.
- **The registry channel lost the growth seed and the persona catalog** — `@planrun/workflow`
  resolves `templates/growth` by walking up three levels, which only works for the `github:`
  channel; an npm install therefore never seeded `.dsh/growth/plan.md`. It also found
  `roles.json` only when both scoped packages sat side by side, so an isolated layout silently
  dropped the persona hint. The build now copies the templates into the package, both are
  resolved package-relative (`createRequire` for the catalog), and the dependency is declared.
- **`verify-publish.sh` could not fail on a packed `workspace:` range** — it only inspected the
  source manifest and the tarball's entry names, and an unguarded `npm pack` aborted the script
  before its own error branch. It now packs with `pnpm pack` (the only packer that rewrites
  `workspace:^`), reads the packed manifest through a POSIX tar path, and asserts on real content.
- **`bash` on `PATH` was a hard requirement, and on Windows it was often the wrong `bash`** —
  every npm entry script now runs through `scripts/run-bash.mjs`, which probes for a shell that
  actually starts (`<shell> -c "exit 0"`), skips the `%LOCALAPPDATA%\Microsoft\WindowsApps`
  Store alias, consults `HKLM\SOFTWARE\GitForWindows\InstallPath` when Git is installed but not
  exported to `PATH`, falls back to WSL with a `/mnt` path mapping, and says *why* it failed —
  "found but could not start" is now distinct from "not installed". Nested `bash` calls inside the
  verify scripts use the resolved `$BASH` instead of relying on `PATH`.
- **Bundled skills linked outside their own package** — 23 markdown links used
  `../../../../docs/...` / `templates/...`, which resolve in the repo but point at
  `<profile>/node_modules/docs/...` once `@planrun/skill-provider` is installed from npm. They now
  point at the published docs site, at the in-project `.dsh/growth/...` path, or describe the
  target inline. A dangling `**plan**` skill name (renamed to `sprint-plan`), the retired
  `session-start` hook name, two citations of a non-existent `docs/library-index.md`, a
  legacy growth-path literal in a bundled Python script, and a plan template that hardcoded
  `pnpm run verify` for arbitrary projects are fixed with it.
- **`plan` parsing drifted between the two implementations** — the shell walk of the
  `**执行顺序**` line skipped the `SPIKE-`/`DOC-`/`REV-` filter the TypeScript parser applies,
  `**Done when:**` (the shipped template's spelling) was invisible to the closed-sprint check,
  `pending` printed two `0`s, and `VERIFY: (none)` produced a bash syntax error. A shared fixture
  matrix now drives both parsers over the same plans and fails when they disagree.
- **The doc-link guard could not see packaging-only breakage** — it resolves links in-repo, so a
  link that escapes a published package looked valid. It now fails when a file inside
  `packages/*` links outside that package.

### Changed

- **Core workflow skills are model-invocable** — all 28 bundled skills shipped
  `disable-model-invocation: true`, so the model could never load one and the documented
  "load skills by situation" flow only worked when a user typed the name. `master`, `sprint-plan`,
  `run`, `review`, `debug`, `test`, `delivery` and `release` now opt in; tool skills stay
  user-only on purpose, and `verify-planrun.sh` asserts the split.
- **One `emit-js` implementation instead of three** — the per-package copies were hand-maintained
  and could drift; `scripts/emit-js.mjs` runs from a package directory, removes stale output that
  `tsc` leaves behind, and every package's `files` now uses `lib/**/*.js` so a nested emitter
  cannot be silently dropped from the tarball.
- **CI is a gate on three operating systems** — the workflow matrix is now
  `ubuntu-latest` / `windows-latest` / `macos-latest`, `pnpm run verify` blocks, and the
  `continue-on-error` on the build step is gone. `scripts/verify-ci-workflow.mjs` keeps it that way.
- **Distribution docs match reality** — the npm channel is marked unpublished (all three packages
  404 on `registry.npmjs.org`), the GitHub tag is the documented install path and is pinned
  everywhere, and the example profile no longer re-inserts a plugin its own bundle already mounts.
- **The bundled skill catalog lives in one place** — `scripts/skills-manifest.mjs` feeds the
  verify scripts, so adding a skill no longer means editing the same 28-name list in three files.

### Added

- **`scripts/guard-fixtures.sh`** — a 17-case regression matrix (`bad-plan`, `fallback-fail`,
  `backtick-acc`, `parity`) for the gates, wired into `pnpm run verify`
- **`scripts/run-bash.mjs`** — cross-platform POSIX-shell launcher used by every npm entry script
- **`scripts/verify-ci-workflow.mjs`** and **`scripts/skills-manifest.mjs`** — CI and catalog guards
- **`DSH_GUARD_EXEC`** — `false` prints the acceptance/VERIFY command instead of `eval`-ing plan
  text; an acceptance cell wrapped in backticks (the template's own spelling) is now recognized

## [1.8.2] - 2026-09-30

### Fixed

- **Injected context made the stored session unloadable** — `createUserMessage` in
  `packages/workflow/src/dsh-shim.ts` returned `{ content, source }` only, so every message
  PlanRun injected (the persona hint at `agent/created`, and the plan-mode / run-start blocks)
  was persisted as a `user/message` event with no `id` and no `role`. DSH validates a
  `user/message` event's data as an *identified* message (`assertMessageEventShape` in
  `@deepseek-ai/dsh-session`), so the whole session failed to load with
  `lacks an identified message` — the user could no longer open that conversation at all.
  The shim now mirrors DSH's own factory (`createUserMessage` in `@deepseek-ai/dsh-llm`,
  which fills in `role: 'user'` and mints an `id`): it spreads the input and adds
  `role: 'user'` plus `id: globalThis.crypto.randomUUID()`. The `UserMessage` interface
  declares both fields, so a future regression fails to compile rather than silently
  producing unloadable sessions.

## [1.8.1] - 2026-09-29

### Fixed

- **PlanRun's autonomous chain fought DSH plan mode** — with `AUTONOMOUS: true` the workflow
  plugin injected "load `run`: gate-check → implement → commit" at `agent/created`, and steered
  the same at `agent/turn-stopping`, while plan mode's policy is "explore and plan, do not
  implement". PlanRun now reads `ctx.planMode` through `ctx.get` (optional lookup, so profiles
  without `@deepseek-ai/dsh-plan-mode` still mount the plugin) and stands down whenever plan mode
  is active or a `/plan` selection is still pending: `agent/created` injects a "paused for DSH
  plan mode" block instead of the chain, and `agent/turn-stopping` never steers. Leaving plan mode
  resumes the chain — no configuration needed.

### Added

- **`packages/workflow/tests/workflow.test.mjs`** — five cases for the stand-down (active ·
  pending selection · service absent · lookup failure) plus existing steer chaining; `pnpm run
  verify` now runs them via `pnpm --filter @planrun/workflow run test`
- **Command-surface guard widened** — the bundled-skill name check covers the whole `/` palette
  (`file` · `goal` · `plan` · `feedback` · `compact` · `permission` · `model` · `export`) so a
  future skill cannot silently be shadowed by a host command

### Changed

- **docs/{en,zh}/naming.md** — new "DSH `/plan` vs PlanRun `sprint-plan`" section: different
  scopes, different artifacts, and a shared `/name` resolving to the host command first
- **docs/{en,zh}/workflow-hooks-map.md** — the rename note had split the hooks table in two (a
  blockquote between table rows); moved below the table and documented the plan-mode stand-down
- **README** · **README.zh** — state that `/plan` and `sprint-plan` are different scopes rather
  than alternatives, and that the autonomous chain stands down under plan mode

## [1.8.0] - 2026-09-29

### Added

- **GitHub-install channel** — the repository root is now itself a DSH bundle
  (`dsh.bundle.patch` = `cordis.patch.yml` + `packages/bundle-planrun/presets.patch.yml`), so
  `dsh plugin --profile web add "github:wangqiqi/planrun#v1.8.0"` works without npm. The root
  patch uses paths relative to itself, which DSH turns into `file://` URLs, so no registry
  lookup and no `workspace:^` resolution is involved.
- **Committed runtime for the git channel** — `packages/*/lib/*.js` are now tracked (runtime
  entry points only; declarations and maps stay ignored) and the root declares no `prepare`, so
  a git install runs **no build script**: no `allowBuilds` permission and no local toolchain.
  `yaml` becomes a root dependency so the installed provider can parse skill frontmatter.
- **`scripts/verify-lib-sync.sh`** (`pnpm run verify:lib`) — rebuilds and fails when the
  committed runtime is stale or a runtime module is missing from git; wired into `pnpm run verify`.
- **`scripts/verify-github-install.sh`** (`pnpm run verify:github`) — installs the git spec into
  a throwaway profile **without granting any build permission**, asserts the committed runtime is
  present, asserts the root patch and preset declarations composed, and boots headless.
  `PLANRUN_GIT_SPEC=git+file:///path/to/checkout#ref` checks an unpushed local commit.

### Changed

- **README** · **README.zh** · **docs/{en,zh}/{install,quickstart,publish}.md** — document the
  GitHub path (Paths A and A′ are mutually exclusive) and the committed-runtime invariant.
- **Roadmap** — v1.8 row.

## [1.7.2] - 2026-09-29

### Fixed

- **Bundled skills still pointed at the removed preset install path** — `master/routes.md`,
  `run/SKILL.md` and `review/SKILL.md` told users to run `install-planrun.sh --preset`, which
  v1.7 removed. They now state that the presets ship with `@planrun/bundle`.
- **Bundled skills had broken relative doc links** — the move to `docs/{en,zh}/` left 22 links
  one directory level short (two in `skills/*/reference/`), so every `docs/…` and
  `templates/…` reference inside a skill 404'd. All re-anchored to the file's real depth.
- **`cordis.patch.yml` kept an obsolete preset-root comment** — it still described registering
  `$DSH_HOME/.agent-presets` through a `roots:` config that no longer exists; replaced with the
  `presets.patch.yml` note.
- **Mother-repo links were machine-local** — `README.md`, `README.zh.md` and the
  mapping doc linked a sibling checkout that only exists on the author's machine. Now the
  GitHub URL.
- **The bundled `scaffold` catalog shipped merge-conflict markers** — resolved to the true
  state: 7 stacks plus the optional `apply-bundle user-manual` · `test-report` bundles.

### Added

- **`scripts/verify-doc-links.mjs`** (`pnpm run verify:links`) — every repo-relative markdown
  link must resolve and must not escape the repository
- **Retired-surface guard** in `verify-planrun.sh` — fails when a bundled skill references
  `install-planrun.sh --preset`, `.agent-presets` or `agent/session-start`; it scans every
  bundled markdown file, including `master/routes.md`, which the legacy-token loop skips

## [1.7.1] - 2026-09-29

### Changed

- **README.md · README.zh.md** — split by language: `README.md` is English-only, `README.zh.md` is Chinese-only, each linking only to its own `docs/<locale>/` pages; both now share the same section order, 20-row skill table, checks list, roadmap and docs index

## [1.7.0] - 2026-09-29

### Fixed

- **Published packages shipped only `lib/index.js`** — `files` omitted the runtime siblings
  (`load-bundled-skills.js`, `growth.js`, `persona.js`, …), so every install failed at plugin
  import with `ERR_MODULE_NOT_FOUND`. `verify-publish.sh` now asserts every emitted
  `lib/*.js` is in the tarball.
- **`@planrun/workflow` was disabled by DSH** — peer ranges `>=1.0.0` cannot match the
  0.1.x preview runtime; DSH refuses the row regardless of `peerDependenciesMeta.optional`.
  Ranges are now `>=0.1.0-0` (agent) and `>=0.0.1-0` (llm).
- **`agent/session-start` no longer exists** — DSH renamed it to `agent/created` on
  2026-09-09, so persona/run-start injection silently never ran. Also dropped the unused
  `inject = ['sessionProjections']`.
- **Message source `kind: 'plugin'` is rejected by session format v4** — the injected
  context now declares the producer kind `planrun-workflow`.
- **Local install path was broken** — the raw package directory carries `workspace:^` deps,
  which `file:`/git installs never rewrite. New `scripts/pack-local.sh` stages prebuilt
  copies into `dist-local/` with `file:` deps; README · quickstart · install · dogfood
  updated.
- **Agent presets used a directory format DSH no longer reads** — `presets/<id>/`
  (`preset.yml` + `agent.cordis.yml`) copied to `$DSH_HOME/.agent-presets/` was dead. The
  four presets are now official `@deepseek-ai/dsh-agent-preset` declarations in
  `packages/bundle-planrun/presets.patch.yml`, shipped by the bundle's `dsh.bundle.patch`
  list. `install-planrun.sh --preset` removed.
- **PlanRun skill rank tied with DSH's bundled rank** — both were 600, so a future
  same-name skill would resolve by provider registration order. PlanRun now ranks at 650:
  official bundled skills win deterministically, while project (100/200) and user (400/500)
  skills still override PlanRun.
- **Stale compiler output committed under `packages/skill-provider/src/`** (`.js` · `.d.ts` ·
  `.map`, one importing `./dsh-skill-shim.ts`) removed and gitignored; `verify` fails if it
  reappears.
- **CI / docs deploy** — enable GitHub Pages (`build_type: workflow`); `configure-pages@v5` · Node 24 · artifact v4

### Added

- **VitePress 文档站** — `docs/en/` · `docs/zh/` 中英文分目录；根路径语言选择；`pnpm run docs:dev` / `docs:build`；GitHub Pages（`wangqiqi.github.io/planrun`）
- **`scripts/verify-plugin-e2e.sh`** (`pnpm run verify:e2e`) — build → stage → install into a
  throwaway profile → compose config → import skill catalog → boot headless → boot again with
  the `planrun` agent preset selected to prove the declaration mounts
- **`scripts/pack-local.sh`** (`pnpm run pack:local`) — local install staging
- **`scripts/gen-presets.mjs`** — generates `presets.patch.yml` from `presets/<id>/`;
  `--check` mode keeps it in sync under `pnpm run verify`
- **Skill-conflict guard** in `verify-planrun.sh` — fails when a bundled skill name matches an
  official DSH skill (`dsh-badge` · `office-*` · `cordis-*`) or command (`plan` · `compact` ·
  `goal` · `feedback`), or when frontmatter `name` drifts from its directory
- **`docs/en/install.md`** · **`docs/zh/install.md`** — platform-neutral install guide (npm · source · early-prototype IDE paths)
- **`scripts/verify-docs-paths.sh`** — docs must not contain machine-specific paths

### Changed

- **VitePress 站点** — 根路径跳转至 `/zh/` 或 `/en/` 主页；排除 `_redirects/` 桩页面；Logo/首页样式优化；GitHub About 链到 `/zh/`
- **VitePress i18n** — `en/` · `zh/` 镜像同路径页面；顶栏语言切换保持当前页
- **Docs 目录重构** — `docs/{en,zh}/` 双语分目录；旧路径由 `docs/_redirects/` 承接
- **README** · **README.zh** · **subagents.md** · **quickstart** · **install.md** ·
  **publish.md** · the mapping doc — preset install is now "install the
  bundle", not "copy a directory"; bundle manifest documented as an ordered `patch` list
- **README** · **quickstart** — who fits / prerequisites / DSH vs the early prototype table; links to install.md
- **dogfood.md** — bundled skills count 28

## [1.6.1] - 2026-09-08

### Added

- **`md2docx-export`** skill — Markdown → DOCX via PyPI `mddocx` (CLI + optional MCP); routes in **master** · **run** · **delivery** · `library-index.md`

### Changed

- Bundled skills **27 → 28** (`verify-planrun.sh` · README · docs index)

## [1.6.0] - 2026-09-08

### Added

- **Subagent presets** — `planrun` · `planrun-review` · `planrun-spike` · `planrun-ship` under `presets/`
- **Named delegation tools** — `subagent_review` · `subagent_spike` · `subagent_ship` (`toolFilter` readonly for review/spike)
- **`packages/skill-provider/agents/{ship,review,spike}.md`** — bundled agent definitions
- **`docs/subagents.md`** — install, tool names, examples

### Changed

- `install-planrun.sh --preset` copies all `presets/planrun*` directories
- Skills **review** · **release** · **run** · **sprint-plan** · **master/routes** — delegation spawn examples
- the mapping doc — agents row → **keep** (v1.6)
- `verify-planrun.sh` — preset + agents structure checks

## [1.5.0] - 2026-09-08

### Added

- **npm publish path** — `@planrun/skill-provider` · `@planrun/workflow` · **`@planrun/bundle`** (`prepare` · `publishConfig` · `pnpm run publish:packages` · `verify:publish`)
- **`docs/publish.md`** — maintainer + user install guide
- **Target project guard seed** — `templates/growth/scripts/` · `install-planrun.sh` copies `dsh-guard.sh` + merges `package.json` scripts

### Changed

- **Breaking (rename)**: npm bundle package **`@planrun/bundle-planrun` → `@planrun/bundle`** (directory still `packages/bundle-planrun/`)
- **`dsh-guard.sh`** — resolve `plan.md` by walking up from **cwd** (aligned with `@planrun/workflow`)
- Bundle dependencies use **`workspace:^`** (rewritten to semver on `pnpm publish`)
- README · quickstart — `dsh plugin add @planrun/bundle` as primary install

## [1.4.0] - 2026-09-08

### Added

- **12 personas** — `@planrun/skill-provider/config/roles.json`（default **`dashu`**）· `.dsh/growth/session/persona.json` · `aliases.json` templates
- **`resolve-persona`** — `packages/workflow/src/persona.ts` · `scripts/resolve-persona.sh` · session-start Persona hint inject
- Bundled skills **batch-5**: `ux` · `ia` · `week` · `disk` · `maintain` · `code-stats-viz` · `pencil-design`

### Changed

- `master/routes.md` — §人格·呼叫 + 7 new routes; **27** bundled skills
- `docs/discipline.md` — §Persona（voice only · verify 不糊弄）
- `install-planrun.sh` — seeds `session/`; `ensureGrowth` copies persona templates
- README · the mapping doc — personas **keep** · **v1.4**

## [1.3.0] - 2026-09-08

### Added

- Bundled skills **batch-4**: `mcp`, `study`, `user-manual`, `test-report` (+ `reference/` for mcp · user-manual · test-report)
- DSH adaptations: `ask_user_question`, `.dsh/growth/`, `GetDynamicTools` / `CallDynamicTool` in **mcp**

### Changed

- `master/routes.md` — routes for manual · report · mcp · study; **20** bundled skills
- `verify-planrun.sh` · `verify-dogfood.sh` — expect **20** skills
- Removed「v0.2+ defer」footnotes from **learn** · **long** · **test** · **delivery**
- README · the mapping doc — **v1.3** · 20-skill inventory

## [1.2.0] - 2026-09-08

### Added

- **`scripts/verify-dogfood.sh`** + `pnpm run verify:dogfood` — structural harness dogfood (bundle · 16 skills · guard loop · install seed)
- `templates/dogfood/plan-fixture.md` — guard fixture SSOT for automated dogfood
- `docs/dogfood.md` — environment variables · verify commands · manual `dsh web` notes

### Changed

- `docs/quickstart.md` · `docs/quickstart.zh.md` — link structural dogfood before interactive walkthrough
- README Roadmap — **v1.2** harness dogfood ✅

## [1.1.0] - 2026-09-08

### Added

- **`@planrun/workflow`** Cordis plugin — DSH hooks parity for **growth-init** · **run-start** · **run-stop**
- `docs/workflow-hooks-map.md` — early-prototype `hooks.json` → DSH extension point mapping
- `bundle-planrun` mounts `@planrun/workflow` alongside `@planrun/skill-provider`

### Changed

- `verify-planrun.sh` — checks workflow package and bundle patch
- README Roadmap — **v1.1** workflow hooks ✅

## [1.0.0] - 2026-09-08

### Breaking

- **Rebrand `dsh-super` → PlanRun** — repository, product name, and npm scope
- `@dsh-super/*` → **`@planrun/skill-provider`** · **`@planrun/bundle-planrun`**
- `packages/bundle-super/` → **`packages/bundle-planrun/`**
- `DSH_SUPER_HOME` → **`PLANRUN_HOME`**
- `install-super-dsh.sh` / `verify-super-dsh.sh` → **`install-planrun.sh`** / **`verify-planrun.sh`**
- `presets/super` · `profiles/super` → **`presets/planrun`** · **`profiles/planrun`**

### Added

- Bundled skills **v0.2 batch-3**: `security`, `api`, `refactor`, `perf`
- **Workflow guard MVP**: `scripts/dsh-guard.sh` (`gate-check` · `plan-check` · `task-verify` · `next-task`)
- `pnpm run gate-check` · `plan-check` · `task-verify` · `next-task` · `guard` npm scripts
- `docs/workflow-guard.md` — guard usage and plan HTML metadata
- Bundled skills **v0.2 batch-1**: `learn`, `git`, `scaffold`, `long` (+ `long/reference/`, `scaffold/catalog.md`)
- Bundled skills **v0.2 batch-2**: `release`, `delivery`, `debug`, `test` (+ `delivery/reference/` checklists)
- `verify-planrun.sh` checks **16** skills and DSH adaptation tokens

### Changed

- `master/routes.md` — batch-3 routes (`security` · `api` · `refactor` · `perf`)
- `sprint-plan` · `run` skills — `pnpm run gate-check` as hard gate; AUTONOMOUS + `next-task` alignment
- `templates/growth/plan.md` — full HTML metadata block + early-prototype–compatible TASK table
- `verify-planrun.sh` — guard script and npm script checks
- `master/routes.md` — full v0.2 route table
- the mapping doc · `docs/naming.md` · `README.md` · `quickstart.zh.md` — 16 skill inventory
- PlanRun naming polish (`sprint-09-followup`): comparison tables use **PlanRun**; `quickstart.md` cordis id `planrun-skills`; README roadmap **v1.1** for `@planrun/workflow`; bundled skill copy aligned

### Fixed

- `bundle-planrun` 使用 `file:../skill-provider` 依赖，修复 `dsh plugin add file:…` 在 profile 外安装时的 `WORKSPACE_PKG_NOT_FOUND`（`sprint-01-followup`）

## 0.1.0 — 2026-09-08

Initial scaffold (superseded by **1.0.0** PlanRun rebrand):

- `@dsh-super/skill-provider` with MVP skills: `master`, `sprint-plan`, `run`, `review`
- `@dsh-super/bundle-super` profile bundle patch
- Growth templates under `templates/growth/`
- `install-super-dsh.sh` and `verify-super-dsh.sh`
- Documentation: mapping, naming, quickstart
