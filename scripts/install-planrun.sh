#!/usr/bin/env bash
# install-planrun.sh — seed .growing/ and print profile instructions
set -euo pipefail

usage() {
  cat <<EOF
用法: $0 [目标项目路径] [选项]

环境变量:
  PLANRUN_HOME    planrun 仓库根（含 templates/growth）

选项:
  --here            安装到当前 Git 项目根
  --copy-plan       复制/覆盖 plan.md 模板（默认仅在不存在时写入）
  --no-guard        不复制 scripts/dsh-guard.sh 到目标项目
  -h, --help        显示帮助

注意: 目标为 planrun 源仓库本身时拒绝 --copy-plan（源仓的 plan 是活动 sprint 计划，
       模板请手动 cp）；不带 --copy-plan 的 seeding 照常放行。
       agent presets 不再复制到 ~/.dsh/.agent-presets（DSH 已不读取该目录）。
      四个 planrun preset 现在由 @planrun/bundle 的 cordis.patch.yml（生成合并的单文件）
      作为 @deepseek-ai/dsh-agent-preset 声明随 bundle 一起安装。

示例:
  export PLANRUN_HOME=/path/to/planrun
  $0 --here --copy-plan
EOF
}

resolve_source_root() {
  local candidate
  for candidate in "${PLANRUN_HOME:-}"; do
    if [[ -n "$candidate" && -d "$candidate/templates/growth" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  if [[ -d "$script_dir/templates/growth" ]]; then
    echo "$script_dir"
    return 0
  fi
  echo "错误: 未找到 templates/growth；设置 PLANRUN_HOME" >&2
  exit 1
}

find_git_root() {
  local dir="$1"
  while [[ "$dir" != "/" ]]; do
    if [[ -d "$dir/.git" ]]; then
      echo "$dir"
      return 0
    fi
    dir="$(dirname "$dir")"
  done
  echo "$1"
}

COPY_PLAN=false
INSTALL_GUARD=true
TARGET=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --here) TARGET="$(pwd)"; shift ;;
    --copy-plan) COPY_PLAN=true; shift ;;
    --no-guard) INSTALL_GUARD=false; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "未知选项: $1" >&2; exit 1 ;;
    *) TARGET="$1"; shift ;;
  esac
done

SOURCE="$(resolve_source_root)"
if [[ -z "$TARGET" ]]; then
  TARGET="$(find_git_root "$(pwd)")"
fi
TARGET="$(find_git_root "$(cd "$TARGET" && pwd)")"

# Fuse (09:25:42 incident): when TARGET resolves to the planrun source repo
# itself (detected by templates/growth/), refuse --copy-plan — the no-arg
# default target falls back to the cwd's git root, so running inside the repo
# would overwrite the active sprint plan with the template. Decided before any
# write; a plain seeding (no --copy-plan) still passes.
if [[ "$COPY_PLAN" == true && -d "$TARGET/templates/growth" ]]; then
  echo "FAIL: $TARGET 是 planrun 源仓库本身（检测到 templates/growth/），拒绝 --copy-plan 覆盖其 .growing/plan.md" >&2
  echo "FIX: 源仓库的 plan 是活动 sprint 计划。要复制模板请手动：cp \"$SOURCE/templates/growth/plan.md\" <目标项目>/.growing/plan.md" >&2
  exit 1
fi

GROWTH="$TARGET/.growing"
if [[ -d "$TARGET/.dsh/growth" && ! -e "$GROWTH" ]]; then
  mv "$TARGET/.dsh/growth" "$GROWTH"
  echo "已迁移 .dsh/growth/ → .growing/"
elif [[ -d "$TARGET/.cursorGrowth" && ! -e "$GROWTH" ]]; then
  mv "$TARGET/.cursorGrowth" "$GROWTH"
  echo "已迁移 .cursorGrowth/ → .growing/"
elif [[ -d "$TARGET/.dsh/growth" && -d "$GROWTH" ]]; then
  echo "WARN: 同时存在 .dsh/growth/ 与 .growing/ — 请手动合并后删除 .dsh/growth/" >&2
fi
mkdir -p "$GROWTH/learn" "$GROWTH/archive"

if [[ ! -f "$GROWTH/plan.md" || "$COPY_PLAN" == true ]]; then
  # The old nesting (`|| COPY_PLAN` outside, `! -f` inside) made the flag a no-op.
  cp "$SOURCE/templates/growth/plan.md" "$GROWTH/plan.md"
  echo "已写入 $GROWTH/plan.md"
fi

if [[ ! -f "$GROWTH/learn/README.md" ]]; then
  cp "$SOURCE/templates/growth/learn/README.md" "$GROWTH/learn/README.md"
fi
if [[ ! -f "$GROWTH/archive/README.md" ]]; then
  cp "$SOURCE/templates/growth/archive/README.md" "$GROWTH/archive/README.md"
fi

SESSION="$GROWTH/session"
mkdir -p "$SESSION"
if [[ ! -f "$SESSION/persona.json" ]]; then
  cp "$SOURCE/templates/growth/session/persona.json" "$SESSION/persona.json"
  echo "已写入 $SESSION/persona.json"
fi
if [[ ! -f "$SESSION/aliases.json" ]]; then
  cp "$SOURCE/templates/growth/session/aliases.json" "$SESSION/aliases.json"
fi

if [[ "$INSTALL_GUARD" == true ]]; then
  TARGET_SCRIPTS="$TARGET/scripts"
  mkdir -p "$TARGET_SCRIPTS"
  for f in dsh-guard.sh plan-parse.sh planrun-manifest.mjs planrun-doctor.mjs planrun-lessons.mjs; do
    src="$SOURCE/templates/growth/scripts/$f"
    dest="$TARGET_SCRIPTS/$f"
    if [[ ! -f "$dest" ]]; then
      cp "$src" "$dest"
      chmod +x "$dest"
      echo "已写入 $dest"
    else
      echo "SKIP: $dest 已存在（未覆盖）"
    fi
  done
  # The launcher makes the merged npm scripts work on Windows too, where a bare
  # `bash` may be missing or resolve to a Store shim that always fails.
  if [[ ! -f "$TARGET_SCRIPTS/run-bash.mjs" ]]; then
    cp "$SOURCE/scripts/run-bash.mjs" "$TARGET_SCRIPTS/run-bash.mjs"
    echo "已写入 $TARGET_SCRIPTS/run-bash.mjs"
  fi
  if command -v node >/dev/null 2>&1; then
    if ! node "$SOURCE/scripts/merge-guard-package-json.mjs" "$TARGET"; then
      echo "WARN: guard scripts 未合并进 package.json（见上方错误）" >&2
    fi
  else
    echo "WARN: 未找到 node，跳过 package.json 合并；可手动添加 node scripts/run-bash.mjs scripts/dsh-guard.sh <cmd>" >&2
  fi
fi

# Record what was installed. Without this the project cannot tell which PlanRun
# version seeded it, so a stale guard script looks exactly like a fresh one.
MANIFEST_MODULE="$SOURCE/scripts/planrun-manifest.mjs"
if [[ -f "$TARGET/scripts/planrun-manifest.mjs" ]]; then
  MANIFEST_MODULE="$TARGET/scripts/planrun-manifest.mjs"
fi
if [[ -f "$MANIFEST_MODULE" ]] && command -v node >/dev/null 2>&1; then
  if ! node "$MANIFEST_MODULE" write "$TARGET" --source "$SOURCE"; then
    echo "WARN: 版本清单写入失败（doctor 将无法证明安装版本）" >&2
  fi
else
  echo "WARN: 未找到 node 或 planrun-manifest.mjs，跳过版本清单（doctor 将无法证明安装版本）" >&2
fi

cat <<EOF

PlanRun 项目模板已安装到: $GROWTH

下一步:
  1. 将 bundle 加入 DSH profile:
     dsh plugin --profile web add @planrun/bundle
     # 开发: "$SOURCE/scripts/pack-local.sh"
     #       dsh plugin --profile web add "file:$SOURCE/dist-local/bundle-planrun"
  2. 启动 dsh web；默认用 standard preset，需要命名委派工具时切到 planrun preset
     （四个 planrun preset 随 bundle 声明，重启 dsh web 即可在选择器看到）
  3. 加载 skill: master · sprint-plan · run · review
  4. 呼叫人格: 「呼叫老周」「切换御姐」→ master §人格·呼叫；默认 dashu
  5. Sprint 闸门（项目 scripts/ 已种子 guard 时）:
     pnpm run gate-check    # PLAN_APPROVED + ACTIVE
     pnpm run plan-check    # handoff 结构
     pnpm run task-verify   # 当前 ACTIVE 验收
     pnpm run next-task     # 下一待办 ID
     pnpm run doctor        # 版本漂移体检（guard 脚本 · 模板 · 包版本 · 清单）

文档: $SOURCE/docs/zh/quickstart.md · $SOURCE/docs/en/workflow-guard.md

EOF
