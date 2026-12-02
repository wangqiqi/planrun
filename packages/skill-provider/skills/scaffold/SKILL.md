---
name: scaffold
description: >-
  Scaffold new or empty projects: detect stack, preview the file list, apply with user
  confirmation. Skeletons are hand-written from the stack conventions in catalog.md —
  nothing is copied from an external repo. Say 初始化 / 创建项目 / scaffold.
disable-model-invocation: true
user-invocable: true
---

# scaffold

Catalog: [catalog.md](catalog.md)

**Standalone**: skeleton files are written by the agent at apply time, following the stack conventions in [catalog.md](catalog.md). There is no bundled template directory and no external scaffold CLI.

**Gate**: scaffolding is **user-authorized** repo initialization. An empty repo (no manifest files) may be scaffolded without a plan mirror. **Existing code** requires an audit + `ask_user_question` first, a preview before any write, and never a silent overwrite.

## Triggers

- user says「初始化项目」「创建脚手架」「空仓库怎么开始」
- **`sprint-plan`** phase: new repo → confirm stack → apply or `TASK-001` acceptance
- always communicate before mutating files

## Flow (empty project)

1. **Detect** — inspect the target for manifest files (`package.json` · `go.mod` · `Cargo.toml` · `pyproject.toml` · `Makefile` · `CMakeLists.txt`). Nothing found → `state=empty`; proceed.

2. **`ask_user_question`** (stack, package manager, optional bundles — ≤4 options per round; if tool unavailable → numbered prose options per **`master`**)

   | Question | examples |
   |----------|----------|
   | project type | frontend · backend · systems |
   | stack | `react-vite-ts` · `go-api` · `python-fastapi` · … (see catalog) |
   | growth seeds | run **`install-planrun.sh --here --copy-plan`** after scaffold? |

3. **Preview** — before writing anything, list every file that will be created (paths + one-line purpose) following the catalog conventions for the chosen stack; explain `post_apply` steps and the verify entrypoint.

4. **Apply** — only after explicit user「确认 / apply」: write the skeleton files (no overwrite of existing files).

5. **Closeout**

- run the catalog `post_apply` steps for the stack
- `./scripts/verify.sh` or project equivalent
- **`install-planrun.sh --here --copy-plan`** → `.growing/plan.md`
- **`learn`** → write stack conventions to `.growing/learn/dev-conventions.md`
- **`sprint-plan`** → first Sprint if multi-step work remains

## Flow (existing project)

1. audit — no direct writes
2. Report structure · deps · quality (lint/test/CI/README/plan mirror)
3. `ask_user_question`: full scaffold · add `scripts/verify.sh` only · advice only
4. preview → confirm → write (**never overwrite** existing files; list any collision and skip)
5. align with **`learn`** for project-specific conventions

## With sprint-plan / run

| scenario | approach |
|----------|----------|
| empty repo first | scaffold confirm → apply → **`sprint-plan`** |
| planned init | Sprint `TASK-001` acceptance: scaffold apply + verify |
| advice only | `SPIKE-*` research, archive, then `TASK-*` |

**`run`** scaffold tasks still require clear Goal / ACTIVE row in `.growing/plan.md`.

## Forbidden

- apply without confirmation (especially `established` repos)
- overwrite existing files silently
- project-specific paths in scaffold output (use **`learn`** or team docs)
