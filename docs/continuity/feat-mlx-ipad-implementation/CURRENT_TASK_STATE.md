# CURRENT TASK STATE — feat/mlx-ipad-implementation

**As of:** 2026-11-28 (mid-session)
**Branch:** `feat/mlx-ipad-implementation` @ `ec51c5c` (pushed; PR #1 open → `development`)
**Device:** presto — iPad Pro 11" M4, iPadOS 27.2, UDID 00008132-001C383636B9001C (unlocked, reachable via devicectl)

## Where we are

1. App is installed and launches on presto; model (Qwen3.5-9B-MLX-4bit, ~6 GB) finished downloading.
2. **Mic tap crashed the app.** Agent 1 (forensics) root-caused it: SIGTRAP in the audio tap closure — `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` makes the `installTap` closure MainActor-isolated; CoreAudio calls it on a realtime queue; Swift executor check traps. Fix NOT yet applied. See `docs/audits/01-mic-crash-forensics.md`.
3. Agent 2 (whole-codebase audit) was launched; report expected at `docs/audits/02-codebase-audit.md` (untracked in git).

## Immediate next steps

1. Read `docs/audits/02-codebase-audit.md` when it lands; triage.
2. Apply the audit-01 fix (Voice files: nonisolated tap closure capturing only Sendable values; per-tap `BufferConverter`; mirror in `SFSpeechDictation.swift`).
3. `xcodebuild clean build` → `devicectl install` → launch → tap mic, dictate, verify no crash + text lands in composer; screenshot before/after.
4. Commit fix(es), push, update PR #1.

## Open questions for the user

- Two competing v2 manuals now exist (`claude@_opus4-7_MLX-iPad-M4-Implementation-Manual.md` = my 2026-11-25 SOTA rewrite; `docs/MLX-iPad-M4-Implementation-Manual-v2.md` = user/agent Nov 28 refresh, different conclusions, e.g. mlx-swift-lm 3.33.0 which cannot resolve with LocalLLMClient 0.5.0). Reconcile which is canonical.
- Download robustness: keep HF default session (60 s timeout — first attempt died on `NSURLErrorTimedOut`) or move to background URLSession/resume?

## Environment gotchas (this machine)

- SPM's artifact download wedged on `SecItemCopyMatching`; pre-seeded artifact cache (llama.cpp b8851 xcframework, checksum-verified) at `~/Library/Caches/org.swift.swiftpm/artifacts/`.
- `swift build` fails on the C++ module; build via `xcodebuild` (package scheme `MLXChatPackages-Package`, macOS) or the app project.
- Xcode 27 clang scanner requires `requires cplusplus` in the vendored modulemap + C++ interop on importing targets.
- largo disk is small — never download models here; device downloads only.
- Xcode MCP headless: `xcrun mcp-server` running, `/` permitted; `xcodebuild` CLI is the reliable path.
