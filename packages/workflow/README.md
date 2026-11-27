# @planrun/workflow

PlanRun 的 DSH workflow 插件：把 plan → run → verify 的 SOP 挂到 agent 生命周期钩子上——growth 目录初始化、回合开场注入、回合收尾守卫与自治链推进。

## 钩子面（hooks map）

| 钩子 | 时机 | 做什么 |
|------|------|--------|
| `agent/created` | 会话创建（DSH 2026-09-09 起由 `agent/session-start` 改名而来，旧名不再发出） | 重置该 agent 的 loop 计数；`ensureGrowth`（无 `.growing/` 时从模板播种 plan.md）；persona + run-start 开场注入 |
| `agent/pre-step` | 每步执行前 | `ensureGrowth` 兜底（模板缺失/被删时自愈），然后放行 `next()` |
| `agent/turn-stopping` | 一回合将要结束、且 inbox 无待投输入时（`@mode serial`） | 三道闸，按序：① **plan mode 优先**——plan mode 活跃则整体让位（plan mode 负责规划，自治链负责实现，永不同时）；② **回合收尾守卫**（turn guard，见下）命中 → steer 打回，本回合不再走第 ③ 道（一回合一条 steer，两条会在同一个 loop 步里互相打架）；③ **run-stop 自治链**——按 plan 的 ACTIVE/执行顺序给出 `continue ACTIVE \`TASK-00X\` …` 的推进指令 |

`agent/turn-stopping` 的 payload 是 `{ agent, turn, signal }`；但既有宿主/测试会以不带 `turn`（或 agent 无 `session.id`/events）的最小 payload 调用，守卫两侧都做了降级：`turn` 缺省按 0 处理，events 缺省按空处理——链本身不受影响。

## 回合收尾守卫（turn guard）

吸收自 dsh-stack 的 st-loop（github 58fly/dsh-stack，v0.3.3）并改为 git 口径。读会话持久事件日志（`session.snapshotEvents()` ?? `session.events`，只认 `data.turn === turn` 的事件），两条规则：

- **规则 B · 解套（unstick）**：本回合尾部**连续 ≥2 次** `tool/result` 的 `isError` → 打回「别再试同一条路子的第三个变体：先点名这些尝试共享的前提，验证那个前提，然后换路子」。优先级高于规则 A（卡住的模型先需要前提测试）。
- **规则 A · 证据（evidence）**：工作区有**未提交改动**、且最后一次成功 verify 的**印记盖不到当前树**（指纹不匹配）→ 打回点名文件，要求跑 `pnpm run task-verify` 或 plan 的 VERIFY 再收尾，或一行说清无法验证的是什么。

**预算与去重**（照搬 st-loop 的 claim）：每 `session.id:turn` 最多 2 次 steer；第二次措辞加硬（「（第二次）」）；同一状态下重复触发（`seen = 本回合事件数` 未增长）→ 直接 no-op，绝不重复 nudge。无 `session.id` 的 agent 用 per-agent 匿名键，预算互不串。

**豁免**：非 git 项目（没有树可盖印 → 静默，永远不报错）；纯文档改动（`.md/.mdx/.txt/.rst/.adoc` 等——没有命令能证明文档，st-loop 的 prose 豁免在 git 口径下的对应物；被 `.gitignore` 排除的文件——含整个 `.growing/`——天然不进指纹与改动列表）。

**失败策略**：守卫自身任何异常只 `logger.warn` 一次（warnOnce），**绝不**让抛错的监听器把回合打成 error——守卫是保护 loop 的，不能成为回合死掉的原因。

## verify 印记契约（`.verify-stamp`）

守卫判「有没有成功 verify 盖住当前树」不靠记忆，靠一份磁盘上的指纹：

```
.growing/.verify-stamp  →  {"head":"…","hash":"<sha256>","at":"…","task":"…"}
```

**指纹配方**（shell 写、TS 读，两侧必须逐字节一致，否则每回合都会被误判未验证）：

```
sha256(
  git rev-parse HEAD            （无 commit 时 "(no HEAD)"）
+ git -c core.quotePath=false status --porcelain=v1
+ git diff HEAD --binary
+ 每个未跟踪且未被忽略文件的 git hash-object   （-z 列表，NUL 分隔）
)
```

- **谁写**：`scripts/dsh-guard.sh` —— `task-verify` 验收绿（含回退验证绿）自动写；`guard verify` 全量绿且确实在项目树内跑时写；手写 `dsh-guard.sh verify-stamp [id]` 兜底；排查用 `dsh-guard.sh fingerprint` 打印当前指纹与印记对比。
- **谁读**：本包 `src/turn-guard.ts` 的 `workingTreeFingerprint(cwd)` —— 同配方，TS 侧直接对原始 Buffer 做 sha256（`git diff --binary` 的输出不是合法 UTF-8，走字符串会毁摘要）；`hash-object` 失败（TOCTOU：列到但取不到）→ 返回 null，守卫放弃主张证据，绝不猜。
- **git 根**：印记只认 **plan 所在项目**的 git 根（或 `DSH_GUARD_STAMP_ROOT` 覆盖）——绝不拿 planrun 安装目录冒充项目树；plan 项目非 git → WARN 跳过、不写文件。
- **自检**：`scripts/guard-fixtures.sh verify-stamp`（11 个子断言：稳定性、四种移动因子、忽略排除、task-verify 自动写、非 git 降级）+ `tests/turn-guard.test.mjs` 的 shell/TS 指纹一致性用例（同一个临时仓库，`dsh-guard.sh verify-stamp` 写的 hash 必须等于 `workingTreeFingerprint` 算出的 hash）。

## 布局

```
src/
  index.ts        插件入口：三个钩子的接线（见上表）
  turn-guard.ts   回合收尾守卫：指纹、事件规则、预算、打回文案
  run-stop.ts     run-stop 自治链：continue ACTIVE / 推进 / MAX_LOOPS 停手
  plan-parser.ts  plan.md 解析（ACTIVE/NEXT/表格/执行顺序/verifyCmd）
  growth.ts       ensureGrowth：.growing/ 播种与自愈
  persona.ts      dashu persona 解析与开场注入
  growth-paths.ts .growing 路径常量
  dsh-shim.ts     Cordis/DSH 最小类型面（宿主类型缺失时的自持声明）
templates/        构建时复制到 lib 的 .growing 模板（plan.md 等）
tests/
  workflow.test.mjs   既有：run-stop 链、plan mode、persona、解析
  turn-guard.test.mjs 新：指纹一致性、两条规则、预算、钩子集成
```

## 构建与测试

```
pnpm --filter @planrun/workflow build   # tsc && emit-js.mjs && copy-templates.mjs
pnpm --filter @planrun/workflow test    # build + node --test tests/*.test.mjs
```

`lib/` 是提交进仓库的产物（profile 安装走拷贝，不走安装脚本）；改 `src/` 后必须先 build 再提交（仓库根的 `scripts/verify-lib-sync.sh` 以 git HEAD 为基准查 lib 与 src 是否漂移）。
