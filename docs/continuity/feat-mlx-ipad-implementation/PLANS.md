# PLANS — MLXChat (feat/mlx-ipad-implementation)

**Goal:** Ship MLXChat — on-device LLM chat for iPad Pro M4 (16 GB, "presto") — as a signed, installable app.

## Current state (2026-11-28)

- App builds (`xcodebuild` + Xcode MCP `BuildProject` both green), installs on presto via `devicectl`, launches.
- Entitlement saga resolved: explicit App ID `com.zautke.mlxchat` (ASC API id `65D83K3RX7`) with **Increased Memory Limit** + **Extended Virtual Addressing**; explicit dev profile `MLXChat Development` (R3DCSK8A9C) installed on device; manual signing in `project.yml`.
- Model download (Qwen3.5-9B-MLX-4bit, ~6 GB) completed on-device after user tapped Retry; default HF downloader hit `NSURLErrorTimedOut` (60 s `timeoutIntervalForRequest`, swift-huggingface `.default` URLSession).
- **Crash**: user tapped mic → app died. Agent 1 forensics (docs/audits/01-mic-crash-forensics.md): SIGTRAP from actor-isolation violation — `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` made the `installTap` closure MainActor-isolated; CoreAudio invokes it on a realtime queue; `swift_task_isCurrentExecutorWithFlagsImpl` traps. NOT jetsam.
- PR #1 (feat/mlx-ipad-implementation → development) open with all commits.

## Phases

1. ✅ Research (3 agents, 2026-11-25) + manual v2 rewrite
2. ✅ Implementation (packages + app + server + voice)
3. ✅ Build/sign/install/launch on presto
4. ⏳ Fix mic crash (audit done, fix NOT applied)
5. ⏳ Verify inference on-device (model downloaded; needs crash fix + relaunch)
6. ⏳ Full-codebase audit (agent 2, docs/audits/02-codebase-audit.md) — triage findings, fix P0/P1
7. ⏳ Reconcile the two v2 manuals; PR #1 review; merge to development

## Non-goals / standing constraints

- No model downloads on largo (largo disk policy). Model downloads happen on-device only.
- No changes to Apple Developer account state beyond what was done (App ID created, 2 capabilities enabled, 1 profile created).
- `development`/`main` untouched; all work lands via PR #1.
