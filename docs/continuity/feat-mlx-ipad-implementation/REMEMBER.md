# REMEMBER — feat/mlx-ipad-implementation

## Facts that bite (verified 2026-11)

- **Wildcard dev profiles cannot carry `com.apple.developer.kernel.increased-memory-limit`** → Xcode silently strips it; `os_proc_available_memory()` reads ~5.3 GB. Fix = explicit App ID + explicit profile + **manual signing** (`PROVISIONING_PROFILE_SPECIFIER`). Automatic signing kept picking the wildcard even with an explicit profile present.
- **ASC API cannot set the capability.** `POST /v1/bundleIdCapabilities` rejects `INCREASED_MEMORY_LIMIT` (not a valid capabilityType). Portal toggle only (Identifiers → app → Capabilities). Everything else (App ID creation, profile create/download, device/cert lookup) works fine via API.
- **Xcode can silently empty the `.entitlements` file** (observed: file became `<dict/>`). Always check `cat *.entitlements` and the `.xcent` after signing-related work; verify with `codesign -d --entitlements :-`.
- **`SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`** (Xcode 26/27 default) makes unannotated closures MainActor-isolated → any CoreAudio/realtime callback traps with SIGTRAP (`swift_task_isCurrentExecutorWithFlagsImpl`). Audio-thread closures must be `nonisolated` and capture only Sendable values.
- **SPM artifact downloads wedge on `SecItemCopyMatching`** (keychain) on this machine — pre-seed `~/Library/Caches/org.swift.swiftpm/artifacts/<mangled-url>` (mangle: keep [A-Za-z0-9_.], everything else → `_`; verified against lock filename) and verify sha256 against the manifest.
- **`swift build` fails on the C++ interop package** (clang module scan); use `xcodebuild` (package scheme `MLXChatPackages-Package` on macOS, app project for iOS).
- **LocalLLMClient 0.5.0 pins swift-syntax 600.x** → mlx-swift-lm must be ≤3.31.x. Upgrading mlx-swift-lm requires LocalLLMClient to bump first.
- **LocalLLMClient is vendored** (`Vendor/LocalLLMClient`, patched: modulemap `requires cplusplus`, `-std=c++17`); llama.cpp submodule @ `e365e658`. `git submodule update --init --recursive` required after clone.
- **largo disk rule:** never download models locally; models download on-device. A 5.6 GB "just to check" download was a mistake and was deleted.
- **hf.co downloads from the iPad hit `NSURLErrorTimedOut`** with the default 60 s `timeoutIntervalForRequest`; user retry worked.
- ASC API JWT: ES256, `aud=appstoreconnect-v1`, ≤20 min exp. Issuer ID + App Manager key in `~/.bash/.env` (`APPLE_STORE_CONNECT_ISSUER_ID`, `APPLE_STORE_API_KEY__MNGR` = key id `4F6Z26DGJ9`; .p8 in Google Drive keys folder). `APPLE_KEY_ID` in env is the *other* key (2XL4MLHC64) — do not confuse.
- App ID `com.zautke.mlxchat` = ASC id `65D83K3RX7`; profile `MLXChat Development` = `R3DCSK8A9C`; cert `Q67PA2TYR2`; presto device id `7YNLU3SSB8` (UDID 00008132-001C383636B9001C).
- PR #1 (feat/mlx-ipad-implementation → development) is the only PR; keep it mergeable.
- Crash logs pull: `xcrun devicectl device copy from --device <udid>` (systemCrashLogs domain); MLXChat-*.ips symbolicates itself.

## Invariants

- Entitlements required on device: `increased-memory-limit` + `extended-virtual-addressing` (verify post-build, every build).
- No model weights in git. `.research/` is gitignored.
- `development`/`main` never committed to directly.
