# Working with AI Agents

`VRemind-win` was built and architected from day one through human-agent collaboration. This guide documents the workflow, model stack, prompt practices, and Windows guardrails used to develop and maintain this repository with AI agents.

*(For changes to the portable Swift engine itself, see [`VRemindCore/docs/AGENTS.md`](../VRemindCore/docs/AGENTS.md).)*

---

## 1. The Agent Stack & Philosophy

We use **Google Antigravity** paired with the **[Superpowers](https://github.com/obra/superpowers)** agentic workflow system (skills, subagents, and test-driven development gates).

> [!IMPORTANT]
> **AI Model Policy (No Claude / Anthropic):** Vibecoding and AI-assisted contributions are welcome on `VRemind-win` — preferably using **Open Weight models** (such as **Gemma 4** or **DeepSeek v4.1 Flash**) or ethical non-Anthropic models. This repository is licensed under the **MIT + NO CLAUDE License (`MITNC-1.0`)** in protest of Anthropic's treatment of users (see [dumpclaude.com](https://dumpclaude.com)); do not use Claude or any Anthropic products on this codebase.

```text
┌──────────────────────────────────────────────────────────────────────┐
│                        Human Architect / Lead                        │
│        (Vents raw ideas/screenshots, picks UX, approves specs)       │
└──────────────────┬───────────────────────────────┬───────────────────┘
                   │                               │
                   ▼                               ▼
┌─────────────────────────────────┐  ┌─────────────────────────────────┐
│     Stage 0: Brainstorming      │  │   Stages 1–2: Spec & Planning   │
│         (Gemini Neon)           │  │        (Gemini Carbon)          │
├─────────────────────────────────┤  ├─────────────────────────────────┤
│ • Brain-dump raw feature ideas  │  │ • Formalize design specs        │
│ • React to UI screenshots       │  │ • Architectural boundaries      │
│ • Explore "what I like/want"    │  │ • Edge case discovery           │
│ • Fast prototyping & sparring   │  │ • Atomic Superpowers plans      │
└──────────────────┬──────────────┘  └────────────────┬────────────────┘
                   │                                  │
                   └──────────────┬───────────────────┘
                                  ▼
               ┌──────────────────────────────────────┐
               │ Stages 3–4: Execution & Verification │
               │     Gemini Helium / Hydrogen         │
               │     Gemma 4 / DeepSeek v4.1 Flash    │
               ├──────────────────────────────────────┤
               │ • Subagent Implementers & Reviewers  │
               │ • Strict TDD (Red -> Green -> Refac) │
               │ • dotnet test + swift test + build   │
               └──────────────────────────────────────┘
```

### Model Role Assignment
- **Stage 0 — Brainstorming (`Gemini Neon`):**
  - **Strengths:** Fast, conversational iteration with zero friction when ideas aren't fully formed yet.
  - **Responsibilities:** Venting raw UX frustrations, reacting to WinUI 3 tray/flyout screenshots, riffing on visual direction, and converging on what a feature should feel like before writing a formal spec.
- **Stages 1–2 — Planning & Architecture (`Gemini Carbon`):**
  - **Strengths:** High contextual rigor, structural reasoning, boundary discipline (`VRemindCore` vs. `VRemindCoreCLI` vs. `VRemindWin`), and edge-case discovery.
  - **Responsibilities:** Distilling brainstormed intent into a design spec (`docs/superpowers/specs/*.md`) and breaking work into atomic, single-responsibility tasks in an implementation plan (`docs/superpowers/plans/*.md`).
- **Stages 3–4 — Execution, Implementation & Verification (`Gemini Helium / Hydrogen`, `Gemma 4`, or `DeepSeek v4.1 Flash`):**
  - **Strengths:** High execution speed, precise tool calling, multi-subagent coordination, and coding quality strong enough to execute implementation plans end-to-end solely for coding.
  - **Responsibilities:** Acting as implementer and reviewer subagents under Superpowers (Subagent-Driven Development), writing failing tests first, implementing minimal fixes/features, and running full verification suites.
  - **Open Weight Preference:** **Gemma 4** and **DeepSeek v4.1 Flash** are first-class choices for contributors who prefer Open Weight models alongside **Gemini Helium / Hydrogen**.

---

## 2. Superpowers Workflow Lifecycle

Features, UI overhauls, and bugfixes in `VRemind-win` follow this workflow:

```text
Brainstorm (Gemini Neon)
   ──► Spec & Plan (Gemini Carbon)
   ──► Subagent-Driven Dev (Gemini Helium / Hydrogen, Gemma 4, or DeepSeek v4.1 Flash)
   ──► Build & Test Gate (`dotnet test` + `swift test` + `scripts/build-app.ps1`)
```

1. **Brainstorm (`Gemini Neon` + Superpowers Brainstorming):** Talk through rough ideas, inspect screenshots, cut bloat early, and lock down UX direction.
2. **Design Spec (`docs/superpowers/specs/` via `Gemini Carbon`):** Document goals, non-goals, data/UI flow, Windows 10/11 compatibility guarantees, and trade-offs, then review/approve before coding.
3. **Implementation Plan (`docs/superpowers/plans/` via `Gemini Carbon`):** Break the spec into numbered tasks declaring files, Red failing tests, Green implementation, and verification commands.
4. **Subagent-Driven Development (`Gemini Helium / Hydrogen`, `Gemma 4`, or `DeepSeek v4.1 Flash`):** Dispatch implementer + reviewer subagents per task, ending with a whole-branch review and fresh full-suite verification.

---

## 3. Strict Rules for Coding Agents Working on `VRemind-win`

When prompting an agent to modify this repository, enforce these non-negotiable constraints:

### Rule 1: Keep Core Logic in `VRemindCore`, Windows Glue in `VRemindWin`
> - Stream providers, HTML/JSON parsers, `WatchedChannel` normalization, `StreamMonitorEngine`, and `CelebrationDetector` live in [`VRemindCore`](../VRemindCore/).
> - Never duplicate core scraping/parsing rules inside C# (`VRemindWin.Core`). `VRemindWin` owns the WinUI 3 UI, Win32 tray interop, Windows toast notifications, DPAPI credential storage, and `vremind-core.exe` process bridging.

### Rule 2: Unpackaged Windows 10 1809 LTSC & Windows 11 Compatibility
> - Target runtime remains **Windows 10 version 1809 (build `17763`) and newer** (`x64`) plus **Windows 11 (`ARM64`)**.
> - Keep the app **100% unpackaged** (no MSIX / Microsoft Store dependency) and preserve the 1809-compatible COM toast pipeline (`ToastNotificationManager` + `INotificationActivationCallback`).
> - Respect Accessibility `Reduce Motion` across celebration gradients and DirectX 10 confetti animations.

### Rule 3: Strict Test-Driven Development (Red -> Green -> Refactor)
> - Write failing tests in `VRemindWin/tests/VRemindWin.Tests/` (or `VRemindCoreCLI/Tests/VRemindCoreCLITests/` / `VRemindCore/Tests/VRemindCoreTests/`) before modifying production code.
> - Never hit live external endpoints in unit tests.

---

## 4. Verification Checklist for Agent Handoffs

Before accepting changes generated by an AI agent:

- [ ] `dotnet test VRemindWin\tests\VRemindWin.Tests\VRemindWin.Tests.csproj` passes 100%.
- [ ] `swift test --package-path VRemindCoreCLI -Xcc -D__MM_MALLOC_H` passes 100% (when Swift/CLI/Core files changed).
- [ ] `powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\tests\verify-toolchain-scripts.ps1` passes (when toolchain scripts changed).
- [ ] Core platform logic wasn't duplicated out of `VRemindCore`.
- [ ] Unpackaged Windows 10 1809 LTSC compatibility is preserved.
- [ ] No Claude / Anthropic products were used in compliance with `MITNC-1.0`.
