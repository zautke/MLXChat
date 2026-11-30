# Audit 01 — Mic-tap crash forensics (MLXChat, iPad Pro 11" M4, iPadOS 27.2)

**Date:** 2026-11-28
**Device:** iPad Pro 11" M4 ("presto"), UDID 00008132-001C383636B9001C, iPadOS 27.3 (24C5049f) per crash log (`os_version: iPhone OS 27.3`), model iPad16,4
**Build:** MLXChat 1.0 (1), bundle id `com.zautke.mlxchat`, Debug build (`MLXChat.debug.dylib` present in image list), branch `feat/mlx-ipad-implementation`
**Trigger:** user tapped the mic button in the chat UI; app terminated immediately.
**Verdict: HARD CRASH (SIGTRAP / EXC_BREAKPOINT), not jetsam. Root cause: Swift actor-isolation runtime trap — the `AVAudioNodeTap` closure formed in `@MainActor`-isolated `SpeechAnalyzerDictation.startMic()` is invoked by CoreAudio on the realtime tap queue, and the Swift runtime's dynamic isolation check (`swift_task_isCurrentExecutorWithFlagsImpl` → `dispatch_assert_queue`) traps because the closure is not running on the main executor.**

---

## 1. Evidence — crash log (primary source)

Pulled from device via `xcrun devicectl device copy from --device 00008132-001C383636B9001C --domain-type systemCrashLogs`. Files copied to `/tmp/mlxchat-crashlogs/`.

**`MLXChat-2026-11-28-134145.ips`** (bug_type 309, `EXC_BREAKPOINT` / `SIGTRAP`, incident `38BB9D9C-4D92-4D3F-9CBF-2E7773DAF62E`, pid 12788, launched 13:16:15, crashed 13:41:45):

- `exception`: `codes: 0x0000000000000001, 0x00000001c81f86e0`, `type: EXC_BREAKPOINT`, `signal: SIGTRAP`
- `termination`: `namespace SIGNAL, code 5, indicator "Trace/BPT trap: 5"`
- `faultingThread`: **17**, `queue: "RealtimeMessenger.mServiceQueue"`, `triggered: true`
- Faulting thread stack (bottom-up):
  - `AVAudioNodeTap::TapMessage::RealtimeMessenger_Perform()` (AVFAudio)
  - `thunk for @escaping @callee_guaranteed (@guaranteed AVAudioPCMBuffer, @guaranteed AVAudioTime) -> ()` (MLXChat.debug.dylib)
  - **`closure #1 in SpeechAnalyzerDictation.startMic()`** (MLXChat.debug.dylib, imageOffset 303696)
  - `swift_task_isCurrentExecutorWithFlagsImpl` (libswift_Concurrency)
  - `_swift_task_checkIsolatedSwift` → `dispatch_assert_queue` → `_dispatch_assert_queue_fail` → `brk 1` (ESR: `(Breakpoint) brk 1`)
- `asi`: null. No C++ exception, no Swift error, no memory-corruption signature. This is a deterministic isolation assertion, not heap corruption.
- App was `Foreground`, `procRole: Foreground`, not suspended.

This is the textbook signature of calling actor-isolated code from a non-isolated synchronous callback. The tap block is invoked by CoreAudio's realtime messenger queue — never the main queue — so the first audio buffer delivered after `installTap` trips the check. Deterministic, not flaky, not load-dependent.

**`JetsamEvent-2026-11-28-133521.ips`** (bug_type 298, 13:35:21, six minutes before the crash): MLXChat (pid 12788) is listed as `active/frontmost` but was **not** the killed process — `largestProcess` was `News`. `rpages: 2045`, `lifetimeMax: 2806` pages. MLXChat survived this event and ran for another ~6.5 minutes. **Jetsam did not kill the app.** Memory pressure is real (see §5) but is not the cause of this crash.

**`MLXChat.diskwrites_resource-2026-11-28-133638.ips`**: 4.3 GB written over ~19 min (≈3.76 MB/s) — consistent with the one-time 9B-model download. Not crash-relevant.

## 2. Root cause — code

`MLXChat/Voice/SpeechAnalyzerDictation.swift`:

- Line 9–10: `@MainActor final class SpeechAnalyzerDictation: Dictation` — the whole class, including `startMic()`, is MainActor-isolated.
- Line 70–85, `startMic()`:
  ```swift
  let inputNode = audioEngine.inputNode
  let nativeFormat = inputNode.outputFormat(forBus: 0)
  inputNode.installTap(onBus: 0, bufferSize: 4096, format: nativeFormat) { [weak self] buffer, _ in   // line 77
      guard let self, let format = self.format, let builder = self.inputBuilder else { return }      // line 78
      if let converted = try? BufferConverter.shared.convert(buffer, to: format) {                   // line 79
          builder.yield(AnalyzerInput(buffer: converted))                                            // line 80
      }
  }
  ```
- Lines 78–80 read `self.format` and `self.inputBuilder` — MainActor-isolated stored properties — from inside a closure that AVAudioEngine invokes on the realtime tap queue.
- Project build settings (`project.yml` lines 58–66; mirrored in `project.pbxproj`): `SWIFT_VERSION = 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`, **`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`**. Under default-MainActor isolation, the unannotated tap closure is inferred `@MainActor`. The AVFAudio tap block is imported as a non-isolated ObjC block, so no compile-time error is raised; the mismatch is caught only by the runtime check — which is exactly the frame sequence in the crash log.
- `BufferConverter.shared.convert` itself is nonisolated (fine), but the `try?` is irrelevant to the trap: the trap fires on the *entry* isolation check of the closure (and on the isolated property accesses within it), before any conversion work matters.

Why it compiled: the closure's isolation is inferred from its enclosing context (MainActor), and the parameter type (`AVAudioNodeTapBlock`) carries no isolation, so no diagnostic is emitted. The failure mode is entirely runtime.

Why it crashed on the *first* buffer: the check is unconditional on every invocation of the tap.

## 3. Fix plan (code-level; NOT applied — audit only)

Ordered by preference. All keep the public `Dictation` interface unchanged.

**Fix A (recommended) — hoist the tap body into a nonisolated helper; capture only Sendable values.**

In `SpeechAnalyzerDictation.swift`, replace lines 75–82 with a pattern like:

```swift
// nonisolated helper — NOT actor-isolated, safe on the realtime tap queue
private nonisolated func installTap(on node: AVAudioInputNode,
                                    format: AVAudioFormat?,          // analyzer format (Sendable? AVAudioFormat is a class — see note)
                                    builder: AsyncStream<AnalyzerInput>.Continuation) throws {
    let converter = BufferConverter()   // instance, not .shared (see §5)
    node.installTap(onBus: 0, bufferSize: 4096, format: node.outputFormat(forBus: 0)) { buffer, _ in
        guard let format else { return }
        if let converted = try? converter.convert(buffer, to: format) {
            builder.yield(AnalyzerInput(buffer: converted))
        }
    }
}
```
Called from `startMic()` as `installTap(on: inputNode, format: self.format, builder: builder)`.
Notes:
- The tap closure formed inside a `nonisolated` function is nonisolated → no dynamic isolation check → no trap.
- `AsyncStream<AnalyzerInput>.Continuation` is `Sendable` (Element `AnalyzerInput` is `Sendable` per the iOS 27 SDK swiftinterface). `AVAudioFormat` is a reference type; in practice it is immutable after creation and safe to read concurrently, but to be strictly correct make the capture explicit and treat it as read-only, or pass the converter a pre-built `AVAudioConverter` instead of the format.
- Capture nothing MainActor-isolated. `self` must not appear in the closure.

**Fix B (minimal diff) — make the closure explicitly nonisolated by construction.**
Extract the tap handler into a separate `nonisolated final class AudioTapPump: @unchecked Sendable` holding `format`, `continuation`, and a `BufferConverter` instance; install `pump.handle(buffer:time:)` as the block. Same effect, slightly more boilerplate, easier to unit-test.

**Fix C (not sufficient alone) — annotate the closure `@Sendable`.**
Does not reliably remove the inferred MainActor isolation of the closure body under `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`; do not rely on it. Listed only to preempt the suggestion.

**Required accompanying changes (all small):**

1. `BufferConverter` (`BufferConverter.swift`): delete the `static let shared` singleton (lines 5, and its use at `SpeechAnalyzerDictation.swift:79`). Give each tap its own instance. The class has unsynchronized mutable state (`converter`, `sourceFormat`); sharing it across taps/sessions is a data race waiting to happen. Add `final` (already present) and treat instances as single-tap-thread confined.
2. `SFSpeechDictation.swift:51-53` — **same latent bug.** The tap closure captures `request` and is formed in a `@MainActor` context; on iOS 26+ this path is unreachable (deployment target 26.0, and `VoiceInputBar` picks `SpeechAnalyzerDictation`), but if the fallback is ever used on an older OS it will trap identically. Apply the same nonisolated-pump pattern (capture only `request`, which is fine — the problem is closure isolation, not the capture).
3. `installTap(onBus:bufferSize:format:)` is deprecated in iOS 27 in favor of `installTap(onBus:bufferSize:format:error:)` (`AVAudioNode.h`, `API_DEPRECATED_WITH_REPLACEMENT(... ios(8.0, 27.0))`). Migrate while touching the call site; the throwing variant also surfaces tap-install failure instead of silently succeeding.
4. Consider building the tap closure so it never captures `self` at all; `[weak self]` is currently used only to read `format`/`inputBuilder`, both of which can be captured by value before `installTap` is called.
5. After fixing, verify on device: tap mic, confirm audio flows (transcript updates), and confirm no `dispatch_assert_queue` trap in Console. Also verify with a **Release** build — do not assume the isolation check is debug-only; treat it as always-on.

**Not the fix:** changing `SWIFT_DEFAULT_ACTOR_ISOLATION` back to `nonisolated` would silence this class of bug project-wide by opting out of the safety net — wrong direction. The bug is one closure, not the isolation policy.

## 4. Ranked hypotheses

| # | Hypothesis | Verdict | Evidence |
|---|---|---|---|
| 1 | **MainActor-isolated tap closure invoked on CoreAudio realtime queue → dynamic isolation check traps (SIGTRAP/EXC_BREAKPOINT)** | **CONFIRMED — root cause** | Crash log faulting thread `RealtimeMessenger.mServiceQueue`; frames `closure #1 in SpeechAnalyzerDictation.startMic()` → `swift_task_isCurrentExecutorWithFlagsImpl` → `dispatch_assert_queue` → `_dispatch_assert_queue_fail` → `brk 1`; ESR `(Breakpoint) brk 1`; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` in `project.yml:64`; closure captures MainActor state at `SpeechAnalyzerDictation.swift:78-80`. |
| 2 | Jetsam (memory kill) — 9B model + SpeechAnalyzer assets exhaust memory | **Ruled out as cause of this crash** (real risk, see §5) | `MLXChat-…134145.ips` is EXC_BREAKPOINT, not per-process-limit/jetsam; the 13:35 jetsam event lists `largestProcess: News` and MLXChat survived it (crashed 6.5 min later). `MLXChat.diskwrites_resource` (4.3 GB / 19 min) matches the model download, not a leak. |
| 3 | Buffer format mismatch in `BufferConverter` (converter nil, wrong format) → exception/crash | **Ruled out for this crash** | A conversion failure throws and is swallowed by `try?` at line 79; it cannot produce SIGTRAP in `dispatch_assert_queue`. (Format handling is still fragile — §5.) |
| 4 | AVAudioSession category conflict (`.record` + `.measurement` vs playback) | **Not the crash cause; real defect** | Session config at `SpeechAnalyzerDictation.swift:71-73`; nothing in the crash log implicates audio session routing; `.record` blocks any simultaneous playback and `.measurement` disables AGC/EQ — wrong mode for dictation UX but not fatal. |
| 5 | Force-unwrap / nil crash elsewhere (`VoiceInputButton`, `ComposerView`, `ChatViewModel`) | **Ruled out** | Faulting frame is unambiguously the tap closure; no force-unwraps on the voice path; `ChatViewModel`/`ComposerView` contain none. |
| 6 | Actor reentrancy / `AsyncStream` misuse causing corruption | **Not implicated** | No evidence in log; `AsyncStream` usage is legal; reentrancy would not produce `dispatch_assert_queue_fail`. |
| 7 | `SpeechAnalyzer` API misuse (wrong format to analyzer, missing `bestAvailableAudioFormat`) | **Partially verified OK** | `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)` exists in the iOS 27 SDK (`Speech.swiftinterface` line 254) and is used correctly (`SpeechAnalyzerDictation.swift:36`). Analyzer-side misuse would throw or silently produce no results, not trap in the tap. |
| 8 | Missing `@MainActor` somewhere else / `SFSpeechDictation` latent instance of same bug | **Confirmed latent** | `SFSpeechDictation.swift:51-53` — same pattern; unreachable today (iOS 26+ target always selects `SpeechAnalyzerDictation`), but must be fixed with the same change. |

## 5. Secondary risks noticed (not the crash, ranked by severity)

1. **`BufferConverter.shared` is a mutable singleton touched from the realtime audio thread** (`BufferConverter.swift:5-18`). Unsynchronized `converter`/`sourceFormat` mutation; data race the moment two taps exist (e.g., dictation + a future meter). Make per-tap instances. Also `AVAudioConverter` is not thread-safe and is stateful — another reason not to share it.
2. **Silent failure when `bestAvailableAudioFormat` returns nil** (`SpeechAnalyzerDictation.swift:36, 78`): `format` stays nil, the tap closure's `guard` fails forever, user sees a mic that records nothing, no error surfaced. Should throw/alert at start time if nil.
3. **Jetsam headroom is thin.** 9B MLX model resident (~7 GB) + on-device speech models + `.increased-memory-limit` entitlement (present in `MLXChat.entitlements` — good). The 13:35 jetsam event shows the system already under pressure. Consider: `os_proc_available_memory()` gate before starting dictation (MemoryGovernor already samples it — wire it to refuse/warn), and confirm `MemoryGovernor.handleWarning` (`MemoryGovernor.swift:45-53`) is actually started at app launch (it is only wired if `start()` is called — verify at the call site; I did not find a call in the files reviewed).
4. **`.record` + `.measurement` session** (`SpeechAnalyzerDictation.swift:72`): blocks playback while dictating and disables voice processing. Prefer `.playAndRecord` + `.default` (or `.voiceChat`/`.measurement` deliberately) and restore/deactivate the session in `stop()` — currently `stop()` (lines 56-68) never calls `setActive(false)`, leaving the mic session hot and battery draining.
5. **Tap never removed on `start()` failure path**: if `audioEngine.start()` throws (line 84) after `installTap` (line 77), the tap remains installed; a retry double-installs → `installTap` throws/ traps on iOS 27 (`Only one tap may be installed on any bus`). Wrap in do/catch and remove the tap on failure.
6. **`stop()` ordering**: `audioEngine.stop()` then `removeTap` — correct order, but `resultsTask?.cancel()` before `analyzer.finalizeAndFinishThroughEndOfInput()` races the results loop; benign today (loop just exits), worth a comment. Also `inputBuilder?.finish()` then `finalize…` is correct per SDK contract.
7. **`VoiceInputBar.swift:66-71`** polls `impl.transcript` every 150 ms instead of observing the `ObservableObject`/`@Published` directly — works, wasteful, and can drop intermediate volatile results. Prefer a subscription or `@Published` forwarding.
8. **`SFSpeechDictation` tap** — same isolation bug as the primary crash (see §4, #8). Also `SFSpeechRecognizer` path has no `isAvailable` check.
9. **`BufferConverter` resampling math**: `capacity = frameLength * ratio + 1024` is fine for integer rates; `AVAudioConverter` with `.noDataNow` terminates correctly, but `.haveData`/`.noDataNow` handling ignores `.endOfStream` and never checks `output.frameLength` — a converter that produces 0 frames yields an empty `AnalyzerInput`, which the analyzer tolerates but which wastes a yield. Minor.
10. **`AnalyzerInput` without timestamps**: `AnalyzerInput(buffer:)` without `bufferStartTime` loses time indexing; fine for dictation, note it if word-timing is ever needed.
11. **Deprecated API**: `installTap(onBus:bufferSize:format:)` deprecated in iOS 27 → use `installTap(onBus:bufferSize:format:error:)` (see §3.3).
12. **`MemoryGovernor` is never observed for dictation specifically** — no coupling between memory pressure and active recording; acceptable, but worth a note for the 9B-model + speech-model combination.
13. `ComposerView.swift` and `ChatViewModel.swift`: no voice-path issues found. `ComposerView` correctly hosts `VoiceInputButton`; `ChatViewModel` is `@MainActor`-clean.

## 6. Info.plist / entitlements / SDK verification

- `NSMicrophoneUsageDescription` present; `NSSpeechRecognitionUsageDescription` present (unnecessary for SpeechAnalyzer path — no speech-recognition permission is requested — but harmless and required for the SFSpeech fallback).
- `UIBackgroundModes`: `audio`, `fetch` — audio background mode present; fine.
- Entitlements: `com.apple.developer.kernel.increased-memory-limit` + `extended-virtual-addressing` — appropriate for the 9B model. No mic/speech entitlement needed (runtime permission only).
- Deployment target 26.0; `SpeechAnalyzer` APIs used are `@available(anyAppleOS 26, *)` — OK.
- SDK check (`iPhoneOS27.2.sdk/.../Speech.swiftinterface`): `SpeechAnalyzer.start(inputSequence:)`, `finalizeAndFinishThroughEndOfInput()`, `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)` (line 254), `AnalyzerInput: Sendable`, `AnalyzerInputConverter` (line 518) all present and used correctly modulo the isolation bug. Note `AnalyzerInputConverter` exists as Apple's sanctioned converter — preferable to the hand-rolled `BufferConverter` long-term.
- `AVFAudio.framework/Headers/AVAudioNode.h`: tap block is a plain ObjC block invoked on a realtime queue; iOS 27 adds throwing `installTap…error:`.
- Crash occurred on a **Debug** build (`MLXChat.debug.dylib` in the image list); do not assume Release elides the isolation trap — treat as always-on.

## 7. Reproduction & verification plan (for the fix)

1. Build Debug to device; launch; wait for model load; tap mic; speak; confirm transcript appears and no crash; repeat 10×.
2. Check Console for `dispatch_assert_queue` / `SpeechAnalyzerDictation` — must be absent.
3. Repeat with a **Release** build.
4. Toggle airplane/low-memory (simulate via `memorystatus` pressure if available) — confirm no jetsam regression; watch `os_proc_available_memory()` during dictation with the 9B model resident.
5. Regression: stop dictation mid-stream; start/stop repeatedly; confirm no tap double-install.

## 8. What was NOT done

- No source files modified (audit only, per instructions).
- No rebuild/run performed; findings are from the crash log, SDK interfaces, and code reading.
- The 13:35 jetsam event was not root-caused further (not the crash; noted as risk).
- `SFSpeechDictation` path not executed (requires iOS < 26); analysis is static.

## Appendix — crash log provenance

- `/tmp/mlxchat-crashlogs/MLXChat-2026-11-28-134145.ips` (the crash; copied 2026-11-28 13:49)
- `/tmp/mlxchat-crashlogs/JetsamEvent-2026-11-28-133521.ips`
- `/tmp/mlxchat-crashlogs/MLXChat.diskwrites_resource-2026-11-28-133638.ips`
- `/tmp/mlxchat-crashlogs/Retired/` (older, unrelated)
- Device query: `xcrun devicectl device copy from --device 00008132-001C383636B9001C --domain-type systemCrashLogs`
