---
layout: home

hero:
  name: PlanRun
  text: Plan once · Run with gates · Ship with receipts.
  tagline: Super Cursor workflow SOP for DeepSeek Harness — 28 skills · 12 personas · one bundle
  image:
    src: /logo.svg
    alt: PlanRun
  actions:
    - theme: brand
      text: Install
      link: /en/install
    - theme: alt
      text: Quickstart
      link: /en/quickstart
    - theme: alt
      text: GitHub
      link: https://github.com/wangqiqi/planrun

features:
  - icon: 🧭
    title: 28 bundled skills
    details: master · sprint-plan · run · review · release · delivery · debug · test · security · mcp … mounted via Cordis plugin on your DSH profile.
  - icon: 🎭
    title: 12 personas
    details: config/roles.json defines voice and tone; run-start hook injects Persona hints without breaking verify discipline.
  - icon: 📦
    title: "@planrun/bundle"
    details: one bundle for skill-provider + workflow hooks — install from a pinned GitHub tag today, npm publish pending (same pattern as turtle-ui).
  - icon: 🌱
    title: ".growing/"
    details: plan · learn · archive mirror Super Cursor's .growing/ — project-local, usually gitignored, auditable.
  - icon: 🚧
    title: Workflow guard
    details: gate-check · plan-check · task-verify · next-task · doctor — no coding before PLAN_APPROVED; no ✅ without verify.
  - icon: 🔄
    title: Super Cursor mapping
    details: sprint-plan ↔ plan · ask_user_question ↔ AskQuestion · full table in mapping docs.
---

## Daily mantra

**One sprint-plan approval · one run loop · interrupt only on decisions · ✅ only after verify**

`master` → `sprint-plan` → `run` → `release` · `delivery`

## Who should use PlanRun

| Scenario | Recommendation |
|----------|----------------|
| ✅ DeepSeek Harness user wanting plan → run → verify discipline | Install the bundle — `@planrun/bundle`, or `github:wangqiqi/planrun#<tag>` while npm is unpublished |
| ✅ Need bundled skills + personas without hand-copying a rules/skills pack | Cordis plugin + growth templates |
| ⚠️ Cursor only, no DSH | Super Cursor pack (separate repo) install |
| ❌ Standalone desktop app or zero Node | Out of scope — host is DSH + Node |
