#!/usr/bin/env bash
# guard-fixtures.sh — regression matrix for the dsh-guard gates.
#
# Every case below passed silently on the pre-2026-10 guard:
#   bad-plan       `PLAN_APPROVED: (none)` satisfied the run gate, a missing task
#                  row killed task-verify with exit 1 and zero output, and
#                  plan-check never returned non-zero
#   fallback-fail  a failing heuristic fallback was reported as SKIP with exit 0
#   backtick-acc   the template's `command` acceptance never matched the
#                  executable branch, so the command never ran
#   parity         the shell and TS plan parsers answered differently on the
#                  same plan (skip prefixes, pending count, `(none)` VERIFY)
#   doctor         nothing proved *which* PlanRun version seeded a project, so a
#                  hand-edited guard, a stale template schema, a skewed package
#                  version, a missing manifest, and a leftover `.dsh/` remnant
#                  from pre-unification installs all had to start reporting
#   table-shape    a bare `|` inside a TASK cell added a field, shifting the
#                  positional columns: task-verify read the status cell as the
#                  acceptance and reported a passing heuristic fallback instead
#   path-canon     the ESM loader canonicalizes module URLs while argv keeps the
#                  path as typed, so every CLI guarded by a `resolve()` equality
#                  silently exited 0 on macOS, where /tmp and /var are symlinks
#
# Usage: bash scripts/guard-fixtures.sh [bad-plan|fallback-fail|backtick-acc|parity|doctor|table-shape|path-canon|all]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
GUARD="$ROOT/scripts/dsh-guard.sh"
BASH_BIN="${BASH:-$(command -v bash 2>/dev/null || command -v sh)}"
MODE="${1:-all}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); echo "  ok    $1"; }
fail() { FAILED=$((FAILED + 1)); echo "  FAIL  $1" >&2; }

OUT=""
RC=0
run_guard() {
  local plan="$1"
  shift
  OUT="$(DSH_GROWTH_PLAN="$plan" \
    DSH_GUARD_HEURISTICS="${FIX_HEURISTICS:-true}" \
    DSH_GUARD_FALLBACK_VERIFY="${FIX_FALLBACK:-}" \
    DSH_GUARD_EXEC="${FIX_EXEC:-true}" \
    "$BASH_BIN" "$GUARD" "$@" 2>&1)"
  RC=$?
}

# A Windows-style path for the Node side: Node cannot read `/e/plan/x`, and MSYS
# rewrites argv but not every env value.
win_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    printf '%s' "$1"
  fi
}

node_parity() { # node_parity <plan> <next|pending|verify> [anchor]
  local plan="$1" kind="$2" anchor="${3:-}"
  PLAN_FIX="$(win_path "$plan")" KIND_FIX="$kind" ANCHOR_FIX="$anchor" \
    node --input-type=module -e '
      import { readFileSync } from "node:fs"
      const parser = await import("./packages/workflow/lib/plan-parser.js")
      const path = process.env.PLAN_FIX
      const content = readFileSync(path, "utf8")
      const kind = process.env.KIND_FIX
      if (kind === "next") {
        process.stdout.write(parser.nextTaskId(content, process.env.ANCHOR_FIX ?? ""))
      } else if (kind === "pending") {
        process.stdout.write(String(parser.loadPlanSnapshot(path)?.pendingCount ?? -1))
      } else {
        process.stdout.write(parser.loadPlanSnapshot(path)?.verifyCmd ?? "")
      }
    '
}

# ---------------------------------------------------------------- bad-plan ---
case_bad_plan() {
  local none="$TMP/none.md" missing="$TMP/missing.md" noappr="$TMP/noappr.md" good="$TMP/good.md"

  cat >"$none" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: (none) -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | bash -c "exit 0" | x |

**执行顺序**: `TASK-001`
EOF
  run_guard "$none" gate-check
  if [[ "$RC" -ne 0 ]]; then
    pass "(none) 占位符不再算批准（gate-check rc=${RC}）"
  else
    fail "(none) 占位符仍能过 gate-check：$OUT"
  fi

  cat >"$missing" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- ACTIVE: TASK-999 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | bash -c "exit 0" | x |
EOF
  run_guard "$missing" task-verify TASK-999
  if [[ "$RC" -ne 0 && -n "$OUT" ]]; then
    pass "缺任务行：非零退出且给出原因（rc=${RC}）"
  else
    fail "缺任务行：rc=$RC 输出字节=${#OUT}"
  fi

  cat >"$noappr" <<'EOF'
<!-- PLANNING: false -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | bash -c "exit 0" | x |
EOF
  run_guard "$noappr" plan-check
  if [[ "$RC" -ne 0 ]]; then
    pass "plan-check 对缺 PLAN_APPROVED 返回非零（rc=${RC}）"
  else
    fail "plan-check 仍然永远返回 0：$OUT"
  fi

  cat >"$good" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->

**Goal:** 交付一个可验证的能力模块。

**Done when:**

- [x] 能力可用

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash -c "exit 0" | x |

**执行顺序**: `TASK-001`
EOF
  run_guard "$good" plan-check
  if [[ "$RC" -eq 0 ]]; then
    pass "健康 plan 上 plan-check 依旧绿"
  else
    fail "健康 plan 被 plan-check 拦下（rc=${RC}）：$OUT"
  fi
  run_guard "$good" gate-check
  if [[ "$RC" -eq 0 ]]; then
    pass "健康 plan 上 gate-check 依旧绿"
  else
    fail "健康 plan 被 gate-check 拦下（rc=${RC}）：$OUT"
  fi
  run_guard "$good" task-verify
  if [[ "$RC" -eq 0 ]]; then
    pass "可执行验收列会跑并返回它的退出码（rc=0）"
  else
    fail "可执行验收列 rc=${RC}：$OUT"
  fi
}

# ----------------------------------------------------------- fallback-fail ---
case_fallback_fail() {
  local plan="$TMP/fallback.md" failing="$TMP/failing.sh" ok="$TMP/ok.sh"
  printf '#!/usr/bin/env bash\nexit 3\n' >"$failing"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$ok.sh"

  cat >"$plan" <<EOF
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash $failing -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | 人工确认 diff | x |
EOF
  FIX_FALLBACK=./no-such-fallback.sh
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 3 ]]; then
    pass "回退校验失败会传播到 task-verify（rc=3）"
  else
    fail "回退校验失败被吞：rc=${RC}，输出：$OUT"
  fi

  cat >"$plan" <<EOF
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash $ok.sh -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | 人工确认 diff | x |
EOF
  FIX_FALLBACK=./no-such-fallback.sh
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 0 ]]; then
    pass "回退校验通过时 task-verify 仍为 0"
  else
    fail "回退校验通过却失败：rc=${RC}，输出：$OUT"
  fi
  FIX_FALLBACK=""

  # No fallback script at all stays an explicit SKIP, not a failure.
  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: (none) -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | 人工确认 diff | x |
EOF
  FIX_HEURISTICS=false
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 0 && "$OUT" == *SKIP* ]]; then
    pass "关掉启发式时是显式 SKIP（rc=0）"
  else
    fail "关掉启发式时期望 SKIP/rc=0，实得 rc=${RC}：$OUT"
  fi
  FIX_HEURISTICS=""
}

# ------------------------------------------------------------ backtick-acc ---
case_backtick_acc() {
  local plan="$TMP/backtick.md"

  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | `bash -c "exit 7"` | x |
EOF
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 7 ]]; then
    pass "反引号包起来的验收命令会被执行（rc=7）"
  else
    fail "反引号验收命令没有执行：rc=${RC}，输出：$OUT"
  fi

  FIX_EXEC=false
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 0 && "$OUT" == *"DSH_GUARD_EXEC"* ]]; then
    pass "DSH_GUARD_EXEC=false 时只打印不执行（rc=0）"
  else
    fail "DSH_GUARD_EXEC=false 未生效：rc=${RC}，输出：$OUT"
  fi
  FIX_EXEC=""
}

# ----------------------------------------------------------------- parity ---
case_parity() {
  local plan="$TMP/parity.md" shell_next ts_next shell_pending ts_pending shell_verify ts_verify

  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: (none) -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ✅ | bash -c "exit 0" | x |
| SPIKE-001 | spike | P1 | ⬜ | - | x |
| TASK-002 | b | P0 | ⬜ | bash -c "exit 0" | y |

**执行顺序**: `TASK-001` → `SPIKE-001` → `TASK-002`
EOF

  shell_next="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" next-task)"
  ts_next="$(node_parity "$plan" next TASK-001)"
  if [[ "$shell_next" == "TASK-002" ]]; then
    pass "顺序链跳过 SPIKE- 行（next = TASK-002）"
  else
    fail "顺序链没有跳过 SPIKE-：$shell_next"
  fi
  if [[ "$shell_next" == "$ts_next" ]]; then
    pass "shell 与 TS 的 next-task 一致（${shell_next}）"
  else
    fail "shell 与 TS 的 next-task 不一致：shell=$shell_next ts=$ts_next"
  fi

  shell_pending="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" pending)"
  ts_pending="$(node_parity "$plan" pending)"
  if [[ "$shell_pending" == "$ts_pending" ]]; then
    pass "shell 与 TS 的待办计数一致（${shell_pending}）"
  else
    fail "待办计数不一致：shell=$shell_pending ts=$ts_pending"
  fi

  shell_verify="$(. "$ROOT/scripts/plan-parse.sh" "$plan"; plan_verify)"
  ts_verify="$(node_parity "$plan" verify)"
  if [[ "$shell_verify" == "$ts_verify" ]]; then
    pass "VERIFY:(none) 两侧都回落到默认脚本（${shell_verify}）"
  else
    fail "VERIFY:(none) 回落不一致：shell=$shell_verify ts=$ts_verify"
  fi

  # `**Done when:**` (the shipped template's spelling) used to be invisible to
  # the awk, making the closed-sprint check dead code.
  local done_plan="$TMP/done.md" unchecked
  cat >"$done_plan" <<'EOF'
<!-- PLANNING: false -->

**Done when:**

- [ ] one
- [x] two

**Out of scope:** nope
EOF
  unchecked="$(. "$ROOT/scripts/plan-parse.sh" "$done_plan"; plan_done_when_unchecked)"
  if [[ "$unchecked" == "1" ]]; then
    pass "Done when 检查认得 **Done when:**（未勾 1 项）"
  else
    fail "Done when 计数=${unchecked}（期望 1）"
  fi

  # Zero pending must print exactly one 0.
  local zero_plan="$TMP/zero.md" zero_out
  cat >"$zero_plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | DONE | bash -c "exit 0" | x |
EOF
  zero_out="$(DSH_GROWTH_PLAN="$zero_plan" "$BASH_BIN" "$GUARD" pending)"
  if [[ "$zero_out" == "0" ]]; then
    pass "待办为 0 时只输出一个 0"
  else
    fail "待办为 0 时输出：$(printf '%q' "$zero_out")"
  fi
}

doctor_project() { # doctor_project <name> — fresh temp project with a real install
  local dir="$TMP/doctor-$1"
  rm -rf "$dir"
  mkdir -p "$dir/.git"
  printf '{"name":"doctor-fixture","scripts":{}}\n' >"$dir/package.json"
  "$BASH_BIN" "$ROOT/scripts/install-planrun.sh" "$dir" --copy-plan >/dev/null 2>&1
  printf '%s' "$dir"
}

run_doctor() { # run_doctor <project> [extra args...]
  OUT="$(node "$ROOT/scripts/planrun-doctor.mjs" --project "$1" --source "$ROOT" --no-profile "${@:2}" 2>&1)"
  RC=$?
}

expect_doctor_drift() { # expect_doctor_drift <label> <project> <needle>
  local label="$1" dir="$2" needle="$3"
  run_doctor "$dir"
  if [[ "$RC" -ne 1 ]]; then
    fail "doctor ${label}: 期望 exit 1，实得 ${RC}"
    echo "$OUT" >&2
    return
  fi
  if [[ "$OUT" != *"$needle"* ]]; then
    fail "doctor ${label}: 输出里没看到「${needle}」"
    echo "$OUT" >&2
    return
  fi
  pass "doctor ${label}: exit 1 · 命中「${needle}」"
}

case_doctor() {
  echo "==> doctor: 版本漂移体检（干净 + 九类漂移 + 非项目）"
  local dir json

  # 1) 干净安装：exit 0，且 --json 的四项检查一致
  dir="$(doctor_project clean)"
  if [[ ! -f "$dir/.growing/.planrun-manifest.json" ]]; then
    fail "doctor clean: 安装没写出版本清单"
  else
    run_doctor "$dir"
    if [[ "$RC" -ne 0 ]]; then
      fail "doctor clean: 期望 exit 0，实得 ${RC}"
      echo "$OUT" >&2
    else
      pass "doctor clean: exit 0（无漂移）"
    fi
    json="$(node "$ROOT/scripts/planrun-doctor.mjs" --project "$dir" --source "$ROOT" --no-profile --json 2>&1)"
    if printf '%s' "$json" | node -e '
        let raw = ""
        process.stdin.on("data", (chunk) => { raw += chunk })
        process.stdin.on("end", () => {
          const report = JSON.parse(raw)
          if (report.exitCode !== 0) throw new Error(`exitCode ${report.exitCode}`)
          if (!Array.isArray(report.checks) || report.checks.length !== 6) throw new Error("checks != 6")
        })
      '; then
      pass "doctor clean: --json 输出 5 项检查 · exitCode 0"
    else
      fail "doctor clean: --json 输出不可用"
      echo "$json" >&2
    fi
  fi

  # 2) guard 脚本装后被改动（清单 hash 对不上）
  dir="$(doctor_project guard-drift)"
  printf '\n# tampered\n' >>"$dir/scripts/dsh-guard.sh"
  expect_doctor_drift "guard-drift" "$dir" "安装后被改动"

  # 3) 模板 schema 漂移（清单记录的 schema 落后于当前构建）
  dir="$(doctor_project schema-drift)"
  node -e '
    const fs = require("node:fs")
    const file = process.argv[1]
    const manifest = JSON.parse(fs.readFileSync(file, "utf8"))
    manifest.planTemplateSchema = 0
    fs.writeFileSync(file, JSON.stringify(manifest, null, 2))
  ' "$dir/.growing/.planrun-manifest.json"
  expect_doctor_drift "schema-drift" "$dir" "模板 schema 漂移"

  # 4) 包版本漂移（装着的 planrun 与项目记录的版本不一致 —— 就是本 Sprint 的现场）
  dir="$(doctor_project package-drift)"
  mkdir -p "$dir/node_modules/planrun"
  printf '{"name":"planrun","version":"1.8.1"}\n' >"$dir/node_modules/planrun/package.json"
  expect_doctor_drift "package-drift" "$dir" "不一致"

  # 5) 清单缺失（装过，但证明不了版本）
  dir="$(doctor_project no-manifest)"
  rm -f "$dir/.growing/.planrun-manifest.json"
  expect_doctor_drift "no-manifest" "$dir" "没有 .growing/.planrun-manifest.json"

  # 6) 非 PlanRun 项目 → 无法判定 exit 2
  dir="$TMP/doctor-not-a-project"
  rm -rf "$dir"
  mkdir -p "$dir"
  run_doctor "$dir"
  if [[ "$RC" -eq 2 ]]; then
    pass "doctor not-a-project: exit 2（无法判定）"
  else
    fail "doctor not-a-project: 期望 exit 2，实得 ${RC}"
    echo "$OUT" >&2
  fi

  # 7) 空 .dsh/ 壳（旧安装把内容迁进 .growing/ 后遗留的目录壳）
  dir="$(doctor_project leftover-shell)"
  mkdir -p "$dir/.dsh"
  expect_doctor_drift "leftover-shell" "$dir" "空壳残留"

  # 8) .dsh/growth 与 .growing 并存（旧路径未合并）
  dir="$(doctor_project leftover-coexist)"
  mkdir -p "$dir/.dsh/growth"
  printf 'legacy\n' >"$dir/.dsh/growth/note.txt"
  expect_doctor_drift "leftover-coexist" "$dir" "并存"

  # 9) 只有旧 growth 目录（.dsh/growth），未迁移
  dir="$TMP/doctor-legacy-only"
  rm -rf "$dir"
  mkdir -p "$dir/.git" "$dir/.dsh/growth"
  printf '{"name":"legacy-fixture","scripts":{}}\n' >"$dir/package.json"
  printf '<!-- PLANNING: false -->\n' >"$dir/.dsh/growth/plan.md"
  expect_doctor_drift "legacy-only" "$dir" "未迁移"

  # repo-vs-profile 三例：项目根伪装成 planrun 源仓库（package.json name=planrun +
  # templates/growth/scripts 在位），假 profile 指向不同版本的已装 planrun ——
  # omd 事故的泛化（profile 0.4.9 vs repo 0.5.1，没人吭声）。
  make_repo_root() { # make_repo_root <dir> <repo-version>
    node -e '
      const fs = require("node:fs")
      const file = process.argv[1]
      const pkg = JSON.parse(fs.readFileSync(file, "utf8"))
      pkg.name = "planrun"
      pkg.version = process.argv[2]
      fs.writeFileSync(file, JSON.stringify(pkg, null, 2))
    ' "$1/package.json" "$2"
    mkdir -p "$1/templates/growth/scripts"
    cp "$ROOT/templates/growth/scripts/dsh-guard.sh" "$1/templates/growth/scripts/"
  }
  make_fake_profile() { # make_fake_profile <dir> <installed-version>
    rm -rf "$1"
    mkdir -p "$1/node_modules/planrun"
    printf '{"name":"planrun","version":"%s"}\n' "$2" >"$1/node_modules/planrun/package.json"
  }

  # 10) profile 已装版本落后于 repo → exit 1 + 「落后于 repo」
  dir="$(doctor_project repo-stale)"
  make_repo_root "$dir" "2.0.0"
  make_fake_profile "$TMP/fake-profile-repo-stale" "1.0.0"
  OUT="$(DSH_PROFILE_DIR="$TMP/fake-profile-repo-stale" PLANRUN_HOME="$dir" \
    node "$ROOT/scripts/planrun-doctor.mjs" --project "$dir" 2>&1)"
  RC=$?
  if [[ "$RC" -eq 1 && "$OUT" == *"落后于 repo"* ]]; then
    pass "doctor repo-stale: exit 1 · 命中「落后于 repo」"
  else
    fail "doctor repo-stale: 期望 exit 1 + 「落后于 repo」（实得 exit $RC）"
    echo "$OUT" >&2
  fi

  # 11) profile 与 repo 同版本 → exit 0（清单版本同步改写，避免 packages 检查干扰）
  dir="$(doctor_project repo-match)"
  make_repo_root "$dir" "2.0.0"
  node -e '
    const fs = require("node:fs")
    const file = process.argv[1]
    const manifest = JSON.parse(fs.readFileSync(file, "utf8"))
    manifest.planrunVersion = "2.0.0"
    fs.writeFileSync(file, JSON.stringify(manifest, null, 2))
  ' "$dir/.growing/.planrun-manifest.json"
  make_fake_profile "$TMP/fake-profile-repo-match" "2.0.0"
  OUT="$(DSH_PROFILE_DIR="$TMP/fake-profile-repo-match" PLANRUN_HOME="$dir" \
    node "$ROOT/scripts/planrun-doctor.mjs" --project "$dir" 2>&1)"
  RC=$?
  if [[ "$RC" -eq 0 && "$OUT" == *"与 profile 已装一致"* ]]; then
    pass "doctor repo-match: exit 0 · repo 与 profile 同版本"
  else
    fail "doctor repo-match: 期望 exit 0（实得 exit $RC）"
    echo "$OUT" >&2
  fi

  # 12) profile 比 repo 新 → checkout 落后，同属漂移（exit 1 + 「checkout 落后」）
  dir="$(doctor_project repo-ahead)"
  make_repo_root "$dir" "2.0.0"
  make_fake_profile "$TMP/fake-profile-repo-ahead" "3.0.0"
  OUT="$(DSH_PROFILE_DIR="$TMP/fake-profile-repo-ahead" PLANRUN_HOME="$dir" \
    node "$ROOT/scripts/planrun-doctor.mjs" --project "$dir" 2>&1)"
  RC=$?
  if [[ "$RC" -eq 1 && "$OUT" == *"checkout 落后"* ]]; then
    pass "doctor repo-ahead: exit 1 · 命中「checkout 落后」"
  else
    fail "doctor repo-ahead: 期望 exit 1 + 「checkout 落后」（实得 exit $RC）"
    echo "$OUT" >&2
  fi
}

case_table_shape() {
  echo "==> table-shape: 单元格裸 | 切歪列必须 fail closed"
  local bad_plan="$TMP/table-shape-bad.md" good_plan="$TMP/table-shape-good.md"

  # The bad row carries a bare `|` inside the Task cell — one field *extra*.
  # The old plan-check only looked for *missing* columns (NF < 8) and passed it.
  cat >"$bad_plan" <<'EOF'
<!-- PLANNING: false -->
<!-- SPRINT: SPRINT-99 -->
<!-- PLAN_APPROVED: 2026-10-12 -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: pnpm run verify -->

**执行顺序**: `TASK-001`

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | docs/en|zh | P0 | 🔧 | `bash -c 'exit 0'` | `x` |
EOF

  # Same plan with the pipe removed — must stay green.
  sed 's#| docs/en|zh |#| docs/{en,zh} |#' "$bad_plan" >"$good_plan"

  run_guard "$bad_plan" plan-check
  if [[ "$RC" -ne 0 && "$OUT" == *"字段数"* && "$OUT" == *"TASK-001"* ]]; then
    pass "table-shape: plan-check 拦住错位行（exit ${RC}）"
  else
    fail "table-shape: plan-check 没拦住错位行（exit ${RC}）"
    echo "$OUT" >&2
  fi

  run_guard "$bad_plan" task-verify
  if [[ "$RC" -eq 1 && "$OUT" == *"列已错位"* ]]; then
    pass "table-shape: task-verify 拦住错位行（exit 1）"
  else
    fail "table-shape: task-verify 没拦住错位行（exit ${RC}）"
    echo "$OUT" >&2
  fi
  # The whole point: no silent heuristic fallback once the columns moved.
  if [[ "$OUT" == *"fallback"* || "$OUT" == *"SKIP: 验收列"* || "$OUT" == *"验收未通过"* ]]; then
    fail "table-shape: task-verify 仍然回退到启发式验证"
  else
    pass "table-shape: 列错位时不回退启发式验证"
  fi

  run_guard "$good_plan" plan-check
  if [[ "$RC" -eq 0 ]]; then
    pass "table-shape: 干净行 plan-check 通过"
  else
    fail "table-shape: 干净行 plan-check 误报（exit ${RC}）"
    echo "$OUT" >&2
  fi
  run_guard "$good_plan" task-verify
  if [[ "$RC" -eq 0 ]]; then
    pass "table-shape: 干净行 task-verify 通过"
  else
    fail "table-shape: 干净行 task-verify 误报（exit ${RC}）"
    echo "$OUT" >&2
  fi
}

case_path_canonicalization() {
  echo "==> path-canon: 软链路径下 CLI 不能静默空转"
  local link="$TMP/planrun-link" dir out help
  rm -rf "$link"
  if ! ln -s "$ROOT" "$link" 2>/dev/null || [[ ! -e "$link/scripts/planrun-manifest.mjs" ]]; then
    pass "path-canon: 跳过（本平台创建不出软链）"
    return
  fi

  # The sharpest check: a silently skipped main() prints nothing at all.
  help="$(node "$link/scripts/planrun-manifest.mjs" --help 2>&1)"
  if [[ -n "$help" ]]; then
    pass "path-canon: 软链下 manifest CLI 有输出"
  else
    fail "path-canon: 软链下 manifest CLI 静默空转"
  fi

  dir="$(doctor_project pathcanon)"
  if [[ -f "$dir/.growing/.planrun-manifest.json" ]]; then
    pass "path-canon: 安装写出了版本清单"
  else
    fail "path-canon: 安装没写出版本清单"
  fi

  out="$(node "$link/scripts/planrun-doctor.mjs" --project "$dir" --source "$ROOT" --no-profile 2>&1)"
  if [[ "$?" -eq 0 && "$out" == *"无漂移"* ]]; then
    pass "path-canon: 软链下 doctor 判定无漂移"
  else
    fail "path-canon: 软链下 doctor 结果异常：$(printf '%s' "$out" | tail -1)"
  fi
}

case "${MODE}" in
  bad-plan) case_bad_plan ;;
  fallback-fail) case_fallback_fail ;;
  backtick-acc) case_backtick_acc ;;
  parity) case_parity ;;
  doctor) case_doctor ;;
  table-shape) case_table_shape ;;
  path-canon) case_path_canonicalization ;;
  all)
    case_bad_plan
    case_fallback_fail
    case_backtick_acc
    case_parity
    case_doctor
    case_table_shape
    case_path_canonicalization
    ;;
  *)
    echo "Unknown mode: ${MODE}（bad-plan|fallback-fail|backtick-acc|parity|doctor|table-shape|path-canon|all）" >&2
    exit 2
    ;;
esac

echo "guard-fixtures[${MODE}]: ${PASSED} passed · ${FAILED} failed"
[[ "$FAILED" -eq 0 ]]
