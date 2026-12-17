#!/usr/bin/env bash
# dsh-guard.sh — workflow guard MVP for PlanRun (gate-check · plan-check · task-verify · next-task)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Nested bash calls must not depend on `bash` being on PATH: on Windows the
# launcher may have resolved a Git bash that is not exported to this shell.
BASH_BIN="${BASH:-$(command -v bash 2>/dev/null || command -v sh)}"
SC_SKIP_PREFIXES="${SC_SKIP_PREFIXES:-REV- SPIKE- DOC-}"
HEURISTICS_ENABLED="${DSH_GUARD_HEURISTICS:-true}"
FALLBACK_VERIFY="${DSH_GUARD_FALLBACK_VERIFY:-}"
# `eval` runs text taken from the plan file, so it is a local code-execution
# surface. Keep it on by default (existing plans rely on it) but make it a
# documented switch, and always echo what is about to run.
EXEC_ENABLED="${DSH_GUARD_EXEC:-true}"
# Retro gate: after a TASK-* acceptance passes, the four-bullet retro must
# exist under <growth>/learn/retros/<id>.md and is auto-recorded into the
# lessons ledger. false keeps task-verify acceptance-only.
RETRO_GATE_ENABLED="${DSH_GUARD_RETRO_GATE:-true}"
# Revert-must-go-red (fake-green guard, absorbed from dsh-workplan g1.5):
# opt-in. After a passing acceptance, stash the uncommitted changes and re-run
# VERIFY — it must go red. Still green means the tests do not actually protect
# this change. DSH_GUARD_REVERT_ROOT lets fixtures point at a temp repo.
REVERT_CHECK_ENABLED="${DSH_GUARD_REVERT_CHECK:-}"
case "$REVERT_CHECK_ENABLED" in
  1|true) REVERT_CHECK_ENABLED="true" ;;
  *) REVERT_CHECK_ENABLED="" ;;
esac
REVERT_GIT_ROOT="${DSH_GUARD_REVERT_ROOT:-$ROOT}"
# Verify stamp: records the working-tree fingerprint a passing verify saw.
# @planrun/workflow's turn-end guard (turn-guard.ts, agent/turn-stopping)
# recomputes the same fingerprint and holds the turn (steer 打回) when the tree
# moved on without a successful verify in between. DSH_GUARD_STAMP_ROOT points
# fixtures at a temp repo; the default is the git root containing the plan.
STAMP_GIT_ROOT="${DSH_GUARD_STAMP_ROOT:-}"
# Acceptance/VERIFY timeout (absorbed from code-sop-team's sop_gate: a hung
# acceptance — watch mode, an interactive prompt, a dead loop — must never
# hold the guard forever; a branch with no exit is the same class of bug as
# the sprints 62/63 steer loop). Default 600s · 0 = unlimited · cap 86400s ·
# non-integer → WARN + default. Timeout rc is 124 (GNU timeout's code), and
# callers map it to a FAIL — never to a pass.
VERIFY_TIMEOUT_RAW="${DSH_GUARD_TIMEOUT:-600}"
MAX_VERIFY_TIMEOUT=86400
# task-verify mutex: revert_check stashes/pops the working tree, so two
# concurrent task-verifies would interleave their stashes and corrupt it.
# mkdir is the atomic primitive; owner.json carries pid + ts; a lock held
# past the stale horizon is a crashed-process leftover and gets cleared.
# Fail-closed: wait at most DSH_GUARD_LOCK_WAIT (default 5s), then FAIL.
LOCK_STALE_FLOOR=120
LOCK_DEFAULT_WAIT="${DSH_GUARD_LOCK_WAIT:-5}"
[[ "$LOCK_DEFAULT_WAIT" =~ ^[0-9]+$ ]] || LOCK_DEFAULT_WAIT=5
if command -v sha256sum >/dev/null 2>&1; then
  SHA256_BIN="sha256sum"
else
  SHA256_BIN="shasum -a 256"
fi

resolve_plan_file() {
  local candidate dir plan_env
  if [[ -n "${DSH_GROWTH_PLAN:-}" ]]; then
    plan_env="${DSH_GROWTH_PLAN}"
    # GNU dirname/basename split on "/" only: a Windows-style value such as
    # E:\repo\.dsh\growth\plan.md produced "<cwd>/E:\repo\...plan.md" and the
    # guard then reported "plan 不存在" for a file that exists.
    if command -v cygpath >/dev/null 2>&1; then
      plan_env="$(cygpath -u "$plan_env" 2>/dev/null || printf '%s' "$plan_env")"
    fi
    if [[ -f "$plan_env" ]]; then
      echo "$(cd "$(dirname "$plan_env")" && pwd)/$(basename "$plan_env")"
      return 0
    fi
    echo "FAIL: DSH_GROWTH_PLAN 不存在: ${DSH_GROWTH_PLAN}" >&2
    return 1
  fi
  dir="$(pwd)"
  while [[ "$dir" != "/" ]]; do
    for candidate in "$dir/.growing/plan.md" "$dir/.dsh/growth/plan.md"; do
      if [[ -f "$candidate" ]]; then
        echo "$(cd "$(dirname "$candidate")" && pwd)/$(basename "$candidate")"
        return 0
      fi
    done
    dir="$(dirname "$dir")"
  done
  for candidate in "$ROOT/.growing/plan.md" "$ROOT/.dsh/growth/plan.md"; do
    if [[ -f "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  echo ""
  return 0
}

resolve_fallback_verify() {
  if [[ -n "$FALLBACK_VERIFY" ]]; then
    echo "$FALLBACK_VERIFY"
    return 0
  fi
  if [[ -f "$ROOT/scripts/verify.sh" ]]; then
    echo "./scripts/verify.sh"
    return 0
  fi
  if [[ -f "$ROOT/scripts/verify-planrun.sh" ]]; then
    echo "./scripts/verify-planrun.sh"
    return 0
  fi
  echo "./scripts/verify.sh"
}

FALLBACK_VERIFY="$(resolve_fallback_verify)"

PLAN="$(resolve_plan_file)" || exit 1
export SC_SKIP_PREFIXES
# shellcheck source=plan-parse.sh
source "$ROOT/scripts/plan-parse.sh" "$PLAN"

cmd="${1:-status}"

# Commands that only read the plan used to fall through to plan-parse.sh with an
# empty path, where `PLAN_FILE="${1:-plan.md}"` silently parsed a stray
# ./plan.md from the cwd. Refuse instead.
require_plan() {
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    echo "FAIL: plan 不存在（.growing/plan.md · 或旧路径 · 或 DSH_GROWTH_PLAN）" >&2
    return 1
  fi
}

gate_check() {
  local reason
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    echo "=== dsh-guard gate-check ==="
    echo "BLOCK: plan 不存在（.growing/plan.md · 或旧路径 · 或 DSH_GROWTH_PLAN）"
    return 1
  fi
  reason="$(plan_gate_ok || true)"
  echo "=== dsh-guard gate-check ==="
  echo "plan: $PLAN"
  case "$reason" in
    OK)
      echo "OK: PLAN_APPROVED=$(plan_plan_approved) · SPRINT=$(plan_sprint) · ACTIVE=$(plan_active)"
      return 0
      ;;
    PLANNING)
      echo "BLOCK: PLANNING=true — 请先 sprint-plan 完成规划并设 PLANNING:false"
      return 1
      ;;
    NO_APPROVAL)
      echo "BLOCK: 无 PLAN_APPROVED — 请先 sprint-plan 确认规划并写入日期"
      return 1
      ;;
    *)
      echo "BLOCK: 未知闸门状态"
      return 1
      ;;
  esac
}

plan_check() {
  local issues=0 fails=0
  echo "=== dsh-guard plan-check ==="
  echo "plan: ${PLAN:-（未找到）}"
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    echo "FAIL: plan 不存在"
    return 1
  fi
  if ! grep -q '| ⬜ |' "$PLAN" 2>/dev/null && ! grep -q '| 🔧 |' "$PLAN" 2>/dev/null \
    && ! grep -qE '\| ACTIVE \|' "$PLAN" 2>/dev/null; then
    if ! plan_sprint_appears_closed; then
      echo "WARN: 无活跃 ⬜/🔧/ACTIVE 任务"
      issues=$((issues + 1))
    fi
  fi
  if [[ -z "$(plan_active)" ]]; then
    if ! plan_sprint_appears_closed; then
      echo "WARN: <!-- ACTIVE --> 未设置且无 ACTIVE 表行"
      issues=$((issues + 1))
    fi
  fi
  if [[ -z "$(plan_sprint)" ]]; then
    echo "WARN: <!-- SPRINT --> 未设置"
    issues=$((issues + 1))
  fi
  if [[ "$(plan_sprint_status_norm)" == "active" ]] && plan_sprint_goal_ritual_only; then
    echo "WARN: Sprint Goal 似仪式/出口动作（非能力交付）"
    echo "      Goal: $(plan_sprint_goal_text)"
    issues=$((issues + 1))
  fi
  if plan_planning; then
    echo "INFO: PLANNING=true — 仅 sprint-plan"
  elif [[ -z "$(plan_plan_approved)" ]]; then
    echo "FAIL: <!-- PLAN_APPROVED --> 未设置（run 硬闸门）"
    fails=$((fails + 1))
  fi
  if ! grep -qE '^\*\*(执行顺序|Order)\*\*' "$PLAN" 2>/dev/null; then
    echo "WARN: 缺 **执行顺序** 行（NEXT 回退靠表序）"
    issues=$((issues + 1))
  fi
  # A row whose field count differs from the header shifts every positional
  # column ($5 status · $6 acceptance · $7 target). The old check only looked for
  # *missing* columns (`NF < 8`), so one column *extra* — a bare `|` inside a
  # cell, e.g. `docs/en|zh` — passed as healthy while task-verify silently ran
  # the heuristic fallback instead of the acceptance. Hard FAIL: the acceptance
  # cell cannot be trusted once the columns moved.
  local shape_issues lineno task_id fields expected_cols
  expected_cols="$(plan_table_columns)"
  shape_issues="$(plan_table_shape_issues)"
  if [[ -n "$shape_issues" ]]; then
    while IFS=: read -r lineno task_id fields; do
      [[ -z "$lineno" ]] && continue
      echo "FAIL: TASK 表第 ${lineno} 行（${task_id}）字段数 ${fields} ≠ 表头 ${expected_cols}"
      echo "      单元格里可能混进了裸 | —— 改用 {en,zh} 这类写法；列错位会让验收格不可信"
      fails=$((fails + 1))
    done <<<"$shape_issues"
  fi
  # SPRINT_STATUS 是机器读的状态位：run-stop 终止守卫拿它和 `closed` 比对，
  # 尾注释文面（`closed（2026-12-17 · …）`）曾让严格匹配静默失配，守卫失效，
  # 会话被 steer 无限带起（62/63 期死循环事故）。运行时解析器如今容忍尾注释
  # （取首词元），但台账文面仍必须是裸枚举——这里 FAIL，让下一次 gate-check
  # 当场抓住，而不是十几个回合之后。收口日期/说明挪独立 CLOSE_NOTE 行。
  local sprint_status_raw
  sprint_status_raw="$(plan_sprint_status)"
  if [[ -n "$sprint_status_raw" ]]; then
    local sprint_status_lc
    sprint_status_lc="$(printf '%s' "$sprint_status_raw" | tr '[:upper:]' '[:lower:]')"
    if [[ "$sprint_status_lc" != "active" && "$sprint_status_lc" != "closed" ]]; then
      echo "FAIL: <!-- SPRINT_STATUS --> 文面不合法: '${sprint_status_raw}'（只允许 active | closed 裸值；日期/说明挪独立 CLOSE_NOTE 行）"
      fails=$((fails + 1))
    fi
  fi
  # Fail-closed on an empty TASK table (absorbed from code-sop-team's exit
  # gate: "解析不到任务直接 FAIL"). A plan whose task rows all vanished must
  # not read as "nothing pending = complete". Closed sprints may legitimately
  # carry an emptied table (history lives in the archive mirror) → WARN.
  local task_rows
  task_rows="$(grep -cE '^\| \*{0,2}[A-Z]+-[0-9]+\*{0,2} \|' "$PLAN" 2>/dev/null || true)"
  task_rows="${task_rows:-0}"
  if [[ "$task_rows" -eq 0 ]]; then
    if plan_sprint_appears_closed; then
      echo "WARN: TASK 表无数据行（sprint 已闭合 —— 历史由归档镜像承载）"
      issues=$((issues + 1))
    else
      echo "FAIL: TASK 表没有任何数据行 —— 解析失败不得当作完成（fail-closed）"
      fails=$((fails + 1))
    fi
  fi
  # Acceptance self-reference scan (sais forkbomb 2026-11-13): any TASK row
  # whose acceptance cell eval's the guard itself is infinite recursion —
  # FAIL at write time, not at verify time.
  local selfref_rows
  selfref_rows="$(awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ && $6 ~ /(dsh-guard|runner)\.sh[[:space:]]+(task-verify|verify)/ {
      gsub(/[ *]/, "", $2); printf "%s ", $2
    }' "$PLAN" 2>/dev/null || true)"
  if [[ -n "${selfref_rows// /}" ]]; then
    echo "FAIL: 验收列自引用 guard（行：${selfref_rows}）—— 无限 fork 递归（forkbomb 事故 2026-11-13）"
    echo "      验收列写任务自身的断言链；guard 自引用（task-verify/verify）一律禁止"
    fails=$((fails + 1))
  fi
  # Acceptance mixed-write lint (DLTM TASK-1005/1006, twice in one repo): a
  # command with a natural-language tail falls through to the heuristic
  # fallback and drags in close-out-scope debt. Pure descriptive acceptance is
  # the legitimate manual path and stays untouched. CJK = 3-byte UTF-8 lead
  # bytes, matched under LC_ALL=C so it is locale-independent.
  local mixed_rows
  mixed_rows="$(LC_ALL=C awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ && $6 ~ /`/ && $6 ~ /[\344-\351][\200-\277][\200-\277]/ {
      gsub(/[ *]/, "", $2); printf "%s ", $2
    }' "$PLAN" 2>/dev/null || true)"
  if [[ -n "${mixed_rows// /}" ]]; then
    echo "WARN: 验收列命令混写自然语言（行：${mixed_rows}）—— 收敛为单一可执行链；纯描述性验收（手动路径）不受此限"
    issues=$((issues + 1))
  fi
  # (T3) Exit-code integrity (DOC-953 / TASK-942 / TASK-1003, 6+ independent
  # hits): `|| true` swallows the acceptance's own exit code (124 → 0); more
  # than one backtick pair eval's into command substitution; a trailing
  # `| tail|head|grep` can no longer mask the code (pipefail), still worth
  # naming — long commands should land on disk first, then tail.
  local bt_bad_lines or_true_lines tail_pipe_lines
  bt_bad_lines="$(awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ {
      n = gsub(/`/, "`", $6)
      if (n != 0 && n != 2) { gsub(/[ *]/, "", $2); print $2 }
    }' "$PLAN" 2>/dev/null || true)"
  # [|] matches a literal pipe; an optional backslash before it tolerates the
  # markdown-escaped form (\|\| true) that survives inside a table cell — the
  # unescaped form breaks the row instead, which the shape check already FAILs.
  or_true_lines="$(awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ && $6 ~ /\\?[|]\\?[|][[:space:]]*true/ {
      gsub(/[ *]/, "", $2); print $2
    }' "$PLAN" 2>/dev/null || true)"
  tail_pipe_lines="$(awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ && $6 ~ /\\?[|][[:space:]]*(tail|head|grep)([[:space:]]|$)/ {
      gsub(/[ *]/, "", $2); print $2
    }' "$PLAN" 2>/dev/null || true)"
  if [[ -n "${bt_bad_lines// /}" ]]; then
    echo "FAIL: 验收列反引号代码段不是一对（行：${bt_bad_lines}）—— 多对会 eval 成命令替换、奇数对是残句；多步用单对内 && 串联"
    fails=$((fails + 1))
  fi
  if [[ -n "${or_true_lines// /}" ]]; then
    echo "FAIL: 验收列含 || true 兜底（行：${or_true_lines}）—— 兜底会吞验收命令自身的退出码（124 被吞成 0）；兜底只能兜检查项，不能兜命令缺失"
    fails=$((fails + 1))
  fi
  if [[ -n "${tail_pipe_lines// /}" ]]; then
    echo "WARN: 验收列尾接 | tail|head|grep（行：${tail_pipe_lines}）—— pipefail 已启用不再吞码，但长命令建议 > log 2>&1 落盘后再 tail"
    issues=$((issues + 1))
  fi
  # (T4) Path/cd semantics (DLTM: 5 independent hits, 3 same-shape drifts):
  # pre-check path-like tokens in acceptance cells — relative to an existing
  # top-level dir, so prose slashes stay out and "files to be created" only
  # WARN (legitimate at plan time). Multiple cd's get named: eval runs them
  # sequentially and the second relative cd is a guaranteed failure.
  local acc_texts missing_paths tok cd_bad_lines
  acc_texts="$(awk -F'|' '$2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ { gsub(/`/, "", $6); print $6 }' "$PLAN" 2>/dev/null || true)"
  missing_paths=""
  set -f
  for tok in $acc_texts; do
    case "$tok" in
      /*|~*|"") continue ;;                       # absolute/home: not checkable portably
    esac
    [[ "$tok" == */* ]] || continue               # path-like only
    printf '%s' "$tok" | grep -q '[*?$(){}<>=:,;]' && continue  # wildcards/options/prose
    tok="${tok%/}"                                # trailing slash: harmless to strip
    [[ -n "$tok" ]] || continue
    local first_seg="${tok%%/*}"
    [[ -d "$ROOT/$first_seg" ]] || continue       # unknown top dir → prose, skip
    [[ -e "$ROOT/$tok" ]] || missing_paths="$missing_paths $tok"
  done
  set +f
  if [[ -n "${missing_paths// /}" ]]; then
    echo "WARN: 验收列路径不存在（首个：${missing_paths# }）—— 若属本任务将创建的文件可忽略，否则验收必红（落笔前先 ls 实证）"
    issues=$((issues + 1))
  fi
  cd_bad_lines="$(awk -F'|' '
    $2 ~ /^[ *]*[A-Z]+-[0-9]+[*]* *$/ {
      n = gsub(/cd[[:space:]]/, "&", $6)
      if (n >= 2) { gsub(/[ *]/, "", $2); print $2 }
    }' "$PLAN" 2>/dev/null || true)"
  if [[ -n "${cd_bad_lines// /}" ]]; then
    echo "WARN: 验收列多处 cd（行：${cd_bad_lines}）—— eval 顺序执行，第二个 cd 的相对路径多半失败；单一入口为佳"
    issues=$((issues + 1))
  fi
  # (T5) Header column-order validation (DLTM SPRINT-57/63: the whole table
  # inherited a 7-column layout and positional parsing shifted globally — the
  # shape check only compares field COUNTS, so a consistently wider table
  # sails through it). The template's column order is the single source of
  # truth; extra columns must be APPENDED after Target.
  local header_row
  header_row="$(grep -m1 -E '^[[:space:]]*\|[[:space:]]*\*{0,2}(ID|编号)\*{0,2}[[:space:]]*\|' "$PLAN" 2>/dev/null || true)"
  if [[ -n "$header_row" ]]; then
    local -a hcells=()
    mapfile -t hcells < <(printf '%s' "$header_row" | awk -F'|' '{ for (i = 1; i <= NF; i++) { gsub(/^[ \t*]+|[ \t*]+$/, "", $i); print $i } }')
    local -a h_expect=("id|编号" "task|任务" "priority|优先级" "status|状态" "acceptance|验收|验收标准|验收命令" "target|落点|落点文件")
    local h_bad="" hi ht
    for hi in 0 1 2 3 4 5; do
      ht="$(printf '%s' "${hcells[$((hi+1))]:-}" | tr '[:upper:]' '[:lower:]')"
      printf '%s\n' "$ht" | grep -qE "^(${h_expect[hi]})$" || h_bad="${h_bad} 第$((hi+2))格='${ht:-空}'(应为 ${h_expect[hi]%%|*} 系)"
    done
    if [[ -n "$h_bad" ]]; then
      echo "FAIL: TASK 表头列序与模板不符：$h_bad"
      echo "      模板列序是单一真源；新列必须追加在 Target 之后，插进前六列会让位序解析整体错位"
      fails=$((fails + 1))
    fi
  fi
  # (T6) Task-retention guard (secondjudge/sais hard rule): the worktree plan
  # vs HEAD must not LOSE open task rows — an agent "trimming" the plan and
  # silently dropping tasks is ledger loss. A row turning ✅ is progress (ok);
  # a row VANISHING is deletion (fail, unless the user confirmed via
  # DSH_GUARD_TASK_DROP=1). The git root anchors on the PLAN's own project
  # (single-anchor rule), not the guard's $ROOT; untracked plans skip.
  if [[ "${DSH_GUARD_TASK_DROP:-}" != "1" ]] && command -v git >/dev/null 2>&1; then
    local plan_root rel_plan head_plan removed id
    plan_root="$(git -C "$(dirname "$PLAN")" rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -n "$plan_root" ]]; then
      rel_plan="${PLAN#$plan_root/}"
      if [[ "$rel_plan" != "$PLAN" ]] && git -C "$plan_root" ls-files --error-unmatch -- "$rel_plan" >/dev/null 2>&1; then
        head_plan="$(git -C "$plan_root" show "HEAD:$rel_plan" 2>/dev/null || true)"
        if [[ -n "$head_plan" ]]; then
          declare -A cur_task_status=() head_open_ids=()
          while read -r id st; do [[ -n "$id" ]] && cur_task_status["$id"]="$st"; done < <(plan_task_id_status <"$PLAN")
          while read -r id st; do
            [[ -n "$id" ]] || continue
            case "$st" in ⬜*|🔧*|⚠*) head_open_ids["$id"]=1 ;; esac
          done < <(printf '%s\n' "$head_plan" | plan_task_id_status)
          removed=""
          for id in "${!head_open_ids[@]}"; do
            [[ -n "${cur_task_status[$id]+set}" ]] || removed="$removed $id"
          done
          if [[ -n "${removed// /}" ]]; then
            echo "FAIL: plan 任务保留守卫——以下未完成任务行从 plan 中消失了：${removed# }"
            echo "      禁止「精简」静默丢任务；完成应转 ✅，废弃须用户确认并设 DSH_GUARD_TASK_DROP=1"
            fails=$((fails + 1))
          fi
        fi
      fi
    fi
  fi
  if plan_sprint_appears_closed; then
    local unchecked pending_tasks
    unchecked="$(plan_done_when_unchecked)"
    if [[ "${unchecked:-0}" -gt 0 ]]; then
      echo "WARN: Sprint 已闭合但 Done when 仍有 ${unchecked} 项未 [x]"
      issues=$((issues + 1))
    fi
    if [[ "$(plan_sprint_status_norm)" != "closed" ]]; then
      echo "WARN: <!-- SPRINT_STATUS --> 未设 closed"
      issues=$((issues + 1))
    fi
    pending_tasks="$(grep -cE '\| ⬜ \|' "$PLAN" 2>/dev/null || true)"
    pending_tasks="${pending_tasks:-0}"
    if [[ "$pending_tasks" -gt 0 ]]; then
      echo "WARN: Sprint 已闭合但 TASK 表仍有 ${pending_tasks} 行 ⬜"
      issues=$((issues + 1))
    fi
  fi
  local vmeta vpath
  vmeta="$(plan_verify)"
  # (T10) The template's `./scripts/verify.sh` placeholder is a landmine for
  # every seeded project (OpenAudio: "There is no scripts/verify.sh in this
  # repo"). The template now carries an explicit `<...>` placeholder and this
  # FAILs it — sprint-plan must fill a real command before handoff.
  if [[ "$vmeta" == "<"*">" ]]; then
    echo "FAIL: <!-- VERIFY --> 还是模板占位（${vmeta}）—— 填入本项目真实验收命令（sprint-plan 阶段；占位是给每个新项目的地雷）"
    fails=$((fails + 1))
  elif [[ "$vmeta" == *"dsh-guard"* && "$vmeta" == *"verify"* ]]; then
    echo "FAIL: <!-- VERIFY --> 不得为 dsh-guard verify（无限递归）；应写 pnpm run verify 或 ./scripts/verify-planrun.sh"
    fails=$((fails + 1))
  elif [[ "$vmeta" != *" "* && "$vmeta" == ./* ]]; then
    vpath="${vmeta#./}"
    if [[ ! -f "$ROOT/$vpath" ]]; then
      echo "WARN: VERIFY 脚本不存在: $vmeta"
      issues=$((issues + 1))
    fi
  fi
  # `plan-check` is the documented handoff gate (run skill, install docs), so a
  # hard FAIL must be non-zero. WARN stays advisory so a healthy-but-untidy plan
  # can still hand off.
  if [[ "$fails" -eq 0 && "$issues" -eq 0 ]]; then
    echo "OK: handoff 就绪"
    return 0
  fi
  echo "CHECK: ${fails} 项阻断 · ${issues} 项待补齐"
  [[ "$fails" -eq 0 ]]
}

run_fallback_verify() {
  local script="${FALLBACK_VERIFY#./}"
  if [[ -f "$ROOT/$script" ]]; then
    echo "==> heuristics fallback: $FALLBACK_VERIFY"
    cd "$ROOT"
    run_with_timeout "\"$BASH_BIN\" \"$script\""
    return $?
  fi
  local verify_cmd
  verify_cmd="$(plan_verify)"
  if [[ -n "$verify_cmd" && "$verify_cmd" != "$FALLBACK_VERIFY" ]]; then
    echo "==> heuristics fallback: $verify_cmd"
    cd "$ROOT"
    run_with_timeout "$verify_cmd"
    return $?
  fi
  # 2 = nothing to run, distinct from 1 = a fallback ran and failed.
  return 2
}

# The template writes acceptance commands wrapped in backticks (`` `pnpm run
# verify` ``), which never matched the raw-command prefix below and silently
# fell through to the heuristic fallback.
strip_backticks() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  if [[ ${#value} -ge 2 && "$value" == '`'*'`' ]]; then
    value="${value#\`}"
    value="${value%\`}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
  fi
  printf '%s' "$value"
}

run_acceptance() {
  local command="$1"
  if [[ "$EXEC_ENABLED" != "true" ]]; then
    echo "SKIP: DSH_GUARD_EXEC=$EXEC_ENABLED — 不执行验收命令: $command"
    return 0
  fi
  echo "==> Running acceptance command: $command"
  cd "$ROOT"
  run_with_timeout "$command"
}

# -- acceptance timeout + process-group kill ---------------------------------
#
# Node wrapper: spawn in a NEW process group (detached) so the timeout can
# SIGKILL the whole tree — acceptance commands fork watchers/subshells that a
# bare kill would orphan. Exit 124 on timeout (GNU timeout's code). The
# wrapper degrades loudly, never silently: no node → system `timeout` (tree
# kill not possible, declared); neither → run unprotected with a WARN.
GUARD_TIMEOUT_JS='
const { spawn } = require("node:child_process")
const secs = Number(process.argv[1])
const cmd = process.argv[2]
// bash + pipefail: keep semantics identical to the eval path (dsh-guard.sh
// runs under `set -euo pipefail`). /bin/sh -c would drop pipefail, and a
// trailing `| tail` in an acceptance cell would then mask its exit code —
// the two timeout paths must not disagree (mixed-mine finding M2).
const bashBin = process.env.GUARD_BASH || "bash"
const child = spawn(bashBin, ["-c", "set -o pipefail; eval \"$1\"", "_", cmd], {
  detached: true,
  stdio: "inherit",
})
let killed = false
const timer = setTimeout(() => {
  killed = true
  try { process.kill(-child.pid, "SIGKILL") } catch {}
}, secs * 1000)
child.on("error", () => { clearTimeout(timer); process.exit(127) })
child.on("exit", () => { clearTimeout(timer); process.exit(killed ? 124 : (child.exitCode ?? 1)) })
'

guard_timeout_secs() {
  local raw="$VERIFY_TIMEOUT_RAW"
  if [[ -z "$raw" ]]; then
    echo 600
    return 0
  fi
  if ! [[ "$raw" =~ ^[0-9]+$ ]]; then
    echo "WARN: DSH_GUARD_TIMEOUT=${raw} 不是非负整数，使用默认 600s" >&2
    echo 600
    return 0
  fi
  if (( raw > MAX_VERIFY_TIMEOUT )); then
    echo "WARN: DSH_GUARD_TIMEOUT=${raw} 超过上限 ${MAX_VERIFY_TIMEOUT}s，已钳制" >&2
    echo "$MAX_VERIFY_TIMEOUT"
    return 0
  fi
  echo "$raw"
}

run_with_timeout() { # <command text> — DSH_GUARD_TIMEOUT protection; 0 = unlimited
  local cmd="$1" secs rc=0
  secs="$(guard_timeout_secs)"
  if (( secs <= 0 )); then
    # shellcheck disable=SC2086
    eval "$cmd" || rc=$?
    return "$rc"
  fi
  if command -v node >/dev/null 2>&1; then
    GUARD_BASH="$BASH_BIN" node -e "$GUARD_TIMEOUT_JS" "$secs" "$cmd" || rc=$?
    return "$rc"
  fi
  if command -v timeout >/dev/null 2>&1; then
    echo "WARN: 未找到 node — 改用系统 timeout（无法杀进程树，降级已声明）" >&2
    timeout -k 5 "$secs" "$BASH_BIN" -c 'set -o pipefail; eval "$1"' _ "$cmd" || rc=$?
    return "$rc"
  fi
  echo "WARN: 超时保护不可用（node 与 timeout 均缺失）—— 验收不带超时运行，降级已声明" >&2
  # shellcheck disable=SC2086
  eval "$cmd" || rc=$?
  return "$rc"
}

# -- task-verify mutex lock (absorbed from code-sop-team's sop_gate) ---------

task_lock_dir() {
  printf '%s' "$(dirname "$PLAN")/.task-verify.lock"
}

task_lock_stale_secs() {
  local t=$(( $(guard_timeout_secs) * 2 + 120 ))
  (( t < LOCK_STALE_FLOOR )) && t=$LOCK_STALE_FLOOR
  echo "$t"
}

clear_stale_task_lock() {
  local lock="$1" owner ts now
  owner="$lock/owner.json"
  # A lock without owner.json is a half-created dir (microsecond window) or
  # hand-placed: never steal it — fail closed and tell the human.
  [[ -f "$owner" ]] || return 0
  ts="$(sed -nE 's/.*"ts":([0-9]+).*/\1/p' "$owner" | head -1)"
  now="$(date +%s)"
  if [[ -n "$ts" ]] && (( now - ts > $(task_lock_stale_secs) )); then
    echo "WARN: 清理过期 task-verify 锁（持有 > $(task_lock_stale_secs)s，判为进程崩溃残留）" >&2
    rm -rf "$lock"
  fi
}

acquire_task_lock() {
  local lock attempts=0
  lock="$(task_lock_dir)"
  # NOTE: the acquisition attempt must NOT sit in the loop condition — once
  # we hold the lock, `while ! mkdir` would re-run mkdir, fail on our own
  # lock, and keep spinning (smoke-tested 2026-12-17). Try inside the body.
  while :; do
    if mkdir "$lock" 2>/dev/null || { clear_stale_task_lock "$lock"; mkdir "$lock" 2>/dev/null; }; then
      printf '{"pid":%s,"ts":%s}\n' "$$" "$(date +%s)" >"$lock/owner.json"
      return 0
    fi
    if (( attempts >= LOCK_DEFAULT_WAIT )); then
      echo "FAIL: task-verify 锁被另一进程持有（${lock}）—— 验收并发，请稍后重试" >&2
      echo "      （锁超过 $(task_lock_stale_secs)s 未见更新会自动清理；也可手工删除后重试）" >&2
      return 1
    fi
    sleep 1
    attempts=$((attempts + 1))
  done
}

release_task_lock() {
  local lock
  lock="$(task_lock_dir)"
  rm -f "$lock/owner.json" 2>/dev/null || true
  rmdir "$lock" 2>/dev/null || true
  return 0
}

# Retro gate: acceptance green on a TASK-* is not the end of the task — the
# four-bullet retro (问题/绕路/解法/约束) must exist, and the gate records it
# into the lessons ledger so the next task sees its own project's history.
# SPIKE/DOC/REV are exempt (same intent as SC_SKIP_PREFIXES); a dry run under
# DSH_GUARD_EXEC=false has no side effects; a failing ledger write warns but
# never blocks a passing acceptance.
retro_gate() {
  local id="$1"
  if [[ "$RETRO_GATE_ENABLED" != "true" || "$EXEC_ENABLED" != "true" ]]; then
    return 0
  fi
  case "$id" in
    SPIKE-*|DOC-*|REV-*) return 0 ;;
  esac
  local growth_dir project_root retro missing label module sprint
  growth_dir="$(dirname "$PLAN")"
  project_root="$(dirname "$growth_dir")"
  retro="$growth_dir/learn/retros/$id.md"
  if [[ ! -f "$retro" ]]; then
    echo "FAIL: 缺复盘: $retro"
    echo "      FIX: 写复盘四件套（问题/绕路/解法/约束）后重跑 task-verify"
    return 1
  fi
  missing=""
  for label in 问题 绕路 解法 约束; do
    if ! grep -qE "^[-*][[:space:]]*\*\*$label\*\*[[:space:]]*[:：]" "$retro"; then
      missing="$missing $label"
    fi
  done
  if [[ -n "$missing" ]]; then
    echo "FAIL: 复盘四件套不全:$missing"
    echo "      FIX: 补齐 $retro 后重跑 task-verify"
    return 1
  fi
  module="$ROOT/scripts/planrun-lessons.mjs"
  sprint="$(plan_sprint)"
  if [[ -f "$module" ]] && command -v node >/dev/null 2>&1; then
    # (T7 · vlinker incident) Flat retros/<id>.md + cross-sprint id reuse =
    # collision: the OLD retro passes as this sprint's while the ledger
    # idempotently skips the record. Ledger holds only an other-sprint entry
    # for this id → FAIL and force the file's provenance to be confirmed
    # (archive the old file, or DSH_GUARD_RETRO_CONFIRM=1 to own it).
    local ledger_state
    ledger_state="$(node -e '
      const fs = require("fs")
      const [file, id, sprint] = process.argv.slice(1)
      try {
        let other = ""
        for (const line of fs.readFileSync(file, "utf8").split("\n")) {
          const t = line.trim()
          if (!t) continue
          try {
            const e = JSON.parse(t)
            if (e.id !== id) continue
            if (e.sprint === sprint) { console.log("cur"); process.exit(0) }
            if (e.sprint && !other) other = e.sprint
          } catch { /* bad line */ }
        }
        if (other) console.log("other:" + other)
      } catch { /* no ledger yet */ }
    ' "$growth_dir/learn/lessons.jsonl" "$id" "$sprint" 2>/dev/null || true)"
    if [[ "$ledger_state" == other:* && "${DSH_GUARD_RETRO_CONFIRM:-}" != "1" ]]; then
      echo "FAIL: 复盘可能是旧 sprint 的：$retro"
      echo "      账本只有 ${ledger_state#other:} 的条目，当前 plan 是 $sprint——任务编号跨 sprint 复用会撞车（vlinker 曾丢复盘原件）"
      echo "      FIX: 确认文件归属——旧档先挪走（retros/archive-pre-${ledger_state#other:}/），再写本 sprint 复盘；"
      echo "           确认此文件属于当前 sprint 则 DSH_GUARD_RETRO_CONFIRM=1 重跑"
      return 1
    fi
    if node "$module" add "$project_root" --id "$id" --sprint "$sprint" \
        --target "$(strip_backticks "$(plan_task_landing "$id")")" --retro "$retro" 2>&1; then
      echo "OK: 复盘齐全 · 已落账"
    else
      echo "WARN: 复盘齐全但落账失败（不影响验收通过）"
    fi
  else
    echo "OK: 复盘齐全（planrun-lessons.mjs / node 缺失，跳过落账）"
  fi
  return 0
}

# (T8 · DLTM seventh-batch TASK-006) verify 窗口冻结：验收运行期间工作区被改
# → 本轮结果作废。实证：task-verify 重跑的是全新 pytest 进程，collection 阶段
# 扫全树——验收跑到一半预写进树的新测试文件会被收进来，整轮红，烧了 12 分钟。
# 互斥锁只防「并发 task-verify」，防不住「验收窗口里的手」。非 git 项目检测
# 不了 → 静默跳过（与印记同款降级）；DSH_GUARD_DRIFT_CHECK=false 可关（验收
# 命令本身会改 tracked 产物且非确定性时）。
acceptance_drift_guard() { # <before_hash> <git_root>
  local before="$1" root="$2" after
  [[ -n "$before" ]] || return 0
  [[ "${DSH_GUARD_DRIFT_CHECK:-true}" == "true" ]] || return 0
  after="$(verify_stamp_hash "$root" 2>/dev/null || true)"
  if [[ "$after" != "$before" ]]; then
    echo "FAIL: 工作区在验收期间移动了——本轮结果作废，请重跑" >&2
    echo "      （verify 窗口冻结纪律：验收期间别写新文件；下一任务的预写放树外。确属验收命令改动产物：DSH_GUARD_DRIFT_CHECK=false）" >&2
    return 1
  fi
  return 0
}

task_verify() {
  local id="${1:-$(plan_active)}"
  local acc loc acc_cmd rc
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    echo "FAIL: plan 不存在" >&2
    return 1
  fi
  if [[ -z "$id" || "$id" == "(none)" ]]; then
    echo "FAIL: 无 ACTIVE 任务 ID" >&2
    return 1
  fi
  echo "=== dsh-guard task-verify: ${id} ==="
  echo "plan: $PLAN"
  # Declare the protection state up front (absorbed from code-sop-team's
  # preflight discipline: a degraded gate must say so, and never claim a
  # closed loop it does not have).
  local t_secs
  t_secs="$(guard_timeout_secs)"
  echo "保护: exec=${EXEC_ENABLED} revert=${REVERT_CHECK_ENABLED:-off} heuristics=${HEURISTICS_ENABLED} timeout=$( [[ "$t_secs" -eq 0 ]] && echo 不限 || echo "${t_secs}s" )"
  # Mutex: revert_check's stash dance must never run concurrently with itself.
  acquire_task_lock || return 1
  trap 'release_task_lock' RETURN
  # A missing row used to abort the whole guard with exit 1 and zero output,
  # because the lookup pipeline ran under `set -euo pipefail`.
  if ! plan_task_has_row "$id"; then
    echo "FAIL: plan 里没有 ${id} 这一行（检查 <!-- ACTIVE --> / NEXT 是否与表格一致）" >&2
    return 1
  fi
  # Fail closed on a shifted row. Reading $6 positionally would hand back the
  # status cell as the acceptance, fail the executable-command test, and drop
  # through to the heuristic fallback — reporting "verified" for an acceptance
  # that never ran (exactly what a bare `|` inside a cell did in SPRINT-01).
  local shape_issue
  shape_issue="$(plan_table_shape_issues | awk -F: -v id="$id" '$2 == id { print; exit }')"
  if [[ -n "$shape_issue" ]]; then
    echo "FAIL: ${id} 所在行字段数与表头不符（${shape_issue}）—— TASK 表列已错位，验收格不可信" >&2
    echo "      单元格里可能混进了裸 |（改用 {en,zh} 这类写法）；修好再跑 —— 不回退到启发式验证" >&2
    return 1
  fi
  acc="$(plan_task_acceptance "$id")"
  loc="$(plan_task_landing "$id")"
  echo "验收: ${acc}"
  echo "落点: ${loc}"

  acc_cmd="$(strip_backticks "$acc")"
  # Acceptance self-reference guard (sais 2026-11-13 forkbomb: an acceptance
  # cell eval'ing the runner's own task-verify spawned 5511+ processes in 24
  # minutes). The guard must never be its own acceptance — fail before eval.
  if [[ "$acc_cmd" =~ (dsh-guard|runner)\.sh[[:space:]]+(task-verify|verify) ]]; then
    echo "FAIL: 验收列自引用 guard（${acc_cmd}）—— 无限 fork 递归（forkbomb 事故）" >&2
    echo "      验收列写任务自身的断言链；guard 自引用（task-verify/verify）一律禁止" >&2
    return 1
  fi
  # Whitelist (T1 · DLTM sprint10 recon): `node `/`vitest `/`test `/`sh `/`uv run`
  # were missing — a `node --test …` acceptance silently fell through to the
  # broad VERIFY fallback and stamped green without the task's own acceptance
  # ever running (planrun's own tests are `node --test`!).
  if [[ "$acc_cmd" =~ ^(\./|cd |npm |pnpm |npx |pytest |grep |cargo |go test|make |bash |node |vitest |test |sh |uv run ) ]]; then
    # `|| rc=$?` captures the acceptance rc without tripping `set -e` (a bare
    # failing statement would abort the whole script, and `if ! cmd; return $?`
    # would hand back the *inverted* 0). Non-zero acceptance stops before the
    # retro gate — no retro is recorded for a task that failed.
    local drift_root="" drift_before=""
    drift_root="$(verify_stamp_git_root 2>/dev/null || true)"
    if [[ -n "$drift_root" && "${DSH_GUARD_DRIFT_CHECK:-true}" == "true" ]]; then
      drift_before="$(verify_stamp_hash "$drift_root" 2>/dev/null || true)"
    fi
    rc=0
    run_acceptance "$acc_cmd" || rc=$?
    if [[ "$rc" -eq 124 ]]; then
      echo "FAIL: 验收命令超过 $(guard_timeout_secs)s 未退出 — 判定失败（疑似 watch/交互/死循环）" >&2
      echo "      确需更长时限: 设 DSH_GUARD_TIMEOUT=<秒>（0=不限，上限 ${MAX_VERIFY_TIMEOUT}）" >&2
      return 1
    fi
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    acceptance_drift_guard "$drift_before" "$drift_root" || return 1
    rc=0
    revert_check "$id" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    rc=0
    retro_gate "$id" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    # Green acceptance over a real working tree: stamp it so the turn-end
    # guard can let the turn close. A failing run above never reaches here.
    write_verify_stamp "$id"
    return 0
  fi

  # (T1) Reaching the heuristic section means the acceptance cell matched no
  # executable prefix — the fallback runs the BROAD project verify while the
  # task's own acceptance never ran. Declare it; never let it be silent
  # (DLTM: "acceptance never ran read as passed" is exactly this path).
  if [[ -n "$acc_cmd" ]]; then
    echo "WARN: 验收列不在可执行白名单——启发式回退 = 全仓 verify，任务自身验收未执行（白名单: ./ cd npm pnpm npx pytest grep cargo 'go test' make bash node vitest test sh 'uv run'；描述性验收请显式标注，命令请补白名单）"
  fi
  if [[ "$HEURISTICS_ENABLED" != "true" ]]; then
    echo "SKIP: heuristics disabled — run acceptance command in plan or verify manually"
    return 0
  fi

  # A failing fallback verify used to be swallowed and reported as SKIP/exit 0,
  # which turned "verify never ran" into "verify passed".
  if run_fallback_verify; then
    rc=0
    revert_check "$id" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    rc=0
    retro_gate "$id" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    # The fallback verify IS the project's verify: a green run stamps the tree.
    write_verify_stamp "$id"
    return 0
  else
    rc=$?
  fi
  if [[ "$rc" -eq 124 ]]; then
    echo "FAIL: 回退校验超过 $(guard_timeout_secs)s 未退出 — 判定失败（疑似 watch/交互/死循环）" >&2
    echo "      确需更长时限: 设 DSH_GUARD_TIMEOUT=<秒>（0=不限，上限 ${MAX_VERIFY_TIMEOUT}）" >&2
    return 1
  fi
  if [[ "$rc" -eq 2 ]]; then
    echo "SKIP: 验收列为描述性文字，且没有可跑的回退脚本；请 Agent 按列手动执行"
    echo "TIP: plan 验收列优先写 pnpm run verify / bash scripts/... 等可执行命令"
    return 0
  fi
  echo "FAIL: 回退校验失败（exit ${rc}）—— 验收未通过" >&2
  return "$rc"
}

# Revert-must-go-red: a green acceptance is only as good as the tests behind
# it. Stash the working-tree changes, re-run VERIFY, and the result MUST be
# red — if it stays green, nothing in the suite depends on this change (fake
# green). Safety invariants: the stash is always popped (even on a failing
# verify, because the re-run sits in a subshell so `set -e` cannot abort the
# guard mid-stash); a failed pop is a loud FAIL telling the user to recover
# manually; a missing git repo or a clean tree degrades to SKIP/WARN.
revert_check() {
  local id="$1"
  if [[ "$REVERT_CHECK_ENABLED" != "true" ]]; then
    return 0
  fi
  if ! git -C "$REVERT_GIT_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    echo "WARN: 非 git 仓库（$REVERT_GIT_ROOT）—— 跳过 revert 检查"
    return 0
  fi
  if [[ -z "$(git -C "$REVERT_GIT_ROOT" status --porcelain)" ]]; then
    echo "SKIP: 无未提交改动 —— 没有可回退的验收对象"
    return 0
  fi
  local verify_cmd rc
  verify_cmd="$(plan_verify)"
  if ! git -C "$REVERT_GIT_ROOT" stash push --include-untracked -m "dsh-guard revert-check ${id}" >/dev/null 2>&1; then
    echo "WARN: git stash 失败 —— 跳过 revert 检查（工作区保持原样）"
    return 0
  fi
  # Subshell: a failing verify must not trip `set -e` and strand the stash.
  # Timeout-protected: 124 (hung) must never read as "went red".
  if (cd "$ROOT" && run_with_timeout "$verify_cmd") >/dev/null 2>&1; then
    rc=0
  else
    rc=$?
  fi
  if ! git -C "$REVERT_GIT_ROOT" stash pop >/dev/null 2>&1; then
    echo "FAIL: stash pop 失败 —— 改动可能留在 stash 里（git stash list 查看，手工恢复）"
    return 1
  fi
  if [[ "$rc" -eq 124 ]]; then
    echo "FAIL: revert 重跑 VERIFY 超过 $(guard_timeout_secs)s 未退出 — 判定失败（疑似 watch/交互/死循环）"
    return 1
  fi
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL: 回退改动后验证仍绿（revert-must-go-red）—— 测试没有保护这个改动"
    echo "      FIX: 让测试依赖新行为（先红后绿）；或确认该验收不靠测试兜底"
    return 1
  fi
  echo "OK: revert 检查通过（改动被 stash 后验证转红 —— 测试确实保护了这个改动）"
  return 0
}

# Verify stamp — the durable half of the turn-end guard. A passing verify
# stamps the exact working-tree state it saw; @planrun/workflow's
# agent/turn-stopping guard recomputes the same fingerprint and holds the turn
# (steer 打回) when the tree has moved on without a successful verify in
# between. The fingerprint recipe MUST stay byte-identical to
# workingTreeFingerprint() in packages/workflow/src/turn-guard.ts:
#   sha256( HEAD sha
#          + git status --porcelain=v1 (-c core.quotePath=false)
#          + git diff HEAD --binary
#          + git hash-object of every untracked, non-ignored file )
# The git root is the PLAN's own project (or DSH_GUARD_STAMP_ROOT when set) —
# never the planrun install dir: a plan whose project is not a git repo gets
# no stamp at all (the workflow guard exempts non-git projects), so there is
# nothing to record and no tree to impersonate.
verify_stamp_git_root() {
  local candidate toplevel
  if [[ -n "$STAMP_GIT_ROOT" ]]; then
    git -C "$STAMP_GIT_ROOT" rev-parse --show-toplevel 2>/dev/null || return 1
    return 0
  fi
  if [[ -n "$PLAN" && -f "$PLAN" ]]; then
    candidate="$(dirname "$(dirname "$PLAN")")"
    if toplevel="$(git -C "$candidate" rev-parse --show-toplevel 2>/dev/null)"; then
      printf '%s\n' "$toplevel"
      return 0
    fi
  fi
  return 1
}

verify_stamp_hash() {
  local git_root="${1:-}"
  if [[ -z "$git_root" ]]; then
    return 1
  fi
  {
    git -C "$git_root" rev-parse HEAD 2>/dev/null || echo "(no HEAD)"
    git -C "$git_root" -c core.quotePath=false status --porcelain=v1
    git -C "$git_root" diff HEAD --binary 2>/dev/null || true
    git -C "$git_root" ls-files --others --exclude-standard -z 2>/dev/null | while IFS= read -r -d '' f; do
      git -C "$git_root" hash-object "$f"
    done
  } | "$SHA256_BIN" | awk '{print $1}'
}

write_verify_stamp() {
  local id="${1:-manual}"
  local growth_dir git_root hash head tmp
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    echo "WARN: 无 plan —— 跳过 verify 印记"
    return 0
  fi
  growth_dir="$(dirname "$PLAN")"
  if ! git_root="$(verify_stamp_git_root)"; then
    echo "WARN: 非 git 仓库（plan 所在项目无 git 根）—— 跳过 verify 印记"
    return 0
  fi
  if ! hash="$(verify_stamp_hash "$git_root")"; then
    echo "WARN: 无法计算工作区指纹 —— 跳过 verify 印记"
    return 0
  fi
  head="$(git -C "$git_root" rev-parse HEAD 2>/dev/null || echo unknown)"
  tmp="$growth_dir/.verify-stamp.tmp.$$"
  # `root` records the git root the fingerprint was computed against. The TS
  # turn guard reads it to detect cross-worktree stamps (DLTM
  # TASK-1004-guard-mismatch): a stamp from one tree must never nag about
  # another tree's files. Legacy stamps without root stay tolerated.
  printf '{"head":"%s","hash":"%s","at":"%s","task":"%s","root":"%s"}\n' \
    "$head" "$hash" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$id" "$git_root" >"$tmp" \
    && mv "$tmp" "$growth_dir/.verify-stamp"
  echo "OK: verify 印记已写入（${growth_dir##*/}/.verify-stamp · ${id}）"
}

# Auto-inject lessons right after next-task answers: the dispatch moment is
# where a project's own history is most useful. Enabled only when the ledger
# exists (a fresh project's output stays byte-identical — that is what keeps
# the shell/TS parity fixture green); missing node or module degrades silently.
next_lessons_inject() {
  local id="$1"
  local growth_dir project_root module target text
  [[ -n "$id" && "$id" != "(none)" ]] || return 0
  growth_dir="$(dirname "$PLAN")"
  [[ -f "$growth_dir/learn/lessons.jsonl" ]] || return 0
  module="$ROOT/scripts/planrun-lessons.mjs"
  [[ -f "$module" ]] || return 0
  command -v node >/dev/null 2>&1 || return 0
  project_root="$(dirname "$growth_dir")"
  target="$(strip_backticks "$(plan_task_landing "$id")")"
  text="$(plan_task_row_field "$id" 3)"
  node "$module" inject "$project_root" --limit 6 --max-chars 2200 \
    --target "$target" --text "$text" 2>/dev/null || return 0
}

print_status() {
  echo "=== dsh-guard status ==="
  echo "plan: ${PLAN:-（未找到）}"
  if [[ -z "$PLAN" || ! -f "$PLAN" ]]; then
    return 1
  fi
  echo "PLANNING:   $(plan_meta PLANNING || echo false)"
  echo "SPRINT:     $(plan_sprint || echo '(none)')"
  echo "APPROVED:   $(plan_plan_approved || echo '(none)')"
  echo "AUTONOMOUS: $(plan_meta AUTONOMOUS || echo false)"
  echo "ACTIVE:     $(plan_active || echo '(none)')"
  local active
  active="$(plan_active)"
  if [[ -n "$active" && "$active" != "(none)" ]]; then
    echo "STATUS:     $(plan_task_status "$active")"
    echo "ACCEPTANCE: $(plan_task_acceptance "$active")"
    echo "NEXT_TASK:  $(plan_next_task)"
  fi
  echo "VERIFY:     $(plan_verify)"
  echo "PENDING:    $(plan_pending_count) tasks"
  local gate
  gate="$(plan_gate_ok || true)"
  echo "GATE:       ${gate}"
}

run_verify() {
  local verify_cmd
  verify_cmd="$(plan_verify)"
  if [[ "$verify_cmd" == *"dsh-guard"* && "$verify_cmd" == *"verify"* ]]; then
    verify_cmd="$FALLBACK_VERIFY"
  fi
  if [[ "$EXEC_ENABLED" != "true" ]]; then
    echo "SKIP: DSH_GUARD_EXEC=$EXEC_ENABLED — 不执行 VERIFY: $verify_cmd"
    return 0
  fi
  echo "==> Full VERIFY: $verify_cmd"
  cd "$ROOT"
  local rc=0
  # `|| rc=$?` keeps a failing verify from aborting the script under `set -e`
  # before the stamp logic can run; the rc still propagates out of the command.
  run_with_timeout "$verify_cmd" || rc=$?
  if [[ "$rc" -eq 124 ]]; then
    echo "FAIL: VERIFY 超过 $(guard_timeout_secs)s 未退出 — 判定失败（疑似 watch/交互/死循环）" >&2
    echo "      确需更长时限: 设 DSH_GUARD_TIMEOUT=<秒>（0=不限，上限 ${MAX_VERIFY_TIMEOUT}）" >&2
    return 1
  fi
  if [[ "$rc" -eq 0 ]]; then
    # The model may run the plan's VERIFY directly (not via task-verify):
    # a green full verify is exactly what the stamp should record. But only
    # when the verify ran on the project's own tree — in profile installs
    # $ROOT is the planrun install dir, and stamping the project from there
    # would claim a verify that never touched the project.
    local verify_root project_root
    verify_root="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null || echo none)"
    project_root="$(verify_stamp_git_root 2>/dev/null || echo none)"
    if [[ "$verify_root" != "none" && "$verify_root" == "$project_root" ]]; then
      write_verify_stamp "verify"
    fi
  fi
  return "$rc"
}

guard_doctor() {
  # `doctor` lives in Node, not bash: it hashes files, parses JSON and scans
  # node_modules — all portable there, all painful in POSIX shell.
  local module="$ROOT/scripts/planrun-doctor.mjs"
  if [[ ! -f "$module" ]]; then
    echo "FAIL: 缺少 $module —— 重跑 install-planrun.sh --here 补齐 planrun-doctor.mjs / planrun-manifest.mjs" >&2
    return 1
  fi
  if ! command -v node >/dev/null 2>&1; then
    echo "FAIL: doctor 需要 node" >&2
    return 2
  fi
  # --project first so an explicit user flag (parsed later) still wins.
  node "$module" --project "$ROOT" "$@"
}

case "$cmd" in
  status)
    print_status
    ;;
  verify)
    run_verify
    ;;
  task-verify)
    task_verify "${2:-}"
    ;;
  verify-stamp)
    require_plan || exit 1
    write_verify_stamp "${2:-manual}"
    # (T9 · vlinker) The manual escape hatch bypasses retro_gate — the
    # learning loop (ledger → next-task injection) breaks silently. Declare
    # it; the proper path is task-verify.
    if [[ "$RETRO_GATE_ENABLED" == "true" && "$EXEC_ENABLED" == "true" && "${2:-manual}" != "manual" ]]; then
      case "${2:-manual}" in
        SPIKE-*|DOC-*|REV-*) ;;
        *)
          vs_retro="$(dirname "$PLAN")/learn/retros/${2:-manual}.md"
          if [[ ! -f "$vs_retro" ]]; then
            echo "WARN: 手工盖印绕过了复盘门——${2:-manual} 无复盘，学习环断裂（lessons 未落账，next-task 注入将缺失这条教训；正规路径是 task-verify）"
          fi
          ;;
      esac
    fi
    ;;
  fingerprint)
    require_plan || exit 1
    fp_root="$(verify_stamp_git_root)" || {
      echo "FAIL: 非 git 仓库（plan 所在项目无 git 根）—— 无法计算工作区指纹" >&2
      exit 1
    }
    verify_stamp_hash "$fp_root"
    ;;
  gate-check)
    gate_check
    ;;
  next-task)
    require_plan || exit 1
    next_id="$(plan_next_task)"
    printf '%s\n' "$next_id"
    next_lessons_inject "$next_id"
    ;;
  active)
    require_plan || exit 1
    plan_active
    ;;
  pending)
    require_plan || exit 1
    plan_pending_count
    ;;
  doctor)
    shift
    guard_doctor "$@"
    ;;
  plan-check)
    plan_check
    ;;
  help|-h|--help)
    cat <<EOF
用法: $0 [status|gate-check|task-verify|verify-stamp|fingerprint|verify|plan-check|next-task|doctor|...]

  status        Sprint 状态（默认）
  gate-check    run 硬闸门（PLANNING / PLAN_APPROVED）
  task-verify   任务级验收（优先验收列；可传 TASK_ID；验收绿后写 verify 印记）
  verify-stamp  手写 verify 印记（直接跑过 VERIFY 后 · 或排查回合守卫打回）
  fingerprint   打印当前工作区指纹（与 .verify-stamp 对比 · 排查回合守卫打回）
  verify        全量 VERIFY（打版前 / P0 闭合；绿且在项目树内跑时写 verify 印记）
  plan-check    plan handoff 结构检查
  next-task     按执行顺序解析下一 ⬜ ID（有 lessons ledger 时附 top-6 教训注入）
  doctor        版本漂移体检（guard 脚本 · 模板 schema · 包版本 · 清单 · repo vs profile）
  active        当前 ACTIVE 任务 ID
  pending       待办 ⬜ 数量

Plan 路径（优先级）:
  1. 环境变量 DSH_GROWTH_PLAN
  2. .growing/plan.md（目标项目 · 规范路径）
  3. .dsh/growth/plan.md（旧路径 · 只读回退）

环境变量:
  DSH_GROWTH_PLAN          显式 plan 路径
  DSH_GUARD_HEURISTICS     true（默认）| false
  DSH_GUARD_FALLBACK_VERIFY  描述性验收回退脚本（默认 ./scripts/verify-planrun.sh）
  DSH_GUARD_EXEC           true（默认）| false；false 时只打印验收/VERIFY 命令而不执行
  DSH_GUARD_RETRO_GATE     true（默认）| false；true 时 TASK-* 验收绿后须有复盘四件套（自动落账 ledger），SPIKE/DOC/REV 豁免
  DSH_GUARD_REVERT_CHECK   关（默认）| 1/true；验收绿后 stash 未提交改动重跑 VERIFY，必须转红，仍绿 → FAIL（测试不保护改动 · 防假绿）
  DSH_GUARD_REVERT_ROOT    revert 检查用的 git 仓库根（默认 guard 所在仓库；fixture 指向临时仓库）
  DSH_GUARD_STAMP_ROOT     verify 印记用的 git 仓库根（默认 plan 所在项目的 git 根；fixture 指向临时仓库）
  DSH_GUARD_TIMEOUT        验收/VERIFY 超时秒数（默认 600 · 0=不限 · 上限 86400）；超时判失败（疑似 watch/交互/死循环），node 杀进程树，降级显式声明
  DSH_GUARD_LOCK_WAIT      task-verify 互斥锁等待秒数（默认 5）；锁被占用 fail-closed，过期锁自动清理
EOF
    ;;
  *)
    echo "Unknown command: $cmd" >&2
    exit 1
    ;;
esac
