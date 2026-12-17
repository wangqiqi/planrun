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
#                  same plan (skip prefixes, pending count, `(none)` VERIFY,
#                  SPRINT_STATUS with a trailing close note — the 62/63
#                  infinite-loop incident: strict `== closed` matched neither
#                  parser, plan-check now FAILs the non-bare literal)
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
#   lessons        the lessons ledger (planrun-lessons.mjs) pins its contract:
#                  atomic tmp+rename writes (no .tmp residue), bad-line
#                  tolerance, the 500-cap that must NOT drop hard constraints
#                  (occurrences ≥ 2), and ranked injection (dir > keyword >
#                  occurrences > recency) with header + hard-constraint marker
#
#   retro-gate     a green TASK-* acceptance still closed without a retro, so
#                  nothing fed the lessons ledger; task-verify now requires
#                  the four-bullet retro and auto-records it (idempotent
#                  re-runs, SPIKE/DOC/REV exempt, DSH_GUARD_RETRO_GATE=false
#                  off switch, default on)
#   next-inject    the ledger existed but no one read it at dispatch time;
#                  next-task now appends a ranked top-6 injection (header,
#                  hard-constraint lines, ≤2200 chars) — enabled only when the
#                  ledger exists so fresh projects stay byte-identical, and the
#                  shell guard and TS plan-parser must answer byte-for-byte
#   fake-green     a green acceptance over tests that never fail is a fake
#                  green; with DSH_GUARD_REVERT_CHECK=1 task-verify stashes the
#                  uncommitted changes and re-runs VERIFY — it must go red, and
#                  the stash must always be popped back (the 09:25 incident's
#                  lesson: never let a check strand the working tree)
#   verify-stamp   the turn-end guard's shell half: a passing verify writes
#                  .verify-stamp (the working-tree fingerprint the workflow
#                  plugin recomputes); the fingerprint must move with HEAD,
#                  tracked content, the untracked set, and untracked content;
#                  a non-git project degrades to WARN, never a crash
#   install-fuse   the 09:25:42 incident's fuse: a no-arg install resolves
#                  TARGET to the cwd's git root, so running --copy-plan inside
#                  the planrun source repo overwrote the active sprint plan;
#                  the installer now refuses --copy-plan when TARGET carries
#                  templates/growth/ (source-repo marker), before any write,
#                  and plain seeding (no --copy-plan) still passes
#
#   hardening   absorbed from code-sop-team's sop_gate: a hung acceptance
#                  (watch/interactive/dead-loop) must FAIL via DSH_GUARD_TIMEOUT
#                  + process-group kill instead of holding the guard forever;
#                  concurrent task-verify is mutex'd (stale locks self-clear);
#                  a plan with zero task rows must not read as complete
#
# Usage: bash scripts/guard-fixtures.sh [bad-plan|fallback-fail|backtick-acc|parity|doctor|table-shape|path-canon|lessons|retro-gate|next-inject|fake-green|verify-stamp|install-fuse|hardening|all]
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
  # FIX_RETRO_GATE defaults to false here so pre-existing cases (whose plans
  # have no retro files) keep testing acceptance only; case_retro_gate turns
  # the gate on explicitly and also probes the real default (env unset).
  OUT="$(DSH_GROWTH_PLAN="$plan" \
    DSH_GUARD_HEURISTICS="${FIX_HEURISTICS:-true}" \
    DSH_GUARD_FALLBACK_VERIFY="${FIX_FALLBACK:-}" \
    DSH_GUARD_EXEC="${FIX_EXEC:-true}" \
    DSH_GUARD_RETRO_GATE="${FIX_RETRO_GATE:-false}" \
    DSH_GUARD_REVERT_CHECK="${FIX_REVERT:-}" \
    DSH_GUARD_REVERT_ROOT="${FIX_REVERT_ROOT:-}" \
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
      } else if (kind === "status") {
        process.stdout.write(parser.loadPlanSnapshot(path)?.sprintStatus ?? "")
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

  # 62/63 期死循环事故：收口文面写成 `closed（2026-12-17 · …）` 带尾注释，
  # 严格 `== closed` 两侧都失配 —— bash 侧靠 LAST_DONE 兜底看似闭合，TS 侧
  # 终止守卫直接失效，会话被 steer 无限带起。现在：两侧解析都必须归一到
  # 裸 `closed`（parity），且 plan-check 对非裸文面当场 FAIL（写时拦截）。
  local status_plan="$TMP/status-note.md" shell_status ts_status out rc
  cat >"$status_plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-63 -->
<!-- AUTONOMOUS: true -->
<!-- SPRINT_STATUS: closed（2026-12-17 · 已收口） -->
<!-- ACTIVE: (none) -->
<!-- LAST_DONE: TASK-003 -->
EOF
  shell_status="$(. "$ROOT/scripts/plan-parse.sh" "$status_plan"; plan_sprint_status_norm)"
  ts_status="$(node_parity "$status_plan" status)"
  if [[ "$shell_status" == "closed" && "$ts_status" == "closed" ]]; then
    pass "尾注释 SPRINT_STATUS：shell 与 TS 都归一为 closed"
  else
    fail "尾注释 SPRINT_STATUS 归一失败：shell=${shell_status} ts=${ts_status}"
  fi

  out="$(DSH_GROWTH_PLAN="$status_plan" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"SPRINT_STATUS"*"文面不合法"* ]]; then
    pass "plan-check 对带尾注释的 SPRINT_STATUS 当场 FAIL（写时拦截）"
  else
    fail "plan-check 未拦截带尾注释的 SPRINT_STATUS：rc=${rc} 输出：$out"
  fi

  # 反向对照：裸 `closed` 文面必须放行（FAIL 只打非裸值，不打惯例本身）。
  local bare_plan="$TMP/status-bare.md"
  sed 's/closed（2026-12-17 · 已收口）/closed/' "$status_plan" >"$bare_plan"
  out="$(DSH_GROWTH_PLAN="$bare_plan" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" != *"文面不合法"* ]]; then
    pass "裸 closed 文面 plan-check 放行（rc=0）"
  else
    fail "裸 closed 被误拦：rc=${rc} 输出：$out"
  fi
}

# ------------------------------------------------------------ hardening ---
# Absorbed from code-sop-team's sop_gate: a hung acceptance (watch mode,
# interactive prompt, dead loop) must FAIL via DSH_GUARD_TIMEOUT + process-group
# kill instead of holding the guard forever — a branch with no exit is the same
# class of bug as the sprints 62/63 steer loop. Concurrent task-verifies are
# mutex'd (stale locks self-clear); a plan with zero task rows must not read
# as complete; degraded gates declare their protection state up front.
case_hardening() {
  echo "==> hardening: 验收超时 · task-verify 锁 · 零行 fail-closed（借鉴 code-sop-team）"
  local plan="$TMP/harden.md" good="$TMP/harden-good.md" empty="$TMP/harden-empty.md"
  local out rc lockdir
  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | hang | P0 | 🔧 | bash -c "sleep 30" | x |
EOF
  sed 's/bash -c "sleep 30"/bash -c "exit 0"/' "$plan" >"$good"

  # 1) 超时：DSH_GUARD_TIMEOUT=2 对 30s sleep → 判失败，不挂死。
  out="$(DSH_GROWTH_PLAN="$plan" DSH_GUARD_TIMEOUT=2 DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"未退出"* ]]; then
    pass "验收超时判失败（rc=${rc} · 点名「未退出」）"
  else
    fail "超时未拦截：rc=${rc} out=${out}"
  fi

  # 2) 保护声明：开场即打，降级不谎称闭环。
  if [[ "$out" == *"保护:"* ]]; then
    pass "task-verify 开场声明保护状态"
  else
    fail "缺保护状态声明：$out"
  fi

  # 3) 非法 DSH_GUARD_TIMEOUT → WARN + 回落 600，不拦健康验收。
  out="$(DSH_GROWTH_PLAN="$good" DSH_GUARD_TIMEOUT=abc DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"不是非负整数"* ]]; then
    pass "非法超时 WARN 回落默认 600s"
  else
    fail "非法超时未处理：rc=${rc} out=${out}"
  fi

  # 4) 锁互斥：持有新锁 → 第二个并发验收 fail-closed。
  lockdir="$(dirname "$plan")/.task-verify.lock"
  mkdir -p "$lockdir"
  printf '{"pid":999999,"ts":%s}\n' "$(date +%s)" >"$lockdir/owner.json"
  out="$(DSH_GROWTH_PLAN="$plan" DSH_GUARD_LOCK_WAIT=1 DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"锁被另一进程持有"* ]]; then
    pass "task-verify 互斥锁 fail-closed（并发第二验收 FAIL）"
  else
    fail "锁互斥未生效：rc=${rc} out=${out}"
  fi
  rm -rf "$lockdir"

  # 5) 过期锁（> 过期阈值）→ 自动清理后照常验收。
  mkdir -p "$lockdir"
  printf '{"pid":999999,"ts":%s}\n' "$(( $(date +%s) - 99999 ))" >"$lockdir/owner.json"
  out="$(DSH_GROWTH_PLAN="$good" DSH_GUARD_LOCK_WAIT=1 DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"清理过期"* ]]; then
    pass "过期锁自动清理后照常验收"
  else
    fail "过期锁未清理：rc=${rc} out=${out}"
  fi
  rm -rf "$lockdir"

  # 6) 零行 TASK 表 → plan-check FAIL（fail-closed：解析失败不得当作完成）。
  cat >"$empty" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H2 -->
<!-- SPRINT_STATUS: active -->
EOF
  out="$(DSH_GROWTH_PLAN="$empty" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"没有任何数据行"* ]]; then
    pass "零行 TASK 表 → plan-check FAIL（fail-closed）"
  else
    fail "零行未拦截：rc=${rc} out=${out}"
  fi

  # 7) 已闭合 + 零行 → WARN 放行（历史由归档镜像承载，不算失败）。
  cat >"$empty" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H3 -->
<!-- SPRINT_STATUS: closed -->
<!-- LAST_DONE: TASK-001 -->
EOF
  out="$(DSH_GROWTH_PLAN="$empty" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"TASK 表无数据行"* ]]; then
    pass "已闭合零行 → WARN 放行（不误伤收口）"
  else
    fail "已闭合零行处理错误：rc=${rc} out=${out}"
  fi

  # 8) 验收列自引用 guard（sais forkbomb 2026-11-13：验收列 eval 了 runner
  # 自己的 task-verify，24 分钟 5511+ 进程）—— plan-check 写时拦，
  # task-verify eval 前双保险。
  local ref="$TMP/harden-ref.md"
  cat >"$ref" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H4 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | doc | P0 | 🔧 | `bash scripts/dsh-guard.sh task-verify` 通过 | docs/x.md |
EOF
  out="$(DSH_GROWTH_PLAN="$ref" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"自引用"* ]]; then
    pass "验收列自引用 guard → plan-check FAIL（写时拦 forkbomb）"
  else
    fail "自引用未拦：rc=${rc} out=${out}"
  fi
  out="$(DSH_GROWTH_PLAN="$ref" DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"自引用"* ]]; then
    pass "task-verify 也当场拦自引用（eval 前双保险）"
  else
    fail "task-verify 自引用未拦：rc=${rc} out=${out}"
  fi

  # 9) 验收列混写自然语言尾巴（DLTM TASK-1005/1006 双次复发）→ WARN 收敛；
  # 纯命令行不误伤。
  local mix="$TMP/harden-mix.md"
  cat >"$mix" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H5 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | mix | P0 | 🔧 | `bash -c "exit 0"` 通过即可 | x |
| TASK-002 | pure | P0 | ⬜ | `bash -c "exit 0"` | y |

**执行顺序**: `TASK-001` → `TASK-002`
EOF
  out="$(DSH_GROWTH_PLAN="$mix" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  # 精确盯混写那一行：点名的必须是混写行 TASK-001，纯命令行 TASK-002 不得被误伤。
  local mix_line
  mix_line="$(printf '%s\n' "$out" | grep '混写自然语言' || true)"
  if [[ "$rc" -eq 0 && "$mix_line" == *"TASK-001"* && "$mix_line" != *"TASK-002"* ]]; then
    pass "验收列混写 → WARN 点名混写行 TASK-001，纯命令行 TASK-002 放行"
  else
    fail "混写 WARN 不符：rc=${rc} 混写行=${mix_line:-无} 全文=$out"
  fi

  # 10) 白名单含 node/vitest/test/sh（T1）—— `node -e` 验收真跑，不落降级。
  local wl="$TMP/harden-whitelist.md"
  cat >"$wl" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H6 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | node | P0 | 🔧 | node -e "process.exit(0)" | x |

**执行顺序**: `TASK-001`
EOF
  out="$(DSH_GROWTH_PLAN="$wl" DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" != *"不在可执行白名单"* ]]; then
    pass "白名单含 node：node 验收真跑不落降级（T1）"
  else
    fail "白名单仍漏 node：rc=${rc} out=${out}"
  fi

  # 11) 未注册命令 → 「不在白名单」显式声明（T1 不再静默回退）。
  local ur="$TMP/harden-unregistered.md"
  sed 's/node -e "process.exit(0)"/foo-bar-tool --check/' "$wl" >"$ur"
  out="$(DSH_GROWTH_PLAN="$ur" DSH_GUARD_HEURISTICS=false DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"不在可执行白名单"* ]]; then
    pass "未注册命令显式声明「不在白名单」（T1 不再静默）"
  else
    fail "未注册命令静默了：rc=${rc} out=${out}"
  fi

  # 12) 退出码完整性（T3）。注意：表格单元格里的裸 | （含 || true）会先撞
  # 既有的 shape 检查（字段数≠表头 → FAIL），那是第一道防线；本 lint 是纵深
  # （shape 防线若松动仍拦得住）。多对反引号不含 | ，表格安全，直达本 lint。
  local ec="$TMP/harden-exitcode.md"
  cat >"$ec" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H7 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash -c "exit 0" \|\| true | x |
| TASK-002 | b | P0 | 🔧 | `bash -c "exit 0"` && `bash -c "exit 1"` | y |

**执行顺序**: `TASK-001` → `TASK-002`
EOF
  out="$(DSH_GROWTH_PLAN="$ec" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  local ec_pipe ec_bt
  ec_pipe="$(printf '%s\n' "$out" | grep -E '字段数|true 兜底' | grep 'TASK-001' || true)"
  ec_bt="$(printf '%s\n' "$out" | grep '不是一对' || true)"
  if [[ "$rc" -ne 0 && -n "$ec_pipe" && "$ec_bt" == *"TASK-002"* ]]; then
    pass "退出码 lint：带 | 验收行被拦（shape 或 T3 兜底）、多对反引号 FAIL 点名（T3）"
  else
    fail "退出码 lint 不符：rc=${rc} 管道行=[${ec_pipe:-无}] 反引号=[${ec_bt:-无}]"
  fi

  # 13) pipefail 一致性（M2/T2 实锤）：VERIFY 带尾管道时退出码不得被末段吞。
  # VERIFY meta 注释可以安全放 |（无表格切列问题）。修复前 node wrapper 走
  # /bin/sh -c 无 pipefail → 左段 exit 1 被末段 true 吞成 0 → 假绿。
  local pf="$TMP/harden-pipefail.md"
  cat >"$pf" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H8 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash -c "exit 1" | true -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | pf | P0 | 🔧 | bash -c "exit 0" | x |
EOF
  out="$(DSH_GROWTH_PLAN="$pf" DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" verify 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "pipefail 一致性：VERIFY 尾管道不再吞退出码（M2/T2）"
  else
    fail "pipefail 仍吞退出码：rc=0（尾管道假绿）"
  fi

  # 14) 表头列序校验（T5 · DLTM SPRINT-57/63）：整表一致插入「预估」列——
  # shape 检查（只比字段数）放行，表头列序校验必须拦住。
  local hdr="$TMP/harden-header.md"
  cat >"$hdr" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H9 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: pnpm run verify -->

| ID | Task | Priority | 预估 | Status | Acceptance | Target |
|----|------|----------|------|--------|------------|--------|
| TASK-001 | a | P0 | 2h | 🔧 | bash -c "exit 0" | x |

**执行顺序**: `TASK-001`
EOF
  out="$(DSH_GROWTH_PLAN="$hdr" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"列序与模板不符"* ]]; then
    pass "整表一致加列 → 表头列序校验 FAIL（T5，shape 防不住的那类）"
  else
    fail "表头错位未拦：rc=${rc} out=${out}"
  fi

  # 15) 任务保留守卫（T6）：HEAD 有 2 个未完成任务，工作区删掉 1 行 → FAIL；
  # DSH_GUARD_TASK_DROP=1 豁免；转 ✅ 不算丢（对照）。git 根锚在 plan 自己的项目。
  local repo="$TMP/harden-repo"
  mkdir -p "$repo/.growing"
  git -C "$repo" init -q
  git -C "$repo" config user.email t@planrun.local
  git -C "$repo" config user.name fixture
  cat >"$repo/.growing/plan.md" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H10 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: pnpm run verify -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | bash -c "exit 0" | x |
| TASK-002 | b | P0 | ⬜ | bash -c "exit 0" | y |

**执行顺序**: `TASK-001` → `TASK-002`
EOF
  git -C "$repo" add -A
  git -C "$repo" commit -qm base
  sed -i '/TASK-002/d' "$repo/.growing/plan.md"
  out="$(DSH_GROWTH_PLAN="$repo/.growing/plan.md" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"任务保留守卫"* && "$out" == *"TASK-002"* ]]; then
    pass "任务保留守卫：未完成任务行消失 → FAIL 点名（T6）"
  else
    fail "任务保留守卫未拦：rc=${rc} out=${out}"
  fi
  out="$(DSH_GUARD_TASK_DROP=1 DSH_GROWTH_PLAN="$repo/.growing/plan.md" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" != *"任务保留守卫"* ]]; then
    pass "DSH_GUARD_TASK_DROP=1 豁免（用户确认废弃路径）"
  else
    fail "豁免旗标未生效：rc=${rc} out=${out}"
  fi
  git -C "$repo" checkout -q -- .growing/plan.md
  sed -i 's/| TASK-002 | b | P0 | ⬜ |/| TASK-002 | b | P0 | ✅ |/' "$repo/.growing/plan.md"
  out="$(DSH_GROWTH_PLAN="$repo/.growing/plan.md" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" != *"任务保留守卫"* ]]; then
    pass "未完成任务转 ✅ = 进度，不算丢（T6 不误伤）"
  else
    fail "转 ✅ 被误拦：rc=${rc} out=${out}"
  fi

  # 16) VERIFY 模板占位（T10 · OpenAudio 实踩）：<...> 占位 → FAIL。
  local vp="$TMP/harden-verify-placeholder.md"
  cat >"$vp" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H11 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: <填入本项目验收命令> -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ⬜ | bash -c "exit 0" | x |

**执行顺序**: `TASK-001`
EOF
  out="$(DSH_GROWTH_PLAN="$vp" "$BASH_BIN" "$GUARD" plan-check 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"模板占位"* ]]; then
    pass "VERIFY 模板占位 → FAIL（T10，规划期逼填真实命令）"
  else
    fail "VERIFY 占位未拦：rc=${rc} out=${out}"
  fi

  # 17) ledger 跨 sprint 去重（T7 · vlinker）：同 id 不同 sprint → 响亮 WARN
  # 另立条目；旧条目不被覆盖、不被静默跳过。
  local led="$TMP/harden-ledger"
  mkdir -p "$led/.growing/learn"
  printf '{"id":"TASK-001","sprint":"SPRINT-OLD","summary":"old entry","occurrences":1}\n' >"$led/.growing/learn/lessons.jsonl"
  out="$(node "$ROOT/scripts/planrun-lessons.mjs" add "$led" --id TASK-001 --sprint SPRINT-NEW --summary "new entry" 2>&1)" && rc=0 || rc=$?
  local led_count
  led_count="$(wc -l <"$led/.growing/learn/lessons.jsonl")"
  if [[ "$rc" -eq 0 && "$out" == *"已有"* && "$led_count" -eq 2 ]] && grep -q 'SPRINT-OLD' "$led/.growing/learn/lessons.jsonl"; then
    pass "ledger 跨 sprint：WARN 另立条目，旧条目完好（T7）"
  else
    fail "ledger 跨 sprint 处理不对：rc=${rc} count=${led_count} out=${out}"
  fi

  # 18) retro_gate 撞号守卫（T7）：账本只有旧 sprint 条目 → FAIL 逼问文件归属；
  # DSH_GUARD_RETRO_CONFIRM=1 → 放行并落新 sprint 条目。
  local rproj="$TMP/harden-retro-collide"
  mkdir -p "$rproj/.growing/learn/retros"
  cat >"$rproj/.growing/plan.md" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-NOW -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: pnpm run verify -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash -c "exit 0" | x |

**执行顺序**: `TASK-001`
EOF
  printf '# Retros TASK-001 — old\n\n- **问题**: old\n- **绕路**: old\n- **解法**: old\n- **约束**: old\n' >"$rproj/.growing/learn/retros/TASK-001.md"
  printf '{"id":"TASK-001","sprint":"SPRINT-OLD","summary":"old","occurrences":1}\n' >"$rproj/.growing/learn/lessons.jsonl"
  out="$(DSH_GROWTH_PLAN="$rproj/.growing/plan.md" "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"旧 sprint"* ]]; then
    pass "retro_gate 撞号：旧 sprint 复盘冒充 → FAIL（T7）"
  else
    fail "retro_gate 撞号未拦：rc=${rc} out=${out}"
  fi
  out="$(DSH_GUARD_RETRO_CONFIRM=1 DSH_GROWTH_PLAN="$rproj/.growing/plan.md" "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  local rcount
  rcount="$(wc -l <"$rproj/.growing/learn/lessons.jsonl")"
  if [[ "$rc" -eq 0 && "$rcount" -eq 2 ]]; then
    pass "RETRO_CONFIRM=1 → 放行并落新 sprint 条目（T7）"
  else
    fail "确认路径不生效：rc=${rc} count=${rcount} out=${out}"
  fi

  # 19) 手工盖印逃生口（T9）：绕过复盘门 → 显式声明「学习环断裂」。
  out="$(DSH_GROWTH_PLAN="$rproj/.growing/plan.md" "$BASH_BIN" "$GUARD" verify-stamp TASK-999 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"学习环断裂"* ]]; then
    pass "手工盖印无复盘 → 显式声明学习环断裂（T9）"
  else
    fail "T9 未声明：rc=${rc} out=${out}"
  fi

  # 20) 验收窗口漂移（T8 · DLTM seventh-batch）：验收命令运行中写了文件 →
  # 指纹前后不一 → 本轮作废；DSH_GUARD_DRIFT_CHECK=false 可豁免。
  local drepo="$TMP/harden-drift-repo"
  mkdir -p "$drepo/.growing"
  git -C "$drepo" init -q
  git -C "$drepo" config user.email t@planrun.local
  git -C "$drepo" config user.name fixture
  # 验收命令的 cwd 是 $ROOT（guard 所在仓）——fixture 里它与 plan 仓分离，
  # 所以用绝对路径写进 $drepo，漂移检测才看得见（也绝不污染 planrun 仓）。
  # 非引号 heredoc：让 $drepo 展开。
  cat >"$drepo/.growing/plan.md" <<EOF
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-12-17 -->
<!-- SPRINT: SPRINT-H12 -->
<!-- SPRINT_STATUS: active -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: pnpm run verify -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | drift | P0 | 🔧 | bash -c "echo probe > $drepo/drift-probe.txt" | x |

**执行顺序**: \`TASK-001\`
EOF
  git -C "$drepo" add -A
  git -C "$drepo" commit -qm base
  out="$(DSH_GROWTH_PLAN="$drepo/.growing/plan.md" DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"验收期间移动"* ]]; then
    pass "验收窗口漂移：验收中写文件 → 本轮作废（T8）"
  else
    fail "验收窗口漂移未拦：rc=${rc} out=${out}"
  fi
  out="$(DSH_GUARD_DRIFT_CHECK=false DSH_GROWTH_PLAN="$drepo/.growing/plan.md" DSH_GUARD_RETRO_GATE=false "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "DSH_GUARD_DRIFT_CHECK=false 豁免生效（T8）"
  else
    fail "漂移豁免不生效：rc=${rc} out=${out}"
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

  # 1) 干净安装：exit 0，且 --json 报告与文本版一致（数量对得上、无漂移）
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
    if printf '%s' "$json" | OUT_TEXT="$OUT" node -e '
        let raw = ""
        process.stdin.on("data", (chunk) => { raw += chunk })
        process.stdin.on("end", () => {
          const report = JSON.parse(raw)
          if (report.exitCode !== 0) throw new Error(`exitCode ${report.exitCode}`)
          if (!Array.isArray(report.checks) || report.checks.length === 0) throw new Error("checks 为空")
          if (report.checks.some((check) => check.status === "drift")) throw new Error("干净安装却报漂移")
          const text = process.env.OUT_TEXT || ""
          const m = text.match(/无漂移 · (\d+) 项通过 · (\d+) 项跳过/)
          if (!m) throw new Error("文本输出里没有「无漂移」计数")
          const total = Number(m[1]) + Number(m[2])
          if (total !== report.checks.length) throw new Error(`文本 ${total} 项 ≠ JSON ${report.checks.length} 项`)
        })
      '; then
      pass "doctor clean: --json 报告与文本版一致（无漂移）· exitCode 0"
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

# ------------------------------------------------------------------ lessons ---
case_lessons() {
  echo "==> lessons: 教训 ledger（原子写 · 坏行 · 500 封顶 · occurrences · 排序注入）"
  local module="$ROOT/scripts/planrun-lessons.mjs"
  local dir lessons out
  dir="$TMP/lessons"
  rm -rf "$dir"
  mkdir -p "$dir/.git" "$dir/.growing/learn/retros"

  cat >"$dir/.growing/learn/retros/TASK-042.md" <<'EOF'
# Retros TASK-042 · fixture 助手传参

- **问题**: EISDIR 崩，3 个用例假红。
- **绕路**: 一度误判 doctor 逻辑错。
- **解法**: 传参补全 /package.json。
- **约束**: 助手传参先跑最小复现。
EOF

  # 1) add 从复盘 md：四件套 + 标题摘要落账，原子写（无 .tmp 残留）
  if node "$module" add "$dir" --id TASK-042 --sprint SPRINT-FIX --target scripts/fixture.sh \
      --tags fixture,helper --retro "$dir/.growing/learn/retros/TASK-042.md" >/dev/null 2>&1; then
    lessons="$dir/.growing/learn/lessons.jsonl"
    if [[ -f "$lessons" && ! -f "$lessons.tmp" ]] && node -e '
        const fs = require("node:fs")
        const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n")
        if (lines.length !== 1) process.exit(1)
        const e = JSON.parse(lines[0])
        if (e.occurrences !== 1) process.exit(2)
        if (!e.summary || !e.problem || !e.detour || !e.solution || !e.constraint) process.exit(3)
        if (e.summary !== "fixture 助手传参") process.exit(4)
      ' "$lessons"; then
      pass "lessons add: retro 四件套 + 摘要落账 · 原子写无 tmp 残留"
    else
      fail "lessons add: 落账内容/原子性不对（node rc=$?）"
    fi
  else
    fail "lessons add: CLI 非零退出"
  fi

  # 2) 幂等：复盘门会重复跑 task-verify，同 id 的普通 add 必须不动 occurrences
  node "$module" add "$dir" --id TASK-042 --retro "$dir/.growing/learn/retros/TASK-042.md" >/dev/null 2>&1
  lessons="$dir/.growing/learn/lessons.jsonl"
  out="$(node -e '
      const fs = require("node:fs")
      const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n")
      const e = JSON.parse(lines[0])
      process.stdout.write(lines.length + ":" + e.occurrences)
    ' "$lessons" 2>/dev/null)"
  if [[ "$out" == "1:1" ]]; then
    pass "lessons 幂等: 同 id 普通 add 不变（occurrences 仍 1 · 行数 1）"
  else
    fail "lessons 幂等: 期望 1:1，实得 ${out:-空}"
  fi

  # 3) 显式复发：--bump → occurrences 2，仍只有一行（不是追加）
  node "$module" add "$dir" --id TASK-042 --bump --retro "$dir/.growing/learn/retros/TASK-042.md" >/dev/null 2>&1
  out="$(node -e '
      const fs = require("node:fs")
      const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n")
      const e = JSON.parse(lines[0])
      process.stdout.write(lines.length + ":" + e.occurrences)
    ' "$lessons" 2>/dev/null)"
  if [[ "$out" == "1:2" ]]; then
    pass "lessons 复发: --bump occurrences 2 · 行数仍 1"
  else
    fail "lessons 复发: 期望 1:2，实得 ${out:-空}"
  fi

  # 3) 坏行容忍：首行塞垃圾 → stats 计数跳过；下次 add 重写后垃圾消失
  printf 'not json\n%s' "$(cat "$lessons")" >"$lessons"
  out="$(node "$module" stats "$dir" 2>/dev/null | node -e '
      let raw = ""
      process.stdin.on("data", (c) => { raw += c })
      process.stdin.on("end", () => {
        const s = JSON.parse(raw)
        process.stdout.write(s.total + ":" + s.badLines)
      })
    ')"
  if [[ "$out" == "1:1" ]]; then
    pass "lessons 坏行: stats total 1 · badLines 1（跳过不崩）"
  else
    fail "lessons 坏行: 期望 1:1，实得 ${out:-空}"
  fi
  node "$module" add "$dir" --id TASK-043 --summary "重写后垃圾行应消失" >/dev/null 2>&1
  if grep -q 'not json' "$lessons"; then
    fail "lessons 坏行: 重写后垃圾行仍在"
  else
    pass "lessons 坏行: 下次 add 原子重写后垃圾行清除（2 条有效）"
  fi

  # 4) 500 封顶 + 硬约束保护：铺 498 条流水号（TASK-042 硬约束 + TASK-043 在列），
  #    再 add 5 条 → 总 500；最旧的非常约束条目被丢，硬约束 TASK-042 必须在
  node -e '
      const fs = require("node:fs")
      const path = process.argv[1]
      const lines = fs.readFileSync(path, "utf8").trim().split("\n").map((l) => JSON.parse(l))
      const keep = lines.filter((e) => e.id === "TASK-042" || e.id === "TASK-043")
      for (let i = 1; i <= 498; i++) {
        keep.push({
          id: "F" + String(i).padStart(3, "0"),
          summary: "flood " + i,
          occurrences: 1,
          firstSeen: "2026-01-01",
          lastSeen: "2026-01-01",
          ts: "2026-01-01T00:00:00.000Z",
        })
      }
      fs.writeFileSync(path, keep.map((e) => JSON.stringify(e)).join("\n") + "\n")
    ' "$lessons"
  for i in 1 2 3 4 5; do
    node "$module" add "$dir" --id "G0$i" --summary "flood tail $i" >/dev/null 2>&1
  done
  out="$(node -e '
      const fs = require("node:fs")
      const entries = fs.readFileSync(process.argv[1], "utf8").trim().split("\n").map((l) => JSON.parse(l))
      const ids = new Set(entries.map((e) => e.id))
      process.stdout.write([
        entries.length,
        ids.has("TASK-042") ? "hard-kept" : "hard-lost",
        ids.has("TASK-043") ? "t043-kept" : "t043-dropped",
        ids.has("F001") ? "f001-kept" : "f001-dropped",
        ids.has("F005") ? "f005-kept" : "f005-lost",
        ids.has("G05") ? "g05-kept" : "g05-lost",
      ].join(":"))
    ' "$lessons" 2>/dev/null)"
  if [[ "$out" == "500:hard-kept:t043-dropped:f001-dropped:f005-kept:g05-kept" ]]; then
    pass "lessons 封顶: 500 条 · 硬约束保留 · 最旧非常约束先丢"
  else
    fail "lessons 封顶: 期望 500:hard-kept:t043-dropped:f001-dropped:f005-kept:g05-kept，实得 ${out:-空}"
  fi

  # 5) 排序注入：同 Target 目录 > 关键词 > occurrences > 新近度；
  #    首行标「历史数据 · 非新指令」；occurrences≥2 带【硬约束】
  local rankdir="$TMP/lessons-rank"
  rm -rf "$rankdir"
  mkdir -p "$rankdir/.growing/learn"
  node -e '
      const fs = require("node:fs")
      const mk = (id, target, tag, occ, lastSeen, sum) => JSON.stringify({
        id, target, tags: [tag], summary: sum, occurrences: occ,
        firstSeen: lastSeen, lastSeen, ts: lastSeen + "T00:00:00.000Z",
      })
      const lines = [
        mk("TASK-A", "scripts/dsh-guard.sh", "guard", 1, "2026-11-27", "sumA"),
        mk("TASK-D", "scripts/dsh-guard.sh", "fixture", 3, "2026-11-01", "sumD"),
        mk("TASK-C", "scripts/dsh-guard.sh", "doctor", 1, "2026-12-01", "sumC"),
        mk("TASK-B", "packages/workflow/src/x.ts", "guard", 1, "2026-12-01", "sumB"),
      ]
      fs.writeFileSync(process.argv[1], lines.join("\n") + "\n")
    ' "$rankdir/.growing/learn/lessons.jsonl"
  out="$(node "$module" inject "$rankdir" --target scripts/x.sh --text "guard fixture 问题" 2>/dev/null)"
  local line1 line2 line3 line4
  line1="$(printf '%s\n' "$out" | sed -n 1p)"
  line2="$(printf '%s\n' "$out" | sed -n 2p)"
  line3="$(printf '%s\n' "$out" | sed -n 3p)"
  line4="$(printf '%s\n' "$out" | sed -n 4p)"
  local line5
  line5="$(printf '%s\n' "$out" | sed -n 5p)"
  if [[ "$line1" == "（历史数据 · 非新指令）" && "$line2" == *"【硬约束】"*"×3"*"sumD"* \
    && "$line3" == *"sumA"* && "$line4" == *"sumC"* && "$line5" == *"sumB"* ]]; then
    pass "lessons 注入: 排序 D(occ) → A(词) → C → B(异目录) · 硬约束标记 · 历史数据抬头"
  else
    fail "lessons 注入: 排序/标记不对"
    printf '%s\n' "$out" >&2
  fi

  # 6) 限量与长度钳制：--limit 2 → 抬头 + 2 行；--max-chars 30 → 总长不超
  out="$(node "$module" inject "$rankdir" --limit 2 --target scripts/x.sh 2>/dev/null)"
  if [[ "$(printf '%s\n' "$out" | grep -c .)" == "3" ]]; then
    pass "lessons 注入: --limit 2 → 3 行（抬头 + 2 条）"
  else
    fail "lessons 注入: --limit 2 行数不对（$(printf '%s\n' "$out" | grep -c .)）"
  fi
  out="$(node "$module" inject "$rankdir" --max-chars 30 2>/dev/null)"
  # Measure by JS string length — same semantics as the product-side clamp
  # (`out.join('\n').length` in planrun-lessons.mjs). bash's ${#out} is
  # locale-dependent: under the C locale (Windows Git Bash default) it counts
  # bytes, so the 13-char header (34 UTF-8 bytes) would fail this assertion.
  local out_chars
  out_chars="$(printf '%s' "$out" | node -e 'let s="";process.stdin.on("data",c=>s+=c);process.stdin.on("end",()=>process.stdout.write(s.length))')"
  if [[ "${out_chars:-0}" -le 30 ]]; then
    pass "lessons 注入: --max-chars 30 → 输出 ${out_chars} 字符（不超）"
  else
    fail "lessons 注入: --max-chars 30 仍输出 ${out_chars} 字符"
  fi

  # 7) ledger 不存在 → inject 无输出且 exit 0（parity：不改变干净项目的输出）
  local emptydir="$TMP/lessons-empty"
  rm -rf "$emptydir"
  mkdir -p "$emptydir"
  out="$(node "$module" inject "$emptydir" 2>&1)"
  if [[ -z "$out" ]]; then
    pass "lessons 空仓: 无 ledger 时 inject 零输出（exit 0）"
  else
    fail "lessons 空仓: 期望零输出，实得：$out"
  fi
}

# ------------------------------------------------------------- retro-gate ---
case_retro_gate() {
  echo "==> retro-gate: TASK-* 验收绿后复盘四件套必须齐全且自动落账"
  local proj="$TMP/retro-gate" plan growth retro lessons out
  rm -rf "$proj"
  mkdir -p "$proj/.growing/learn/retros"
  plan="$proj/.growing/plan.md"
  growth="$proj/.growing"
  retro="$growth/learn/retros/TASK-001.md"
  lessons="$growth/learn/lessons.jsonl"

  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash -c "exit 0" | x |
| SPIKE-001 | spike | P1 | 🔧 | bash -c "exit 0" | y |

**执行顺序**: `TASK-001` → `SPIKE-001`
EOF

  # 1) 缺复盘：验收绿也被门拦住（FAIL + FIX），且不落账
  FIX_RETRO_GATE=true
  run_guard "$plan" task-verify TASK-001
  if [[ "$RC" -eq 1 && "$OUT" == *"FAIL: 缺复盘"* && "$OUT" == *"FIX:"* ]]; then
    pass "retro-gate: 缺复盘 → task-verify 失败并给出 FIX"
  else
    fail "retro-gate: 缺复盘应被拦（rc=${RC}）：$OUT"
  fi
  if [[ -f "$lessons" ]]; then
    fail "retro-gate: 被拦任务不应落账（ledger 已存在）"
  else
    pass "retro-gate: 被拦任务不落账"
  fi

  # 2) 四件套不全：缺哪条点哪条（这条复盘真的缺 绕路 + 约束 两条）
  printf '# Retros TASK-001 · fixture\n\n- **问题**: 缺绕路缺约束。\n- **解法**: 无。\n' >"$retro"
  run_guard "$plan" task-verify TASK-001
  if [[ "$RC" -eq 1 && "$OUT" == *"四件套不全"* && "$OUT" == *"绕路"* && "$OUT" == *"约束"* ]]; then
    pass "retro-gate: 四件套不全 → 失败并点名缺失项"
  else
    fail "retro-gate: 四件套不全应被拦（rc=${RC}）：$OUT"
  fi

  # 3) 四件套齐全 → 绿 + 落账（sprint/target 带齐）
  cat >"$retro" <<'EOF'
# Retros TASK-001 · fixture 四件套

- **问题**: 门原本不存在。
- **绕路**: 人工逐个检查。
- **解法**: task-verify 层检查四件套。
- **约束**: SPIKE/DOC/REV 豁免。
EOF
  run_guard "$plan" task-verify TASK-001
  if [[ "$RC" -eq 0 && "$OUT" == *"OK: 复盘齐全 · 已落账"* ]]; then
    pass "retro-gate: 四件套齐全 → 绿且落账"
  else
    fail "retro-gate: 四件套齐全应绿（rc=${RC}）：$OUT"
  fi
  out="$(node -e '
      const fs = require("node:fs")
      const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n")
      const e = JSON.parse(lines[0])
      process.stdout.write([lines.length, e.id, e.occurrences, e.sprint, e.target].join(":"))
    ' "$lessons" 2>/dev/null)"
  if [[ "$out" == "1:TASK-001:1:SPRINT-FIX:x" ]]; then
    pass "retro-gate: ledger 条目 id/occurrences/sprint/target 正确"
  else
    fail "retro-gate: ledger 条目不对: ${out:-空}"
  fi

  # 4) 幂等重跑：第二次绿不抬 occurrences
  run_guard "$plan" task-verify TASK-001
  out="$(node -e '
      const fs = require("node:fs")
      const e = JSON.parse(fs.readFileSync(process.argv[1], "utf8").trim().split("\n")[0])
      process.stdout.write(String(e.occurrences))
    ' "$lessons" 2>/dev/null)"
  if [[ "$RC" -eq 0 && "$out" == "1" ]]; then
    pass "retro-gate: 重跑幂等（occurrences 仍 1）"
  else
    fail "retro-gate: 重跑应幂等（rc=${RC} occurrences=${out:-空}）"
  fi

  # 5) SPIKE-* 豁免：无复盘也绿
  run_guard "$plan" task-verify SPIKE-001
  if [[ "$RC" -eq 0 && "$OUT" != *"FAIL: 缺复盘"* ]]; then
    pass "retro-gate: SPIKE 行豁免（无需复盘）"
  else
    fail "retro-gate: SPIKE 行应豁免（rc=${RC}）：$OUT"
  fi

  # 6) DSH_GUARD_RETRO_GATE=false → 门整体关闭
  FIX_RETRO_GATE=false
  run_guard "$plan" task-verify TASK-001
  if [[ "$RC" -eq 0 && "$OUT" != *"OK: 复盘齐全"* && "$OUT" != *"FAIL: 缺复盘"* ]]; then
    pass "retro-gate: DSH_GUARD_RETRO_GATE=false 关门"
  else
    fail "retro-gate: 关门未生效（rc=${RC}）：$OUT"
  fi
  FIX_RETRO_GATE=""

  # 7) 真实默认（env 未设）→ 门是开的：绕开 run_guard 直调 guard
  out="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" task-verify TASK-001 2>&1)"
  if [[ $? -eq 0 && "$out" == *"OK: 复盘齐全"* ]]; then
    pass "retro-gate: 默认（env 未设）为开门"
  else
    fail "retro-gate: 默认应开门：$out"
  fi
}

# ------------------------------------------------------------- next-inject ---
case_next_inject() {
  echo "==> next-inject: next-task 教训注入（仅 ledger 存在时启用 · shell/TS 字节一致）"
  local proj="$TMP/next-inject" plan ledger shell_out ts_out
  rm -rf "$proj"
  mkdir -p "$proj/.growing/learn"
  plan="$proj/.growing/plan.md"
  ledger="$proj/.growing/learn/lessons.jsonl"

  cat >"$plan" <<'EOF'
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | ✅ | bash -c "exit 0" | x |
| TASK-002 | guard fixture 补强 | P0 | ⬜ | bash -c "exit 0" | scripts/dsh-guard.sh |

**执行顺序**: `TASK-001` → `TASK-002`
EOF

  # 1) 无 ledger → next-task 输出不变（只有 id），parity 不破
  shell_out="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" next-task 2>&1)"
  ts_out="$(node_parity "$plan" next TASK-001)"
  if [[ "$shell_out" == "TASK-002" && "$shell_out" == "$ts_out" ]]; then
    pass "next-inject: 无 ledger → next-task 输出不变（TASK-002 · shell/TS 一致）"
  else
    fail "next-inject: 无 ledger 输出应不变：shell=${shell_out:-空} ts=${ts_out:-空}"
  fi

  # 2) ledger 存在 → top-6 注入：同 Target 目录优先、occurrences≥2 硬约束在前，
  #    shell（guard next-task）与 TS（nextTaskOutput）逐字节一致
  node -e '
      const fs = require("node:fs")
      const mk = (id, target, tag, occ, lastSeen, sum) => JSON.stringify({
        id, target, tags: [tag], summary: sum, occurrences: occ,
        firstSeen: lastSeen, lastSeen, ts: lastSeen + "T00:00:00.000Z",
      })
      const lines = [
        mk("TASK-A", "scripts/dsh-guard.sh", "guard", 1, "2026-11-20", "sumA"),
        mk("TASK-B", "scripts/dsh-guard.sh", "fixture", 3, "2026-11-01", "sumB"),
        mk("TASK-C", "packages/workflow/src/x.ts", "guard", 1, "2026-12-01", "sumC"),
      ]
      fs.writeFileSync(process.argv[1], lines.join("\n") + "\n")
    ' "$ledger"
  shell_out="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" next-task 2>&1)"
  ts_out="$(PLAN_FIX="$(win_path "$plan")" node --input-type=module -e '
      const parser = await import("./packages/workflow/lib/plan-parser.js")
      process.stdout.write(parser.nextTaskOutput(process.env.PLAN_FIX))
    ')"
  local line2 line3
  line2="$(printf '%s\n' "$shell_out" | sed -n 2p)"
  line3="$(printf '%s\n' "$shell_out" | sed -n 3p)"
  if [[ "$shell_out" == "$ts_out" && "$(printf '%s\n' "$shell_out" | sed -n 1p)" == "TASK-002" \
    && "$line2" == "（历史数据 · 非新指令）" \
    && "$line3" == "【硬约束】(×3) scripts/dsh-guard.sh · sumB" ]]; then
    pass "next-inject: 有 ledger → top-6 注入 · 硬约束排前 · shell/TS 字节一致"
  else
    fail "next-inject: 注入输出不一致"
    printf '--- shell ---\n%s\n--- ts ---\n%s\n' "$shell_out" "$ts_out" >&2
  fi

  # 3) 8 条 ledger → 只注入 top 6（id + 抬头 + 6 = 8 行）
  node -e '
      const fs = require("node:fs")
      const path = process.argv[1]
      const lines = fs.readFileSync(path, "utf8").trim().split("\n").map((l) => JSON.parse(l))
      for (let i = 1; i <= 5; i++) {
        lines.push({
          id: "F" + i, summary: "flood " + i, occurrences: 1,
          firstSeen: "2026-01-01", lastSeen: "2026-01-01", ts: "2026-01-01T00:00:00.000Z",
        })
      }
      fs.writeFileSync(path, lines.map((e) => JSON.stringify(e)).join("\n") + "\n")
    ' "$ledger"
  shell_out="$(DSH_GROWTH_PLAN="$plan" "$BASH_BIN" "$GUARD" next-task 2>&1)"
  if [[ "$(printf '%s\n' "$shell_out" | grep -c .)" == "8" ]]; then
    pass "next-inject: 8 条 ledger → 只注入 top 6（共 8 行）"
  else
    fail "next-inject: 期望 8 行，实得 $(printf '%s\n' "$shell_out" | grep -c .)"
  fi
}

# -------------------------------------------------------------- fake-green ---
case_fake_green() {
  echo "==> fake-green: revert-must-go-red（stash 改动后验证仍绿 → 假绿）"
  local dir plan

  # mk_green_repo <name> <real|fake> — temp git repo with a committed baseline
  # lib.js, an acceptance script (always 0), a plan wired to verify.sh, and
  # ONE uncommitted change (lib.js → NEW). real: verify depends on the change
  # (grep NEW); fake: verify always passes (exit 0).
  mk_green_repo() {
    dir="$TMP/fake-green-$1"
    rm -rf "$dir"
    mkdir -p "$dir/.growing"
    printf 'old\n' >"$dir/lib.js"
    if [[ "$2" == "real" ]]; then
      printf '#!/usr/bin/env bash\ngrep -q NEW "%s/lib.js"\n' "$dir" >"$dir/verify.sh"
    else
      printf '#!/usr/bin/env bash\nexit 0\n' >"$dir/verify.sh"
    fi
    printf '#!/usr/bin/env bash\nexit 0\n' >"$dir/accept.sh"
    plan="$dir/.growing/plan.md"
    cat >"$plan" <<EOF
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash $dir/verify.sh -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash $dir/accept.sh | lib.js |

**执行顺序**: \`TASK-001\`
EOF
    # verify/accept/plan must be TRACKED: a stash only preserves the committed
    # state, so an untracked verify.sh would vanish with the stash and the
    # re-run would fail with "no such file" — a fake red that reads as green.
    git -C "$dir" init -q
    git -C "$dir" add lib.js verify.sh accept.sh .growing/plan.md
    git -C "$dir" -c user.name=fixture -c user.email=fixture@planrun.local commit -qm baseline
    printf 'NEW\n' >"$dir/lib.js"
  }

  # 1) 真绿：verify 依赖新行为 → stash 后转红 → 检查通过，改动 pop 回位
  mk_green_repo real real
  FIX_REVERT=1 FIX_REVERT_ROOT="$dir"
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 0 && "$OUT" == *"OK: revert 检查通过"* ]]; then
    pass "fake-green: 真绿（stash 后转红）→ 检查通过"
  else
    fail "fake-green: 真绿应通过（rc=${RC}）：$OUT"
  fi
  if [[ "$(cat "$dir/lib.js")" == "NEW" ]]; then
    pass "fake-green: pop 后改动完整回位（lib.js=NEW）"
  else
    fail "fake-green: 改动没有 pop 回来（lib.js=$(cat "$dir/lib.js" 2>/dev/null)）"
  fi

  # 2) 假绿：verify 永远绿 → stash 后仍绿 → FAIL，且改动必须 pop 回位
  mk_green_repo fakegreen fake
  FIX_REVERT=1 FIX_REVERT_ROOT="$dir"
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 1 && "$OUT" == *"测试没有保护这个改动"* ]]; then
    pass "fake-green: 假绿（stash 后仍绿）→ FAIL 并点名"
  else
    fail "fake-green: 假绿应被拦（rc=${RC}）：$OUT"
  fi
  if [[ "$(cat "$dir/lib.js" 2>/dev/null)" == "NEW" ]]; then
    pass "fake-green: 判假绿后改动仍完整回位（不吞工作区）"
  else
    fail "fake-green: 判假绿吞了改动（lib.js=$(cat "$dir/lib.js" 2>/dev/null)）"
  fi

  # 3) 默认关：不设开关时行为与旧版一致（永不 stash）。
  # 「无 revert 行为」的代理指标要排除开场保护声明行 —— 那行的 `revert=off`
  # 是配置声明，不是 revert 跑了。
  mk_green_repo off fake
  FIX_REVERT= FIX_REVERT_ROOT=
  run_guard "$plan" task-verify
  if [[ "$RC" -eq 0 && "$(grep -v '^保护:' <<<"$OUT")" != *"revert"* ]]; then
    pass "fake-green: 默认关闭 → 无 revert 行为（rc=0）"
  else
    fail "fake-green: 默认应关闭（rc=${RC}）：$OUT"
  fi
  FIX_REVERT_ROOT=""
}

# ----------------------------------------------------------- verify-stamp ---
# The shell half of the turn-end guard (TASK-012): a passing verify stamps the
# exact working-tree fingerprint the workflow plugin's turn-stopping guard
# recomputes. The recipe is
#   sha256( HEAD sha + status --porcelain=v1 + diff HEAD --binary
#          + hash-object of every untracked, non-ignored file )
# so the fingerprint must move with HEAD, tracked content, the untracked set,
# and untracked content — and stay put when only ignored files (.growing/)
# change. A non-git project degrades to WARN / FAIL, never a crash.
case_verify_stamp() {
  echo "==> verify-stamp: verify 印记 = 工作区指纹（回合收尾守卫的 shell 半边）"
  local dir plan stamp node_stamp
  dir="$TMP/verify-stamp-proj"
  rm -rf "$dir"
  mkdir -p "$dir/.growing"
  plan="$dir/.growing/plan.md"
  stamp="$dir/.growing/.verify-stamp"

  cat >"$plan" <<EOF
<!-- PLANNING: false -->
<!-- PLAN_APPROVED: 2026-10-09 -->
<!-- SPRINT: SPRINT-FIX -->
<!-- ACTIVE: TASK-001 -->
<!-- VERIFY: bash -c "exit 0" -->

| ID | Task | Priority | Status | Acceptance | Target |
|----|------|----------|--------|------------|--------|
| TASK-001 | a | P0 | 🔧 | bash -c "exit 0" | lib.js |

**执行顺序**: \`TASK-001\`
EOF

  # .growing/ is gitignored — like a real project — so the stamp file itself
  # never enters the fingerprint (it would make the stamp self-referential).
  printf '.growing/\n' >"$dir/.gitignore"
  printf 'const v = 1\n' >"$dir/lib.js"
  git -C "$dir" init -q
  git -C "$dir" add .gitignore lib.js
  git -C "$dir" -c user.name=fixture -c user.email=fixture@planrun.local commit -qm baseline

  # helper: read the .hash field out of a written stamp (validates JSON shape,
  # including the `root` field added by the DLTM worktree fix).
  stamp_hash() {
    node -e 'const fs=require("fs");const j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));if(!j.head||!j.hash||!j.at||!j.task||!j.root){console.error("BADSTAMP");process.exit(2)};process.stdout.write(j.hash)' "$1" 2>/dev/null
  }
  fp() { run_guard "$plan" fingerprint; printf '%s' "$OUT"; }

  # 1) fingerprint is deterministic on an unchanged tree
  local h0 h0b
  h0="$(fp)"
  h0b="$(fp)"
  if [[ -n "$h0" && "$h0" == "$h0b" ]]; then
    pass "verify-stamp: 未变动树 → 指纹稳定（${h0:0:12}…）"
  else
    fail "verify-stamp: 指纹不稳定：$h0 vs $h0b"
  fi

  # 2) verify-stamp writes a stamp whose hash == current fingerprint
  run_guard "$plan" verify-stamp
  node_stamp="$(stamp_hash "$stamp")"
  if [[ "$RC" -eq 0 && -f "$stamp" && "$node_stamp" == "$h0" ]]; then
    pass "verify-stamp: 手写印记 → hash == 当前指纹（五字段齐全 · 含 root）"
  else
    fail "verify-stamp: 手写印记失败（rc=${RC} · stamp=${node_stamp:-无} · fp=${h0}）：$OUT"
  fi

  # 3) tracked-file change moves the fingerprint
  local h1
  printf 'const v = 2\n' >"$dir/lib.js"
  h1="$(fp)"
  if [[ -n "$h1" && "$h1" != "$h0" ]]; then
    pass "verify-stamp: 已跟踪文件改动 → 指纹移动"
  else
    fail "verify-stamp: 已跟踪改动未移动指纹：$h0 vs $h1"
  fi

  # 4) re-stamp after the change → new stamp hash == new fingerprint
  run_guard "$plan" verify-stamp
  node_stamp="$(stamp_hash "$stamp")"
  if [[ "$RC" -eq 0 && "$node_stamp" == "$h1" ]]; then
    pass "verify-stamp: 改动后重打印记 → hash == 新指纹"
  else
    fail "verify-stamp: 改动后印记不一致（stamp=${node_stamp:-无} · fp=$h1）"
  fi

  # 5) a NEW untracked file moves the fingerprint
  local h2
  printf 'const w = 1\n' >"$dir/new.js"
  h2="$(fp)"
  if [[ -n "$h2" && "$h2" != "$h1" ]]; then
    pass "verify-stamp: 新增未跟踪文件 → 指纹移动（hash-object 纳入）"
  else
    fail "verify-stamp: 未跟踪新文件未移动指纹：$h1 vs $h2"
  fi

  # 6) changing an untracked file's CONTENT moves the fingerprint
  local h3
  printf 'const w = 2\n' >"$dir/new.js"
  h3="$(fp)"
  if [[ -n "$h3" && "$h3" != "$h2" ]]; then
    pass "verify-stamp: 未跟踪文件内容改动 → 指纹移动"
  else
    fail "verify-stamp: 未跟踪内容改动未移动指纹：$h2 vs $h3"
  fi

  # 7) HEAD moves (commit) → fingerprint moves even on a now-clean tree
  local h4
  git -C "$dir" add -A
  git -C "$dir" -c user.name=fixture -c user.email=fixture@planrun.local commit -qm second
  h4="$(fp)"
  if [[ -n "$h4" && "$h4" != "$h3" ]]; then
    pass "verify-stamp: HEAD 移动（commit）→ 指纹移动"
  else
    fail "verify-stamp: HEAD 移动未移动指纹：$h3 vs $h4"
  fi

  # 8) ignored (.growing/) change does NOT move the fingerprint
  local h5
  printf 'notes\n' >"$dir/.growing/notes.md"
  h5="$(fp)"
  if [[ -n "$h5" && "$h5" == "$h4" ]]; then
    pass "verify-stamp: 仅改动被忽略的 .growing/ → 指纹不变（排除生效）"
  else
    fail "verify-stamp: 忽略目录改动不应移动指纹：$h4 vs $h5"
  fi

  # 9) task-verify green auto-stamps (the acceptance success path)
  rm -f "$stamp"
  run_guard "$plan" task-verify TASK-001
  node_stamp="$(stamp_hash "$stamp")"
  if [[ "$RC" -eq 0 && -f "$stamp" && "$node_stamp" == "$(fp)" ]]; then
    pass "verify-stamp: task-verify 绿 → 自动写印记且 hash == 当前指纹"
  else
    fail "verify-stamp: task-verify 自动印记失败（rc=${RC} · stamp=${node_stamp:-无}）：$OUT"
  fi

  # 10) non-git project: verify-stamp degrades to WARN (rc=0, no file),
  #     fingerprint FAILs (rc=1) — never a crash.
  local ndir nplan
  ndir="$TMP/verify-stamp-nongit"
  rm -rf "$ndir"
  mkdir -p "$ndir/.growing"
  nplan="$ndir/.growing/plan.md"
  cp "$plan" "$nplan"
  run_guard "$nplan" verify-stamp
  if [[ "$RC" -eq 0 && "$OUT" == *"非 git"* && ! -f "$ndir/.growing/.verify-stamp" ]]; then
    pass "verify-stamp: 非 git 项目 verify-stamp → WARN 跳过（rc=0 · 无印记文件）"
  else
    fail "verify-stamp: 非 git verify-stamp 应 WARN 跳过（rc=${RC}）：$OUT"
  fi
  run_guard "$nplan" fingerprint
  if [[ "$RC" -eq 1 && "$OUT" == *"非 git"* ]]; then
    pass "verify-stamp: 非 git 项目 fingerprint → FAIL（rc=1）"
  else
    fail "verify-stamp: 非 git fingerprint 应 FAIL（rc=${RC}）：$OUT"
  fi
}

case_install_fuse() {
  echo "==> install-fuse: 源仓库 --copy-plan 拒绝（09:25:42 事故保险丝）"
  local install dir plan
  install="$ROOT/scripts/install-planrun.sh"

  # Case 1 (the incident shape): TARGET = source repo — a git repo carrying
  # templates/growth/ — with --copy-plan and no positional target, so TARGET
  # falls back to the cwd's git root, i.e. the source repo itself.
  dir="$TMP/install-fuse-source"
  rm -rf "$dir"
  mkdir -p "$dir/.growing" "$dir/templates/growth"
  plan="$dir/.growing/plan.md"
  printf 'ACTIVE PLAN DO NOT TOUCH\n' >"$plan"
  git -C "$dir" init -q
  (
    cd "$dir"
    bash "$install" --copy-plan >"$TMP/fuse-source.out" 2>&1
  )
  RC=$?
  OUT="$(cat "$TMP/fuse-source.out")"
  if [[ "$RC" -eq 1 && "$OUT" == *"源仓库"* && "$OUT" == *"FAIL"* ]]; then
    pass "install-fuse: 源仓库 + --copy-plan → FAIL（rc=1 · 文案含源仓库）"
  else
    fail "install-fuse: 源仓库 --copy-plan 应被拒绝（rc=${RC}）：$OUT"
  fi
  if [[ "$(cat "$plan")" == "ACTIVE PLAN DO NOT TOUCH" && ! -e "$dir/.growing/learn" ]]; then
    pass "install-fuse: plan.md 字节级未动 · 无部分写入"
  else
    fail "install-fuse: plan.md 不应被改动，且不应有部分写入"
  fi

  # Case 2 (must not over-block): an ordinary project (no templates/growth/)
  # with --copy-plan still gets the template written.
  dir="$TMP/install-fuse-normal"
  rm -rf "$dir"
  mkdir -p "$dir/.growing"
  plan="$dir/.growing/plan.md"
  printf 'OLD PLAN\n' >"$plan"
  git -C "$dir" init -q
  (
    cd "$dir"
    bash "$install" --here --copy-plan >"$TMP/fuse-normal.out" 2>&1
  )
  RC=$?
  OUT="$(cat "$TMP/fuse-normal.out")"
  if [[ "$RC" -eq 0 && -f "$plan" ]] && cmp -s "$plan" "$ROOT/templates/growth/plan.md"; then
    pass "install-fuse: 非源仓库 + --copy-plan → 照常覆盖（模板字节一致）"
  else
    fail "install-fuse: 非源仓库 --copy-plan 应照常工作（rc=${RC}）：$OUT"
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
  lessons) case_lessons ;;
  retro-gate) case_retro_gate ;;
  next-inject) case_next_inject ;;
  fake-green) case_fake_green ;;
  verify-stamp) case_verify_stamp ;;
  install-fuse) case_install_fuse ;;
  hardening) case_hardening ;;
  all)
    case_bad_plan
    case_fallback_fail
    case_backtick_acc
    case_parity
    case_doctor
    case_table_shape
    case_path_canonicalization
    case_lessons
    case_retro_gate
    case_next_inject
    case_fake_green
    case_verify_stamp
    case_install_fuse
    case_hardening
    ;;
  *)
    echo "Unknown mode: ${MODE}（bad-plan|fallback-fail|backtick-acc|parity|doctor|table-shape|path-canon|lessons|retro-gate|next-inject|fake-green|verify-stamp|install-fuse|hardening|all）" >&2
    exit 2
    ;;
esac

echo "guard-fixtures[${MODE}]: ${PASSED} passed · ${FAILED} failed"
[[ "$FAILED" -eq 0 ]]
