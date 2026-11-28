# SESSION LOG — feat/mlx-ipad-implementation

## 2026-11-28 (session 2) — entitlement saga closed; mic crash root-caused

- ASC API: `POST /v1/bundleIds` created `com.zautke.mlxchat` (id 65D83K3RX7). `POST /v1/bundleIdCapabilities` rejected `INCREASED_MEMORY_LIMIT` (not a valid capabilityType) → portal-only toggle; enabled **Increased Memory Limit** + **Extended Virtual Addressing** via browser automation (signed in).
- Created explicit dev profile `MLXChat Development` via API (cert `Q67PA2TYR2`, device presto `7YNLU3SSB8`), installed to `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`.
- Xcode kept selecting wildcard profile → switched to **manual signing** (`project.yml`: `CODE_SIGN_STYLE=Manual`, `PROVISIONING_PROFILE_SPECIFIER=MLXChat Development`). Signature now carries both entitlements (verified with `codesign -d --entitlements :-`).
- Found `.entitlements` had been silently emptied to `<dict/>` — restored + committed (`997acf5`).
- Model download on device: first attempt died `NSURLErrorTimedOut` (60 s default); user tapped Retry; completed.
- **User tapped mic → app crashed.** Agent 1 forensics: SIGTRAP in audio tap closure (MainActor-isolated closure called on realtime audio queue). NOT jetsam. Fix pending.
- docs/MLX-iPad-M4-Implementation-Manual-v2.md (user's parallel research refresh) moved to `docs/` and committed (`ec51c5c`).
- Commits pushed: 6ec3c23 → bec8cc2 → 997acf5 → ec51c5c. PR #1 open.

## 2026-11-25 (session 1) — research, build, first deploy

- 3 research agents → SOTA as of 2026-11-25; manual rewritten (v2, in-place). Key: Qwen3.5-9B-MLX-4bit default; SpeechAnalyzer is the iOS 26+ dictation path; mlx-swift-lm pinned 3.31.3 (LocalLLMClient 0.5.0 → swift-syntax 600.x; ≥3.32 needs 602+). TurboQuant/MLXFoundationModels blocked by the pin.
- Built `MLXChatPackages` (Core/EngineMLX/EngineLlama/Server/RAG) + SwiftUI app; XcodeGen; iOS 26; Swift 6 strict.
- Build blockers fixed: SPM keychain wedge (pre-seeded artifact cache), LocalLLMClient vendored + patched (`requires cplusplus`, `-std=c++17`), llama.cpp as direct submodule @ e365e658, C++ interop enabled on app + MLXChatEngineLlama, Hummingbird 2.29 SSE via `ResponseBody(asyncSequence:)`.
- Tests 5/5 pass (macOS). Installed + launched on presto; hit `os_proc_available_memory()` ≈ 5.3 GB (wildcard profile) → error screen by design; blocked on entitlement (resolved 2026-11-28).
- Xcode MCP: registered in opencode config; headless server enabled; `BuildProject` via MCP works (29 s, 0 errors).
- Agents spawned: (1) mic-crash forensics — done, verdict above; (2) full-codebase audit — in flight at time of writing.
