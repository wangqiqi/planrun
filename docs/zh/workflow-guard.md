# Workflow guard（dsh-guard）

DSH 原生工作流闸门 — POSIX shell + pnpm 脚本，**不依赖** Cordis plugin。

实现：`scripts/dsh-guard.sh` + `scripts/plan-parse.sh`（解析 plan HTML 元数据与 TASK 表）；`doctor` 转发给 Node 模块 `scripts/planrun-doctor.mjs` + `scripts/planrun-manifest.mjs`；复盘账本为 `scripts/planrun-lessons.mjs`；回合收尾守卫在 `@planrun/workflow` 内（指纹与 shell 侧字节级一致）。

## 命令

| 命令 | 作用 |
|------|------|
| `pnpm run gate-check` | **`run` 前硬闸门**（`PLANNING` / `PLAN_APPROVED`） |
| `pnpm run plan-check` | handoff 结构告警（ACTIVE、执行顺序、VERIFY…） |
| `pnpm run task-verify` | 跑当前 ACTIVE 任务验收 |
| `pnpm run next-task` | 按执行顺序取下一待办 TASK id |
| `pnpm run doctor` | 版本漂移体检 —— guard 脚本 · plan 模板 · `@planrun/*` 包版本 vs 版本清单 |
| `pnpm run guard` | 状态摘要 |
| `pnpm run verify` | 全量结构验收（`verify-planrun.sh`） |
| `pnpm run fingerprint` | 打印当前工作区指纹（与 `.verify-stamp` 对比 · 排查回合守卫打回） |
| `pnpm run verify-stamp [id]` | 手写 verify 印记（自己跑过 VERIFY 命令后 · 或排查回合守卫打回） |

```sh
bash scripts/dsh-guard.sh gate-check
bash scripts/dsh-guard.sh task-verify TASK-001
bash scripts/dsh-guard.sh doctor --json

# PATH 上没有 bash？用可移植启动器跑同样的脚本：
node scripts/run-bash.mjs scripts/dsh-guard.sh gate-check
```

## 版本漂移体检（`doctor`）

`install-planrun.sh` 会在 `.growing/.planrun-manifest.json` 落一份清单（PlanRun 版本 · guard sha256 · 模板 schema · 安装时间）。`doctor` 把它读回来，报六项检查：

| 检查 | 何时 FAIL |
|------|-----------|
| `manifest` | 清单缺失、不是合法 JSON、或 schema 与本构建不符 |
| `guard-files` | 受管 `scripts/*` 安装后被改动，或与参考副本不一致 |
| `plan-template` | 清单记录的模板 schema 落后于当前构建、`plan.md` 缺失、或缺核心 HTML meta |
| `packages` | 已装的 `planrun` / `@planrun/*` 版本互相不一致、与项目记录不一致、或落后于参考构建 |
| `leftover` | `.growing/` 旁有统一前的残留（`.dsh/` 空壳 · 遗留的 `.dsh/growth`），或项目还停留在旧目录树 |
| `repo-drift` | 项目根就是 planrun 源仓库（狗食）时，DSH profile 里已装的 planrun 版本与仓库 `package.json` 不一致 —— 落后**或**超前；封掉「profile 跑 1.9.0 而仓库是 1.10.0」这类事故 |

退出码：**0** 无漂移 · **1** 有漂移（每条 FAIL 都给 `FIX:`）· **2** 无法判定（不是 PlanRun 项目）。没有参照物可比的检查一律 `SKIP`，绝不凭空报错 —— 包括 npm 通道尚未发布时。

参考副本解析顺序：`--expect-guard` → `--source` → `PLANRUN_HOME` → 清单里的 `planrunSource` → DSH profile 包。常用开关：`--json`（机器可读）、`--no-profile`（不扫 profile 包）、`--project <dir>`、`--reference-version x.y.z`。

## plan 路径解析

1. `DSH_GROWTH_PLAN` — 显式路径  
2. 从 **当前 cwd** 向上找 `.growing/plan.md`（规范路径）；`.dsh/growth/plan.md` 仅为统一前旧项目的**只读回退**  
3. 回退：PlanRun 本仓根（含 `scripts/` 时）

边界：新安装与**一切写入**只走 `.growing/`。`install-planrun.sh` 下次运行会自动迁移旧树（`.dsh/growth` → `.growing`），`doctor` 的 `leftover` 检查会报告仍需清理的残留。

目标项目：跑 `install-planrun.sh` 复制 guard 到 `scripts/` 并合并 `package.json` scripts。

源仓保险丝：TARGET 就是 planrun 源仓库本身（含 `templates/growth/`）时，`install-planrun.sh` 在**任何写入之前**拒绝 `--copy-plan` —— 把 plan 拷进源仓库会让狗食项目变成「拷贝」，破坏仓内验证。报错附手工 `cp` 替代命令；普通播种（不拷 plan）照常进行。

## HTML 元数据（SSOT）

| 键 | 含义 |
|----|------|
| `PLANNING` | `true` → 禁止 run |
| `PLAN_APPROVED` | 日期字符串 — gate-check 必需 |
| `SPRINT` | Sprint id |
| `SPRINT_STATUS` | `active` \| `closed` |
| `ACTIVE` | 当前 TASK |
| `NEXT` | 建议下一 TASK |
| `LAST_DONE` | 上一完成 TASK |
| `AUTONOMOUS` | `true` → 同会话 Sprint 连跑 |
| `VERIFY` | 全量 verify 命令 |
| `MAX_LOOPS` | 自治循环上限（默认 15） |

**收口文面规矩**（62/63 期死循环事故的教训）：`SPRINT_STATUS` 必须是裸枚举值。收口时写裸 `closed`，收口日期与说明挪独立的 `CLOSE_NOTE` 行——**不要**在同一行带尾注释（如 `closed（2026-12-17 · …）`）。`plan-check` 对非裸文面判 FAIL（写时拦截）；run-stop 解析器对带尾注释的旧台账容忍归一（取首词元），但那是安全网，不是惯例。

模板：[templates/growth/plan.md](../../templates/growth/plan.md)

## TASK 表

列：ID · Task · Priority · Status · Acceptance · Target

- **Status**：`⬜` · `🔧` · `✅`
- **Acceptance**：优先可执行命令；描述性验收 → 启发式回退（`DSH_GUARD_FALLBACK_VERIFY`）
- **一格一条命令**：`task-verify` 去掉反引号后把整格 `eval` 成**一条**命令。写单条命令，或 `bash -c 'a && b'`；写成 `cmd1 + cmd2` 会被当一条跑挂。
- **单元格禁裸竖线**：多一个字段就把位置列全部右移（`$5` 状态 · `$6` 验收 · `$7` 落点）。行字段数与表头不一致时，`plan-check` 硬 FAIL，`task-verify` **拒绝验收该行**而不是回退到启发式验证。`en|zh` 请写成 `{en,zh}`。

## 自迭代：复盘门 + 教训账本

`TASK-*` 验收绿了不等于任务结束：

- **复盘门** — `.growing/learn/retros/<ID>.md` 必须存在且含四条粗体要点 `- **问题**:` `- **绕路**:` `- **解法**:` `- **约束**:`（半角或全角冒号均可）。缺失 → `FAIL: 缺复盘` + `FIX:`，补齐后重跑；齐全 → 自动落账（落账失败只 `WARN`，不影响通过）。`SPIKE-*` / `DOC-*` / `REV-*` 豁免；`DSH_GUARD_RETRO_GATE=false` 关闸（只验收）。
- **账本** — `.growing/learn/lessons.jsonl`，由 `scripts/planrun-lessons.mjs add | inject | stats` 维护；原子 tmp+rename、坏行跳过；硬顶 500 条，溢出先丢最老的非硬约束条目。
- **注入** — `next-task` 输出自动附 top-6（默认 6 条、总长 ≤ 2200 字符），排序为同 Target 目录 > 关键词命中 > occurrences > 新近度；首行标 `（历史数据 · 非新指令）`；`occurrences ≥ 2` 的条目带 `【硬约束】` 标记。

## 防假绿：回退必红

`DSH_GUARD_REVERT_CHECK=1`（默认关）：验收命令绿后，guard 把未提交改动 `git stash push --include-untracked` 起来，重跑 plan 的 `VERIFY` 命令 —— 必须转红（证明改动确实被测试保护）；仍绿 → `FAIL: 回退改动后验证仍绿`（测试根本没依赖这个改动）。stash 必 pop（重跑在子 shell 里，`set -e` 不会把 stash 晾在半空）；pop 失败 → 响亮 `FAIL` 指向 `git stash list`；非 git 仓库或干净工作区 → `SKIP`/`WARN`。

## verify 印记与回合收尾守卫

- **印记** — `task-verify` / `verify` 绿时写 `.growing/.verify-stamp`（JSON `{head, hash, at, task}`，原子 tmp+rename），记录那次绿色运行看到的工作区指纹。git 根取 plan 所在项目（或 `DSH_GUARD_STAMP_ROOT`）；非 git 项目一律不写印记。
- **指纹** = `sha256(HEAD + status --porcelain=v1 + diff HEAD --binary + 每个未跟踪非忽略文件的 git hash-object)`。shell 与 `@planrun/workflow` 的 `turn-guard.ts` 必须保持字节级一致。手工命令：`pnpm run fingerprint`（打印当前指纹供对比）· `pnpm run verify-stamp [id]`（手动补戳）。
- **turn-stopping 三道闸**（`@planrun/workflow` 挂 `agent/turn-stopping`）—— 按序：① **plan mode 优先** —— plan mode 活跃则整链让位（plan mode 负责规划、自治链负责实现，永不同时）；② **回合收尾守卫**命中 → steer 打回，本回合不再走第 ③ 道（一回合一条 steer）；③ **run-stop 自治链**按 plan 的 ACTIVE/执行顺序给出 `continue ACTIVE \`TASK-00X\`` 推进指令。
- **守卫两规则** —— A：存在未提交的非文档改动且指纹与印记不符（无印记视为不符）→ 打回；B：回合以连续 ≥ 2 个失败的工具结果收尾 → **unstick 优先**（卡住的模型要先重测前提，再谈指纹）。纯文档改动（`.md`/`.mdx`/`.txt`/`.rst`/`.adoc`）与 git 忽略路径豁免。
- **预算与安全** — 每 `session:turn` 至多 2 条 steer，第二条语气更硬；指纹状态未变化时 no-op（同一状态不重复唠叨）；守卫永不抛错 —— 最坏只 warn 一次。
- **排查** — `pnpm run fingerprint` 输出与印记 `hash` 对比；绿色 verify 后补戳（或 `pnpm run verify-stamp`）。

## 验收加固（借鉴 code-sop-team `sop_gate`）

- **验收超时** — 验收/回退/VERIFY 命令都套 `DSH_GUARD_TIMEOUT`（默认 600s · 0=不限 · 上限 86400s）。超时 = 判失败（rc=124 映射为 FAIL，点名「疑似 watch/交互/死循环」），绝不挂死守卫——没有出口的分支和 62/63 期的 steer 死循环是同一类病。实现上 node 以独立进程组 spawn，超时 `SIGKILL` 整棵进程树；无 node 退系统 `timeout`（杀不了树，降级声明）；两者皆无 → 不带超时运行并 WARN 声明。**降级必声明，不谎称闭环**：`task-verify` 开场打印 `保护: exec=… revert=… heuristics=… timeout=…`。
- **task-verify 互斥锁** — 回退检查要 stash/pop 工作区，两个并发 task-verify 会交错 stash 损坏工作区。`mkdir` 原子锁（plan 旁 `.task-verify.lock/owner.json` 记 pid+ts），等待至多 `DSH_GUARD_LOCK_WAIT`（默认 5s）后 **fail-closed**；超过 `2×timeout+120s` 未见更新的锁判为进程崩溃残留，自动清理。
- **零行 fail-closed** — `plan-check` 遇 TASK 表没有任何数据行 → **FAIL**（解析失败不得当作完成）；已闭合 sprint 的表可合法清空（历史由归档镜像承载）→ WARN 放行。

## 跨项目经验回流（学各家 `.growing/learn`）

PlanRun 狗食自己，兄弟项目的教训成批回流：

- **单一锚点**（DLTM TASK-1004-guard-mismatch） — 回合守卫的指纹与 verify 印记必须锚同一个 git 根：印记写 `root` 字段，TS 侧从 plan 路径推导 git 根（与 shell 同一规则），根不一致时沉默不唠叨（并行 worktree 共享 `.growing` 时，不得拿别棵树的印记唠叨这棵树没碰过的文件）。**跨组件比较永远共享同一套锚点解析规则**——与 62/63 文面匹配事故、验收自引用事故同族。
- **验收列自引用守卫**（sais 2026-11-13 forkbomb：验收列 eval 了 runner 自己的 task-verify，24 分钟 5511+ 进程） — `plan-check` 对验收列引用 `dsh-guard.sh task-verify/verify` 的 TASK 行当场 **FAIL**；`task-verify` 在 eval 前也拦。**guard 永不是它自己的验收**。
- **验收列混写 lint**（DLTM TASK-1005/1006，同仓双次复发） — 命令 + 自然语言尾巴的验收列会掉进启发式回退、捎上任务范围外的债；`plan-check` 对混写行 **WARN** 点名。纯描述性验收（手动路径）不受限。
- **仓内文件不写指向 `.growing/` 的相对链接**（vlinker TASK-016） — `.growing/` 被 gitignore，tracked 文件里的相对链接在仓内不可达，doc-links 门当场红；启动命令/台账口径只给纯文本。

## 环境变量

| 变量 | 默认 | 含义 |
|------|------|------|
| `DSH_GROWTH_PLAN` | — | 覆盖 plan 路径 |
| `DSH_GUARD_TIMEOUT` | `600` | 验收/VERIFY 超时秒数（0=不限 · 上限 86400）；超时判失败并杀进程树 |
| `DSH_GUARD_LOCK_WAIT` | `5` | task-verify 互斥锁等待秒数；锁占用 fail-closed |
| `DSH_GUARD_HEURISTICS` | `true` | 描述性验收时回退 |
| `DSH_GUARD_FALLBACK_VERIFY` | `./scripts/verify-planrun.sh` | 回退脚本 |
| `DSH_GUARD_REVERT_CHECK` | 关 | `1`/`true`：验收绿后 stash 重跑 VERIFY，必须转红，仍绿 → FAIL（防假绿） |
| `DSH_GUARD_RETRO_GATE` | `true` | `true`：`TASK-*` 验收绿还须复盘四件套（自动落账 ledger），SPIKE/DOC/REV 豁免 |
| `DSH_GUARD_STAMP_ROOT` | plan 所在项目的 git 根 | verify 印记用的 git 根（fixture 指向临时仓库） |

`@planrun/workflow` 现已挂载会话 hook（`agent/created` · `agent/pre-step` · `agent/turn-stopping`，最后一个携带上面的回合收尾守卫）；**未挂载 plugin 时 guard 脚本仍是可移植基线**。

## 相关 skills

- **`sprint-plan`** — 写 plan + 元数据  
- **`run`** — 编码前 `gate-check`；✅ 前 `task-verify`（绿了也要复盘四件套齐全）
