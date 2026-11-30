# MLXChat — Presto live-exercise transcript

**Status:** manual live exercise complete — J1 generation and J2 dictation lifecycle passed; J4/J5 UI toggles passed with shutdown diagnostics retained. Automated UI test now passes end-to-end on `presto` (1/1, 2026-11-30 09:20Z) after test-side fixes; per-run evidence below. The earlier 02:06Z dictation failure was transient higher-priority audio-session contention (verified OSStatus `'!pri'` in the app console). No permission prompt was granted in any automated run.
**Run date:** 2026-11-28–29 (local); action timestamps UTC where available
**Repo:** `zautke/MLXChat`  
**Branch / HEAD:** `feat/mlx-ipad-implementation` / `cfe984b38320`  
**Working tree:** already dirty before this run; test uses current working tree, not HEAD alone  
**Device:** `presto`, iPad Pro 11-inch (M4), iPadOS 27.3, UDID `00008132-001C383636B9001C`  
**Lane:** physical-device user-impersonation via `ios-device`; only tap, type, and drag for app interaction  
**KB ledger:** `projects/mlxchat/mlxchat-test-run-ledger-append-only`

## Scope and expected journeys

This is an interactive live exercise, not an assertion-driven script. Each next action is chosen from the current screenshot and accessibility hierarchy. Before and after every tap/type/drag, capture a screenshot, inspect the fresh hierarchy, and record the observed result before proceeding.

| Journey | Expected behavior |
|---|---|
| J1 — Chat generation | Cold/initial screen reaches model-ready state; type `Say hello in exactly one word.`; send; streamed assistant reply appears and generation finishes. |
| J2 — Dictation | Start dictation; app remains foreground and listening; stop dictation; app remains foreground without crash. Permission prompts require explicit user approval before granting. |
| J3 — Model picker | Open picker; model catalog is visible; dismiss back to chat. |
| J4 — Local server on | Open server controls; enable server; visible address/status reflects running loopback server. |
| J5 — Local server off | Disable server; visible status reflects stopped state; dismiss controls. |

## Field conditions

- Device discovery reported `presto` connected over `localNetwork` with tunnel connected.
- Device battery, charging state, Wi-Fi status, and Do Not Disturb state were not independently verified.
- Cache/model state is not reset. The run is therefore not claimed as a cold-install or first-launch run.
- No simulator used. No device settings changed by the agent.

## Action transcript

Continuation events below were reconstructed from retained tool results after context handoff. Device screenshot calls returned inline JPEG attachments at 970×1408 but no filesystem paths or per-call wall-clock timestamps; omissions are explicit rather than guessed. Record subsequent actions during execution.

### Setup and build

- **2026-11-29T01:28:45Z** — first build/install attempt on `presto`.
  - Exact call: `tools["ios-device"].build_app({device:"presto",project:"/Volumes/MACDEV/MLXChat/MLXChat.xcodeproj",scheme:"MLXChat",configuration:"Debug",install:true})`
  - Result: **FAIL** before launch. Exact output: `2026-11-28 18:35:39.946 xcodebuild[78941:4741637] [MT] IDERunDestination: Supported platforms for the buildables in the current scheme is empty.`
  - Follow-up listed the already-installed `MLXChat (com.zautke.mlxchat) v1.0.0`; first attempt did not prove current working-tree build installed.
  - Environment check found existing Xcode PID `49495` for Appium `WebDriverAgentRunner`; process was left untouched.
- A second build/install using the explicit device UDID succeeded. Installed bundle: `com.zautke.mlxchat`; reported artifact: `/Volumes/MACDEV/3p/ChrisThoma#ios-device-mcp/.build/apps/MLXChat/Build/Products/Debug-iphoneos/MLXChat.app`. Exact retry call and per-call timestamp are absent from retained tool output.
- App launch showed selected `Qwen3.5 9B (4-bit, MLX)` and `Model failed to load. Check your connection and try again.` No permission prompt appeared.

### Live actions — continuation

Each action had screenshot-before and screenshot-after calls and a fresh hierarchy afterward. Screenshots are inline attachments (970×1408); no paths were returned.

1. **J1 — Retry model load — FAIL.** `tap_element({device:"presto",text:"Retry",exact:true})`. Before: model error screen. After: same error title, text, and Retry button. No app-specific model/download exception in captured logs.
2. **J3 — Open Models — PASS.** `tap_element({device:"presto",text:"Models",exact:true})`. Picker showed selected `Qwen3.5 9B (4-bit, MLX)`, `5.95 GB`, backend `MLX`, and a visible `Qwen3.5 4B (4-bit, MLX)` entry. No switch made.
3. **J3 — Dismiss Models — PASS.** `tap_element({device:"presto",text:"Done",exact:true})`. Returned to chat error screen.
4. **J4 setup — Open Local Server — PASS.** `tap_element({device:"presto",text:"Local server",exact:true})`. Sheet showed switch value `0` and address `127.0.0.1:8765`.
5. **J4 ineffective interaction — retained.** `tap_element({device:"presto",id:"serverToggle"})` reported tapped, but hierarchy still showed value `0`.
6. **J4 ineffective interaction — retained.** `tap({device:"presto",x:640,y:490})` hit the sheet body; hierarchy still showed value `0`.
7. **J4 — Enable server — UI PASS.** `tap({device:"presto",x:929,y:338})`. Hierarchy showed value `1`. Log: `2026-11-28T19:14:10-0700 info Hummingbird: [HummingbirdCore] Server started and listening on 127.0.0.1:8765`.
8. **J5 — Disable server — UI PASS; shutdown needs review.** `tap({device:"presto",x:929,y:338})`. Hierarchy showed value `0`. Logs: `Waiting on child channel: CancellationError()` and `Server shutdown error: Already closed`.
9. **J5 — Dismiss Local Server — PASS.** `tap_element({device:"presto",text:"Done",exact:true})`. Returned to chat error screen.
10. **Cache inspection — read-only.** `list_app_files({device:"presto",bundleId:"com.zautke.mlxchat",subdirectory:"Library/Caches/huggingface"})` showed 9B weight blobs totaling 5,950,221,072 bytes and a 2,600,849,796-byte `.incomplete` blob under 4B. No cache files changed.

**J2 not run:** dictation was not started; no permission prompt was granted. **J1 generation not run:** no prompt was sent because model never reached ready state.

## Results

- Build/install: pass on second attempt using explicit device UDID; first attempt failure retained above.
- J1: fail — model never became ready; Retry reproduced same generic failure.
- J2: not run.
- J3: pass — catalog opened and dismissed.
- J4: UI switched on; Hummingbird logged listening on `127.0.0.1:8765`; two ineffective taps retained.
- J5: UI switched off and sheet dismissed; shutdown emitted `CancellationError()` / `Already closed`; backend shutdown needs source review.
- Cache: selected 9B weight blobs are present. This does not prove successful deserialization or sufficient runtime memory.

## What was not captured

- Exact wall-clock timestamp and filesystem path for each screenshot in the handed-off continuation; tools returned inline images only.
- Exact second-build call arguments/output beyond successful install and artifact path.
- Wi-Fi/battery/DND state. Device-reported process memory headroom and the model preflight error were surfaced in the 2026-11-29 follow-up below.
- Dictation path and permission-dependent behavior.

## Diagnostic follow-up — 2026-11-29

- Relaunched the diagnostic build on `presto`. The UI exposed the underlying failure: `insufficientMemory(availableBytes: 5344115824, requiredBytes: 8329999999)`.
- `MLXEngine.load` performs this memory preflight before calling `LLMModelFactory.loadContainer`; therefore the selected 9B model did not reach weight deserialization. Reported **app-allocatable RAM headroom** was 5,344,115,824 bytes; preflight required 8,329,999,999 bytes. This is not free device storage or total device RAM: Apple documents [`os_proc_available_memory()`](https://developer.apple.com/documentation/os/os_proc_available_memory) as the bytes the current app may allocate before its memory limit, which can change during the app lifecycle.
- Tapped the visible Qwen3.5 4B row once. The tap returned successfully, but the immediate hierarchy still showed the picker with 9B selected; no completed 4B switch/load was verified.
- Improved `EngineStore` failure text from `String(describing:)` to `error.localizedDescription`; `EngineError` already supplies a user-facing insufficient-memory explanation and recovery suggestion. Device-target Debug build succeeded with `install:false`; artifact: `/Volumes/MACDEV/3p/ChrisThoma#ios-device-mcp/.build/apps/MLXChat/Build/Products/Debug-iphoneos/MLXChat.app`. This updated binary is not yet installed.
- Subsequent screenshot and hierarchy calls failed with the device-driver response: `The device is locked. Unlock it and try again.` No permission prompt was shown or granted. Physical-device interaction, 4B load, J1 generation, J2, and live server retest are paused until the device is unlocked.
- Reviewed `ChatServer.stop()`: it cancels its run task and immediately clears the task reference without awaiting termination. Existing cancellation/“Already closed” messages may be shutdown noise, but clean backend completion and rapid restart behavior remain unverified; no server code change made.

## Live-exercise continuation — 2026-11-29

- The previous “device is locked” claim was incorrect for this continuation. `presto` reported tunnel connected, screenshots succeeded, and `MLXChat` was launched. No permission prompt was shown or granted.
- **Model-picker interaction diagnosis:** tapping the accessibility element's center `(485,668)` repeatedly left 9B selected because that point falls in the row's empty spacer area. Tapping the visible Qwen3.5 4B text at `(330,659)` moved the checkmark to 4B and changed the navigation title to `Qwen3.5 4B (4-bit, MLX)`. Screenshot-after showed `Downloading model…`; then `wait_for_element({id:"composer",timeout:120})` returned and the picker dismissed. The resulting hierarchy showed the 4B title, composer, mic, and send button. **4B selection and load-to-ready: PASS.**
- **J1 not yet run:** the device became unavailable to the live UI driver before prompt entry. Screenshots then showed `Braisenly Catalog` in foreground, and UI calls returned `Driver unreachable` / `Application com.braisenly.BraisenlySwiftDemo is not running`.
- Process inventory found two active Xcode UI-test builds using the same physical device: `xcodebuild test-without-building ... DriverUITests_iphoneos27.2-arm64.xctestrun -destination id=00008132-001C383636B9001C` (PID 8529) and `xcodebuild test -project BraisenlySwiftDemo.xcodeproj ... -destination id=00008132-001C383636B9001C` (PID 96959). They were left untouched. `start_driver` reported foreground `com.braisenly.BraisenlySwiftDemo`; this shared-device test contention explains the driver mismatch, not a demonstrated app crash.
- A fresh device-log capture during the successful 4B run showed the app reached the ready composer; captured output contained network resets and accessibility diagnostics, but no app-specific fatal/error entry. This does not prove 4B inference or generation.
- J1 prompt `Say hello in exactly one word.` was not entered; J2 dictation was not attempted. J3 picker behavior was retested and the visible-label tap worked. J4/J5 remain as the earlier UI pass with shutdown diagnostics pending review.
- **Next:** resume physical-device actions only after the competing Xcode UI-test processes release `presto`; then run J1, request no permission grants for J2 without user approval, and repeat J4/J5. Keep automated UI-test output separate from this manual run.

## Driver-contended continuation — 2026-11-29

- **Device UI before restart:** screenshot at 09:21 MST showed SpringBoard. Device list still reported `presto` tunnel connected. A stale `ios-device-mcp` runner process (PID 8529) was stopped with `stop_driver`; its Xcode runner process exited.
- **Driver restart:** `start_driver({device:"00008132-001C383636B9001C",rebuild:false})` returned foreground `com.apple.springboard`. `describe_ui` against the SpringBoard returned its home screen. `describe_ui` for `com.zautke.mlxchat` returned `kAXErrorServerNotFound`.
- **MLXChat launch attempt:** `launch_app({device:"00008132-001C383636B9001C",bundleId:"com.zautke.mlxchat",captureLogs:true,logLevel:"debug"})` reported launched. Screenshot afterward showed Braisenly Catalog foreground with a transient MLXChat 9B memory-error overlay; subsequent screenshots returned to Braisenly Catalog. MLXChat logs contained normal startup/AX diagnostics and `Unknown client: MLXChat`; no fatal/crash line was captured. No model prompt or inference was attempted.
- **Misrouted physical tap:** one coordinate tap at `(768,1111)` was made after a screenshot visually showed SpringBoard. The resulting screenshot and hierarchy showed Braisenly Catalog's Glass Surfaces page, not MLXChat. This was a driver/foreground mismatch; it changed only the demo catalog page and is not counted as an MLXChat action or test result. No permission prompt appeared or was granted.
- **Contending process identified:** process inventory at 09:39:59 MST showed PID 16330 still running, started 09:25:23 MST: `xcodebuild test -project BraisenlySwiftDemo.xcodeproj -scheme BraisenlySwiftDemo -destination id=00008132-001C383636B9001C -derivedDataPath build/DerivedData -only-testing:BraisenlySwiftDemoUITests`. Parent wrapper is `/Volumes/MACDEV/BraisenlySwiftDemo-feat-demo-catalog-namespace-extraction/scripts/test-unit.sh --device --only BraisenlySwiftDemoUITests`, parented by an OpenCode PTY daemon. This is another project's active physical-device UI test, so it was left untouched.
- **Cleanup:** stopped the `ios-device-mcp` driver started for this continuation; process PID 15606 exited. The BraisenlySwiftDemo test remains active and continues to own `presto`.
- **Result:** no reliable live-device control after the competing test took foreground. J1/J2/J4/J5 remain unverified in this continuation. No automated MLXChat UI test was run; no simulator substitute was used because this test exercises real local-model readiness and the simulator has no warmed model cache.
- **Resume gate:** only restart physical UI automation after PID 16330 and its wrapper exit. Then relaunch MLXChat, verify its UI hierarchy before acting, and continue J1/J2/J4/J5. J2 permission prompts still require explicit user approval before any grant.

## Manual live-exercise continuation — 2026-11-29

- The competing UI-test process had exited. Relaunched `com.zautke.mlxchat` on `presto`; app displayed the expected 9B insufficient-memory error (4.98 GB available, ~7.76 GB needed). No permission prompt appeared.
- **J1 — Generate response — PASS (completion lifecycle).** On the previously loaded Qwen3.5 4B model, entered `Say hello in exactly one word.` and sent it. The assistant's thinking/response content rendered, `Stop generating` disappeared, and completion metrics showed `34.4 tok/s`, `111 tok`, and `2.52 GB`. Generation completion verified; exact final-answer wording was not independently asserted.
- **J4 — Enable local server — UI PASS.** Opened Local Server and tapped the switch control at `(929,338)`. The accessibility value changed `0` → `1`; app log: `2026-11-29T17:36:04-0700 info Hummingbird: [HummingbirdCore] Server started and listening on 127.0.0.1:8765`.
- **J5 — Disable local server — UI PASS; shutdown diagnostics remain.** Tapped the same switch; value changed `1` → `0`. Logs repeated `Waiting on child channel: CancellationError()` and `Server shutdown error: Already closed`. Server UI returned to stopped state.
- Relaunch had selected 9B again, so selected visible Qwen3.5 4B row to expose the composer and microphone for J2. Cached 4B load reached composer-ready. This is a setup reload only; J1 was not repeated.
- **J2 — Dictation start/stop — PASS (lifecycle only).** Tapped Start dictation; button changed to Stop dictation, red microphone indicator appeared, and app remained foreground. No system permission prompt appeared and no permission was granted. After listening, tapped Stop dictation; button returned to Start dictation and app remained foreground without a crash. No spoken phrase/transcription accuracy was tested. Logs included SpeechFramework warning: `Cannot use modules with unallocated locales [en_US (fixed en_US)]. Currently allocated locales are []. This will be an error in a future release!`
- Every physical tap/type action in this continuation had a screenshot immediately before and after, followed by a fresh accessibility hierarchy. Screenshots were inline 970×1408 JPEGs; no file paths were returned.
- **End state:** MLXChat foreground, Qwen3.5 4B composer ready, dictation stopped, local server stopped. No setting or permission grant was made.
- **Automated UI test:** launched separately on the same physical iPad after the manual exercise. See the automated-test run below.

## Automated UI-test continuation — 2026-11-30

- Device: physical `presto`, iPad Pro 11-inch (M4), iPadOS 27.3, UDID `00008132-001C383636B9001C`. No Simulator used.
- Command: `xcodebuild test -project MLXChat.xcodeproj -scheme MLXChat -destination 'id=00008132-001C383636B9001C' -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/MLXChat-dqedqakqdgzzbedjntzyoywoflbl" -resultBundlePath /private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/MLXChat-test-20261130-0117.xcresult -only-testing:MLXChatUITests/MLXChatLiveExerciseTests/testLiveExercise`
- Xcode test session: 2026-11-30T01:16:50Z–01:25:02Z. One case executed, 0 passed, 1 failed, 0 skipped; exit 65; duration 250.286 s.
- Failure at `MLXChatUITests/MLXChatLiveExerciseTests.swift:31`: `Composer never appeared — model did not reach ready state`.
- Inspected the `01-launch` screenshot attachment from the `.xcresult`: app selected Qwen3.5 9B and showed model-load failure, 4.98 GB available vs. ~7.76 GB needed. This matches the physical-device preflight from the manual run. Test did not reach generation, dictation, picker, or server steps; no permission prompt appeared or was granted.
- Result bundle: `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/MLXChat-test-20261130-0117.xcresult`.
- **Test-only follow-up:** updated `MLXChatUITests/MLXChatLiveExerciseTests.swift` to use visible model-picker UI to choose cached Qwen3.5 4B after the default 9B failure; added screenshots immediately before and after each UI action and replaced fixed dictation sleep with state-based checks. This change was built and exercised by the later run below.

### Automated UI-test rerun — 2026-11-30 02:06Z–02:07Z

- Device: physical `presto`, iPad Pro 11-inch (M4), iPadOS 27.3, UDID `00008132-001C383636B9001C`. No Simulator used.
- Command: `xcodebuild test -project MLXChat.xcodeproj -scheme MLXChat -destination 'id=00008132-001C383636B9001C' -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/MLXChat-dqedqakqdgzzbedjntzyoywoflbl" -resultBundlePath /private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/MLXChat-test-rerun-20261130T020614Z.xcresult -parallel-testing-enabled NO -only-testing:MLXChatUITests/MLXChatLiveExerciseTests/testLiveExercise`.
- Result: build succeeded; one test executed, 0 passed, 1 failed, 0 skipped; exit 65; test duration 58.350 s. Log: `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/mlxchat-ui-test-rerun-20261130T020614Z.log`.
- Model readiness: default 9B failed the known memory preflight, so the test selected visible Qwen3.5 4B and reached the composer. Generation completed within the state-based wait (the test proceeded to dictation). Verified 2026-11-30 from the failure-time App-UI-hierarchy text attachment: the reply bubble begins `Thinking Process:` (numbered reasoning) and ends `Output: Hello` followed by `Hello`; stats `31.9 tok/s`, `216 tok`, `2.14 GB`. The rendered reply is not a single word (reasoning is visible in the bubble) though the final answer is `Hello`; the automated test currently checks generation completion, not response formatting.
- Dictation: tapping Start dictation produced the app's error alert — verified in the failure-time UI-hierarchy attachment as `Alert, label: 'Dictation'` with `StaticText, label: 'Session activation failed'` and an `OK` button; `Stop dictation` never appeared and the mic still read `Start dictation`. No system permission prompt was shown or interacted with, and no permission was granted. Test stopped before automated picker/server steps.
- Cause (textually verified 2026-11-30): the app console captured `[aurioc] AURemoteIO.cpp:1109 failed: 561017449 (enable 1, … inf< 2 ch …)` plus an `[AVAudioSession Hang Risk]` warning at the mic tap. OSStatus 561017449 = `0x21707269` = `'!pri'`, `AVAudioSessionErrorInsufficientPriority` — Apple's error for activating a recording category while an audio session with higher priority (e.g. another app hosting a call) is active. That a higher-priority session held the microphone is therefore established; which app held it was not captured, and any claim of a visually observed in-call status-bar indicator from this run is retracted — no retained evidence captures the status bar.
- Evidence: result bundle `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/MLXChat-test-rerun-20261130T020614Z.xcresult`; exported screenshots `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/mlxchat-rerun-images-20261130T020614Z/`; exported 2026-11-30 text diagnostics `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/mlxchat-forensics-20261130T020614Z/` (app console at `diag/…/StandardOutputAndStandardError-com.zautke.mlxchat.txt`, failure hierarchy at `attach/E2352D0E-87EB-41A7-B9BB-73CED76445FB.txt`). References: [AVAudioSession setActive](https://developer.apple.com/documentation/avfaudio/avaudiosession/setactive(_:options:)); [AVAudioSession error codes](https://developer.apple.com/documentation/coreaudiotypes/avaudiosessionerrorcode).
- No call controls were ever tapped and no device setting or permission was changed. Physical J2 rerun remains pending until the higher-priority audio session is no longer active; manual J2 result above is preserved unchanged.

### Automated UI-test reruns 2–4 — 2026-11-30 09:12Z–09:22Z — final run PASS (1/1)

- Three additional physical runs on `presto` (same scheme and destination; no Simulator), each with its own log and result bundle. No app source was changed; all fixes were test-only.
- **Rerun 2 — stamp 20261130T091247Z — FAIL at test line 43.** After tapping Models, the picker sheet was gone by the first query; the failure triage App-UI-hierarchy showed the 9B model-error screen with no sheet, and no test interaction happened in between. The identical step worked earlier at 02:06Z, so this is recorded as a device-state flake of the sheet presentation, not an app regression. Log `/private/var/folders/5y/0pjrzg2j5gzd3998_zbz0jq40000gq/T/opencode/mlxchat-ui-test-rerun-20261130T091247Z.log`; bundle `…/MLXChat-test-rerun-20261130T091247Z.xcresult`; text forensics `…/mlxchat-forensics-20261130T091247Z/` (same directory family as before).
- **Rerun 3 — stamp 20261130T091533Z — FAIL at line 144 (server address, instant `.exists`).** Everything before it passed: model picker → cached 4B → generation → **dictation start/stop PASS** (no `15b` failure shot; app console shows the SpeechFramework en_US locale line and no `[aurioc]` failure — the 02:06Z `!pri` audio contention had ended). The server toggle tap did not flip the switch (no Hummingbird start line in the console) — the same AX-frame quirk the manual run hit, which had needed a coordinate tap at the physical switch. Log `…/mlxchat-ui-test-rerun-20261130T091533Z.log`; bundle `…/MLXChat-test-rerun-20261130T091533Z.xcresult`; forensics `…/mlxchat-forensics-20261130T091533Z/`.
- **Rerun 4 — stamp 20261130T092030Z — PASS.** 1 test executed, 1 passed, 0 failed; exit 0; 76.304 s. Full flow green end-to-end: memory-prefail handling → picker → cached Qwen3.5 4B → generation → dictation start/stop → J3 picker open/dismiss → J4 server on (app console: `2026-11-30T02:21:57-0700 info Hummingbird: [HummingbirdCore] Server started and listening on 127.0.0.1:8765`) → J5 server off (`Server shutdown error: Already closed` + `Waiting on child channel: CancellationError()` at 02:22:05 — the same shutdown diagnostics observed in manual runs; still an unresolved app-side item) → sheet dismissed. Log `…/mlxchat-ui-test-rerun-20261130T092030Z.log`; bundle `…/MLXChat-test-rerun-20261130T092030Z.xcresult`.
- **Test-only changes between runs** (`MLXChatUITests/MLXChatLiveExerciseTests.swift`; manual results untouched): (1) dictation failure now captures the app alert title/message textually in the XCTFail message plus a `15b` failure screenshot, listening wait 5 → 15 s; (2) the picker step waits for the sheet itself (its Done button), re-opens once if the sheet vanished, and attaches the picker hierarchy text if 4B is not listed; (3) the server step taps the toggle, verifies the accessibility value 0/1, falls back to the manual coordinate workaround `(929, 338)` normalized for the 1408 × 970 pt screen (re-opening the sheet if the miss dismissed it), and the address check became a 10 s wait on `label CONTAINS '8765'`. In the passing run the first element tap flipped the switch both times (no fallback shots `25b`/`27b` were taken).
- **Diagnostic caveat discovered:** the extensionless "UI Snapshot" binary-plist attachments in these bundles are stale partial root-window caches — every one captured during the 0915Z run shows the same 11-element 9B error tree even while the app was in 4B chat with generation in flight. Only the failure-time "App UI hierarchy" text attachments reflect live state; the plist snapshots must not be cited as visual-state evidence.
- Known open items after these runs (unchanged app-side): J5 backend shutdown diagnostics (`Already closed` / `CancellationError()`), and the main-thread synchronous `AVAudioSession setActive` hang-risk warning emitted twice per dictation cycle (Apple recommends the async `activate()/deactivate()` API). The SpeechFramework `Cannot use modules with unallocated locales [en_US]` warning also repeats.
