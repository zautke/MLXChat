# TASKS — feat/mlx-ipad-implementation

## Done
- [x] SOTA research (3 agents) + manual v2 rewrite (2026-11-25)
- [x] `MLXChatPackages` SPM package: Core / EngineMLX / EngineLlama / Server / RAG + tests (5/5 pass)
- [x] XcodeGen project; iOS 26 target; Swift 6; strict concurrency
- [x] Build for presto; install via devicectl; launches
- [x] App ID created (ASC API); Increased Memory Limit + Extended Virtual Addressing enabled (portal)
- [x] Explicit dev profile `MLXChat Development` created + installed; manual signing; `.entitlements` restored after Xcode emptied it
- [x] Verified signature carries both entitlements (`codesign -d --entitlements :-`)
- [x] Model download on presto completed (user-driven Retry)
- [x] Mic crash root-caused (agent 1, docs/audits/01-mic-crash-forensics.md)
- [x] docs/MLX-iPad-M4-Implementation-Manual-v2.md moved to docs/ and committed

## Now
- [ ] Apply mic-crash fix from audit 01 (nonisolated tap helper; per-tap BufferConverter; iOS 27 `installTap(...error:)`; same fix in SFSpeechDictation)
- [ ] Rebuild, reinstall on presto, verify mic → dictation → send works; watch jetsam
- [ ] Triage docs/audits/02-codebase-audit.md (P0/P1 first)
- [ ] Commit fixes; push to PR #1

## Next
- [ ] Verify on-device: generation quality/tok/s, `curl 127.0.0.1:8765/v1/chat/completions` on iPad
- [ ] Reconcile docs/MLX-iPad-M4-Implementation-Manual-v2.md (user's, Nov 28) with the v2 rewrite (this branch)
- [ ] PR #1 review → merge to development
- [ ] Consider default `timeoutIntervalForRequest` bump / background URLSession for model downloads (60 s default killed first attempt)
- [ ] PR body: note App ID capability dependency + manual-signing requirement

## Follow-ups / debt
- mlx-swift-lm pinned 3.31.3 (LocalLLMClient 0.5.0 needs swift-syntax 600.x); TurboQuant + MLXFoundationModels blocked until upstream bumps
- LocalLLMClient vendored at `Vendor/LocalLLMClient` (patched: modulemap `requires cplusplus`, `-std=c++17`); llama.cpp is a direct submodule @ e365e658
- kb runbook: `runbooks/Increased Memory Limit Entitlement (iOS App Store Connect).md` (verified)
