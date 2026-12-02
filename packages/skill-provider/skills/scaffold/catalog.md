# Scaffold catalog (planrun)

**Conventions only**: there is no bundled template directory — at apply time the agent hand-writes the skeleton files from the conventions below. tier: **standard+** (lint/test/verify/README + CI + `.env.example`).

| id | category | tests | loop |
|----|----------|-------|------|
| `react-vite-ts` | frontend | Vitest+RTL · `tests/` | test.sh → verify.sh |
| `vue-vite-ts` | frontend | Vitest · `tests/` | same |
| `nextjs-ts` | frontend | Vitest · App Router | same |
| `go-api` | backend | `tests/integration` + internal | same |
| `rust-axum` | backend | `tests/*.rs` · `app()` | same |
| `python-fastapi` | backend | unit+integration · pytest | same |
| `cpp-cmake` | systems | GoogleTest · `tests/` | same |

## Skill vs conventions

| kind | location | role |
|------|----------|------|
| **skill** | `packages/skill-provider/skills/scaffold/SKILL.md` | detect → `ask_user_question` → preview → apply |
| **conventions** | the table above | stack skeleton · tests · verify loop, hand-written at apply time |
| **rules** | `.growing/learn/dev-conventions.md` (per project) | post-scaffold coding SOP, owned by **`learn`** |

## post_apply

After apply, run the `post_apply` steps for the stack, then `./scripts/verify.sh`.

| id | key steps |
|----|-----------|
| react / vue / nextjs | `npm install` → verify |
| go-api | fix `go.mod` module path → `go mod tidy` → verify |
| rust-axum | `cargo test` → verify |
| python-fastapi | venv → `pip install -e '.[dev]'` → verify |
| cpp-cmake | verify (cmake build + ctest) |

## Standalone projects

When the target has only `.growing/` and harness skills:

1. Use **`install-planrun.sh --here`** for growth seeds
2. For greenfield app stacks, hand-write the standard+ layout per the conventions above (README + verify entrypoint first)
3. Do **not** assume any scaffold CLI or template directory exists in the target repo

## Extension

Unlisted stacks (Spring Boot, Django, …): after `ask_user_question`, hand-write the standard+ layout or add a new stack row (id · category · tests · loop) to this catalog.
