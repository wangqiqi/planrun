# 发布 PlanRun 到 npm

> **状态：尚未发布。** `registry.npmjs.org` 对 `@planrun/bundle` · `@planrun/workflow` · `@planrun/skill-provider` 均返回 HTTP 404（对照组 `yaml/latest` 返回 200），维护者机器上也没有 npm token。下面「维护者发布」一节是**文档化流程**，不是一次已完成发版的记录。用户当前请走固定 tag 的 GitHub 直装 —— 见下文「GitHub 直装」一节。

`@planrun` 作用域包含三个包：

| 包 | 作用 |
|----|------|
| `@planrun/skill-provider` | 28 bundled skills + `roles.json` |
| `@planrun/workflow` | Cordis plugin（growth · run-start · run-stop · persona） |
| `@planrun/bundle` | DSH profile bundle（`dsh.bundle.patch` = 单个生成的 `cordis.patch.yml`） |

目录 `packages/bundle-planrun/` 对应 npm 名 **`@planrun/bundle`**。

`cordis.patch.yml` 由 `node scripts/gen-presets.mjs` 从手写的 `cordis.base.patch.yml`（skills/workflow 行）加 `presets/<id>/{preset.yml,plugins.yml}`（四个 agent preset 行）合并生成；`pnpm run verify` 在它过期时报错。每个安装面一个合并文件：catalog 静态审查只收 `dsh.bundle.patch` 单个非空字符串，原 `cordis.patch.yml` + `presets.patch.yml` 两文件对已按序合并（DSH 按文件内行序应用 patch，顺序不变）。`verify:publish` 会读 `dsh.bundle.patch` 并断言声明的文件在 tarball 里。

## 用户安装

**当前可用（GitHub tag，必须固定版本）：**

```sh
dsh plugin --profile web add "github:wangqiqi/planrun#<tag>"   # 当前版本：#v1.10.3
```

**npm scope 发布之后（目前该命令返回 404）：**

```sh
dsh plugin --profile web add @planrun/bundle
```

bundle 变更后**重启** profile（`dsh web`）。

发版后可用 `pnpm run verify:npm` 端到端验证 registry 上的产物（装进一次性 profile 并 boot）；指定版本：`bash scripts/verify-npm-install.sh @planrun/bundle@1.8.2`。

## 维护者发布

> **仅为流程文档，尚未对该 scope 执行。** 维护者机器上没有 npm token，下面任何一条都还没跑过。

### 前置

- Node `^22.19` 或 `>=24`  
- `npm login`（`@planrun` 权限）  
- `pnpm run build` · `verify` · `verify:publish` 全绿

### 发布顺序

1. `@planrun/skill-provider`  
2. `@planrun/workflow`  
3. `@planrun/bundle`

```sh
pnpm run build
pnpm run verify:publish
pnpm run publish:packages
```

仅 pack 不上传：

```sh
bash scripts/publish-packages.sh --pack-only
```

### 本仓 dev vs npm

- **Monorepo**：`workspace:^` 链 sibling  
- **发布**：`pnpm publish` 自动把 `workspace:^` 写成 semver

### GitHub 直装（免 npm 发布）

**这是用户当前唯一可用的安装通道。** 仓库根本身就是 DSH bundle，因此不需要先发布 npm：

```sh
dsh plugin --profile web add "github:wangqiqi/planrun#<tag>"   # 当前版本：#v1.10.3
```

pnpm 取源码后，DSH 直接挂载 `./cordis.patch.yml`（相对行名转成 `file://` URL）与 preset 声明。根 manifest 不声明 `prepare`，运行时（`packages/*/lib/*.js`）随源码提交，因此安装**不执行任何构建脚本**，也不需要 `allowBuilds` 授权。`pnpm run verify:lib` 会在提交的运行时与 `src/` 不一致时报错。

请固定 tag 或 commit。**GitHub 通道与 `@planrun/bundle` 只能选一个。** `pnpm run verify:github` 端到端跑通整条链路（`PLANRUN_GIT_SPEC=git+file:///path/to/checkout#main` 可验证尚未 push 的本地提交）。

## 项目 growth + guard
```sh
./scripts/install-planrun.sh --here --copy-plan
```

种子 `.growing/` 并复制 guard 到 `scripts/`。

## 相关

- [quickstart.md](quickstart.md)  
- [workflow-guard.md](workflow-guard.md)  
- [naming.md](naming.md)
