# MLXChat iPad — Codebase Audit (02)

**Date:** 2026-11-28
**Scope:** `MLXChat/` (app), `Packages/MLXChatPackages/` (MLXChatCore, MLXChatEngineMLX, MLXChatEngineLlama, MLXChatServer, MLXChatRAG + tests), `project.yml`, entitlements, Info.plist, Package.swift pins, `Vendor/LocalLLMClient/VENDORED.md`, cross-checked against `docs/MLX-iPad-M4-Implementation-Manual-v2.md`. Mic/dictation crash is covered by another auditor and only touched where it intersects other code.
**Method:** full source read of all first-party Swift files; codemunch index (`zautke/MLXChat`, 1802 files); mlx-swift-lm 3.31.3 / hummingbird 2.29.0 / LocalLLMClient 0.5.0 sources inspected in `.build/checkouts` and `Vendor/`; docs cross-checked.

**Verification run (this machine, 2026-11-28):**
- `xcodebuild build -scheme MLXChatPackages-Package -destination 'platform=macOS'` — **passes**. Warnings: `MLX.GPU.clearCache()` / `set(cacheLimit:)` deprecated (`MLXEngine.swift:26,38,72`).
- `xcodebuild build -scheme MLXChat -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` — **passes** (same warnings only).
- `swift test` (MLXChatPackages) — **5/5 pass** (MLXChatCoreTests only).
- Simulator build is impossible by design: `EXCLUDED_ARCHS[sdk=iphonesimulator*] = arm64 x86_64` in `project.yml:67`.
- Package.resolved: mlx-swift 0.31.6, mlx-swift-lm **3.31.3**, swift-syntax 600.0.1, hummingbird 2.29.0, swift-transformers 1.4.0, swift-huggingface 1.0.1. Matches the documented pin rationale (Package.swift:18-22): 3.31.3 is the last line compatible with swift-syntax 600 (LocalLLMClient 0.5.0); TurboQuant / MLXFoundationModels unavailable until LocalLLMClient bumps. Pin is `.upToNextMinor(from: "3.31.3")` → stays on 3.31.x. Consistent; not a defect, but it does mean the app ships without TurboQuant KV cache and without mlx-swift-lm 3.33 fixes.
- Default catalog models (`Qwen3.5-9B-MLX-4bit`, `gemma-4-e4b-it-4bit`) **exist** on Hugging Face (checked 2026-11-28) and their `config.json` uses `model_type: qwen3_5` / `gemma4` with nested `text_config` and VLM architectures (`Qwen3_5ForConditionalGeneration` / `Gemma4ForConditionalGeneration`). mlx-swift-lm 3.31.3's `LLMModelFactory` registers `qwen3_5`, `qwen3_5_moe`, `qwen3_5_text`, `gemma4`, `gemma4_text`, and the LLM-side `Qwen35Model`/`Gemma4Model` `sanitize(weights:)` strip `vision_tower`/`audio_tower` weights and unwrap `text_config`, so the text-only load path is expected to work — but **this has not been run on-device**; treat first-launch load of the default model as unverified (see P2-12).

**Severity key:** P0 = crash/data-loss/security on a normal path · P1 = will bite real users / release blocker · P2 = should fix before release · P3 = polish.

---

## P0

None found in this scope. (The known mic-button crash is assigned to the other auditor.)

## P1

### P1-1. `EngineStore` has no single-flight on model load — duplicate multi-GB loads, stale-engine overwrite
**File:** `MLXChat/System/EngineStore.swift:32-80`
`ensureLoaded()` checks `loadState == .ready` then calls `load()`. Two concurrent callers (the `.task` in `ChatView` + an HTTP request hitting `/v1/chat/completions`, or `switchModel` racing an in-flight load) both enter `load()`. Both download/load concurrently — 2× a ~6 GB model in memory → jetsam on a 16 GB iPad. Worse: `load()` unconditionally assigns `self.engine = newEngine; self.loadState = .ready` at completion (lines 75-76) with no check that the descriptor is still the selected one or that this load is the latest — a slow load of model A completing after `switchModel(to: B)` **overwrites `engine` with A while the UI shows B selected**.
**Fix:** keep `private var loadingTask: Task<Void, Never>?`; `ensureLoaded`/`load` await the existing task if non-nil; tag each load with a generation counter and only commit `engine`/`loadState` if the tag is still current; `switchModel` cancels/invalidates the in-flight load before unloading.

### P1-2. Server requests trigger unbounded reload storms when the model fails to load
**File:** `MLXChat/System/EngineStore.swift:59-64`, `MLXChat/Chat/ChatViewModel.swift:65`
When load fails, `currentEngine()` falls back to a **fresh, never-loaded engine** so the server "never force-unwraps" — but `ensureLoaded()` is re-entered on *every* server request (loadState is `.failed`, not `.ready`, so it retries), i.e. every HTTP request can trigger a full multi-GB load attempt. The returned phantom engine then throws `modelNotLoaded` for the actual generation. Meanwhile the UI shows "Model is not ready." for a composer the user can still theoretically reach.
**Fix:** make `currentEngine()` throw (or return nil) when not ready; have the server map that to **503** with a JSON error body; do not auto-retry a failed load per request — require explicit user retry (existing Retry button) or backoff.

### P1-3. Embedded server is not OpenAI-compatible, despite the UI and manual promising it
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:24-129`; `MLXChat/Server/ServerControlView.swift:23`
- Non-streaming response is `{"content": "..."}` — not `{id, object:"chat.completion", created, model, choices:[{message:{role,content}, finish_reason}], usage}`.
- Streaming chunks are `{content, isFinal}` — missing `id`, `object:"chat.completion.chunk"`, `created`, `model`, `choices[].delta.content`, `finish_reason`. No `finish_reason: "stop"` chunk before `data: [DONE]`.
- `/v1/models` returns `{data:[{id, owned_by}]}` — missing `object:"list"` and per-model `object`/`created`.
- Request fields `temperature`, `top_p`, `max_tokens`, `stop`, `stream_options` are parsed nowhere and silently ignored (`GenerateOptions()` defaults are always used, `Server.swift:34`).
- Unknown `messages[].role` values are silently coerced to `.user` (`Server.swift:32`); empty `messages` is accepted and generates from an empty prompt.
- Manual §8 ("JSON matches the OpenAI schema (`choices[0].delta.content` for chunks)") is not implemented — the shipped shape matches neither the manual nor the OpenAI spec. The in-app curl example in `ServerControlView` therefore fails against any stock OpenAI client.
**Fix:** implement the OpenAI wire schema (or explicitly rename the feature "custom HTTP API" and fix the UI copy). Map request params → `GenerateOptions`. Reject empty messages with 400. Add `finish_reason` + `usage` (llama backend can't provide token counts — send `null`/omit, don't fabricate).

### P1-4. Server error paths: bare 500s and error text rendered as assistant output
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:49-55, 65-74`
`engine.respond` throws → Hummingbird converts non-`HTTPResponseError` to a bare **500 with empty body** (verified: `Application.swift:124` internalServerError; only `HTTPResponseError` gets a body). Mid-stream failure yields a chunk with `content: "error: ..."` which OpenAI clients will render as assistant text — silent corruption of the user-visible answer. Malformed JSON bodies do correctly get 400 (Hummingbird maps `DecodingError` → 400), so decode is fine; the failure is in the generation path.
**Fix:** wrap handler in do/catch → throw `HTTPError(.serviceUnavailable, message:)` / `.internalServerError` with a JSON error body (`{"error":{"message":...}}`); for SSE, emit a terminal `error` event or an `HTTPError` before streaming starts (fail fast before the 200 is committed — decide streaming vs. buffered before headers are sent).

### P1-5. Cancel-then-resend corrupts the conversation (shared `streamingText`)
**File:** `MLXChat/Chat/ChatViewModel.swift:51-61, 63-88`
`cancelGeneration()` appends `streamingText + " ▌"` to `messages` and clears `streamingText`, but the cancelled task is not awaited. If the user immediately sends a new message, the old task's next `for try await` iteration (it may be suspended inside `engine.stream`, which only observes cancellation at token boundaries) appends late tokens into the **new** generation's `streamingText`, and on loop exit both tasks append assistant messages — interleaved/duplicated assistant turns containing both generations' text. The `▌` marker is also persisted into `messages` and sent to the model as part of the assistant turn on subsequent prompts.
**Fix:** per-run generation token (e.g. `private var runID = 0`); capture it in the task; before every mutation check `runID == self.runID && !Task.isCancelled`; strip the `▌` sentinel (use a separate `streamingSuffix` render-time decoration instead of mutating content); await the cancelled task (or at least null its captures) before allowing a new run.

### P1-6. Client disconnect does not stop generation; GPU keeps burning for a dead request
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:38-59`
The `AsyncStream<ByteBuffer>` returned as the SSE body has **no `onTermination`**. The inner `Task` iterating `engine.stream(...)` keeps decoding to completion even after the HTTP client disconnects; tokens accumulate in the unbounded AsyncStream buffer. On MLX, `ModelContainer.perform` holds the model's serial mutex for the whole generation, so a disconnected 5-minute request also **blocks every other generation** (UI included) for its duration.
**Fix:** `continuation.onTermination = { _ in task.cancel() }` (mirroring the token stream in `MLXEngine.stream`), and ensure the engine stream's `onTermination` propagates into `container.perform` cancellation (verify MLX honors task cancellation mid-decode; if not, check `Task.isCancelled` per token inside `_stream`). Also switch `AsyncStream` to `.bufferingNewest(n)` or `AsyncThrowingStream` with explicit finish.

## P2

### P2-7. Loopback server has no request authentication / origin check — drive-by inference from any web page
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:15-93`; `MLXChat/Server/ServerControlView.swift`
Loopback binding is good, and no `NSLocalNetworkUsageDescription` is needed for loopback — but any process on the device, **and any web page in any browser**, can POST to `http://127.0.0.1:8765/v1/chat/completions`. Hummingbird decodes JSON regardless of Content-Type, so a cross-origin `text/plain` POST (a "simple request", no preflight) executes a prompt on the user's model: responses are unreadable cross-origin (no CORS headers — good) but compute/battery is consumed and the local model can be prompt-injected. There is no token, no Origin/Sec-Fetch-Site check, no per-session secret shown in the UI.
**Fix:** generate a per-launch bearer token, show it in `ServerControlView`, require `Authorization: Bearer …` (401 otherwise); or at minimum reject requests carrying a `Sec-Fetch-Site: cross-site`/`Origin` header not matching loopback, and require `Content-Type: application/json` (forcing a failing preflight). Document the choice.

### P2-8. Server start/stop races — UI reports "running" when the server is dead
**File:** `MLXChat/Server/ServerController.swift:23-40`; `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:82-92`
`start()` sets `isRunning = true` synchronously; if the port is taken (or Hummingbird fails to bind), `runService()` throws inside the unstructured `Task`, the empty `catch {}` swallows it, and the toggle shows "on" forever with no server behind it. `stop()` cancels but never awaits shutdown; an immediate `start()` re-binds a still-held port → same silent failure. First launch after a crash leaves port 8765 in TIME_WAIT → guaranteed silent failure.
**Fix:** make `start` async and await an explicit readiness signal (or first bind attempt) before flipping `isRunning`; log/surface the bind error; make `stop()` await task completion (or at least yield and retry bind with SO_REUSEADDR semantics); add os.Logger logging in the server path (currently zero logging — on-device debugging is blind).

### P2-9. No request-size or message-count limits
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift`
The full request body is buffered and JSON-decoded with no ceiling; `messages` array length is unbounded. A stray or hostile local process can POST a 500 MB body and jetsam the app (it holds a 6 GB model already). **Fix:** Hummingbird body-limit middleware (or Content-Length check → 413), and reject `messages.count > N` (e.g. 256) and individual message length caps.

### P2-10. `loadState = .downloading(fraction)` can be written *after* `.ready`, and `fraction` can be NaN → `Int(NaN)` traps
**File:** `MLXChat/System/EngineStore.swift:70-74`; `MLXChat/Chat/ChatView.swift:79-82`
Each progress callback spawns `Task { @MainActor in self?.loadState = .downloading(fraction) }`. These unstructured tasks are unordered w.r.t. the `load()` continuation: after `load()` sets `.ready`, a queued progress task can overwrite it with `.downloading(x)` — the UI is then stuck on "Downloading model…" with no path back to `.ready` short of a model switch or relaunch. Separately, if the downloader reports an unknown total (`totalUnitCount <= 0`), `fractionCompleted` can be NaN/inf; `Int(fraction * 100)` at `ChatView.swift:81` is a **runtime trap** (`Int(NaN)` traps), and `ProgressView(value: NaN)` is undefined.
**Fix:** clamp (`guard fraction.isFinite else { return }`, `min(max(fraction,0),1)`); serialize progress through one `AsyncStream` or set state inline on the main actor with a load-generation check; ignore progress writes once `.ready`/`.failed` is set.

### P2-11. Llama backend: concurrent streams corrupt shared session state
**File:** `Packages/MLXChatPackages/Sources/MLXChatEngineLlama/LlamaEngine.swift:83-111`
`_stream` mutates the shared `LLMSession` (`session.messages = history`) and then streams. Two concurrent callers (UI + server, or two HTTP clients) interleave: A sets history, B overwrites it, both decode against B's context; llama.cpp contexts are not safe for concurrent decode. MLX is protected by `ModelContainer`'s serial mutex; Llama has no equivalent here. Also `history = messages.dropLast()` assumes the last message is the user turn — a client sending a trailing assistant (prefill) message duplicates the wrong turn into both history and prompt.
**Fix:** serialize llama generation through an actor/lock (or a session pool of one with proper queuing); compute `prompt`/`history` from the actual trailing user message; don't mutate shared session state — build a per-request message array if the API allows.

### P2-12. Default catalog models are unverified VLM repos loaded through the text path; first-launch auto-downloads ~6 GB with no consent
**File:** `Packages/MLXChatPackages/Sources/MLXChatCore/ModelCatalog.swift`; `MLXChat/Chat/ChatView.swift:62-65` (`.task` → `ensureLoaded`); `Package.swift` (mlx-swift-lm 3.31.3)
(a) Both default MLX repos (`Qwen3.5-9B-MLX-4bit`, `gemma-4-e4b-it-4bit`) are `image-text-to-text` repos; `LLMModelFactory` handles them (sanitize strips vision weights — verified in 3.31.3 sources), but **nobody has run this on-device**. If load fails, the app's first-launch experience is a `.failed` screen. Verify on the M4 iPad before release; have a text-only fallback model (e.g. `mlx-community/Qwen3-4B-Instruct-2507-4bit`, already in the catalog).
(b) `.task` triggers `ensureLoaded()` on launch → ~6 GB download starts immediately, with no user consent, over any network (no `allowsCellularAccess = false` anywhere; `LocalLLMClient`'s downloader likewise). On cellular this is a real bill and App-Review optics problem. **Fix:** explicit "Download model" confirmation (or at least default to the 2.3 GB Qwen3-4B), Wi-Fi-only default, show size before starting.

### P2-13. `ChatViewModel.send()` doesn't ensure the model is loaded; cancel leaks the `▌` glyph into history
**File:** `MLXChat/Chat/ChatViewModel.swift:35-61`
(a) `send()` never calls `ensureLoaded()`; if the engine isn't ready the user gets "⚠️ Model is not ready." appended as an assistant message (polluting history) instead of a queued/auto-load flow. (b) `cancelGeneration()` writes `streamingText + " ▌"` into `messages` — the block-cursor glyph becomes part of the prompt on every subsequent turn. Render the cursor at render time; never persist it.

### P2-14. Server SSE/`AsyncStream` backpressure and termination hygiene
**File:** `Packages/MLXChatPackages/Sources/MLXChatServer/Server.swift:38-59`
`AsyncStream` default buffering is unbounded; a slow client accumulates the entire completion in memory. Combined with P1-6 (no `onTermination`), the failure mode is unbounded growth + wasted GPU. Use `.bufferingNewest(n)` or an `AsyncThrowingStream` with explicit cancellation; propagate client disconnect into the engine stream.

### P2-15. `MemoryGovernor` — dead notification, no reset, leaked timer, no real remediation
**File:** `MLXChat/System/MemoryGovernor.swift`
`.mlxChatNeedsSmallerModel` is posted (line 50) and **observed nowhere** — the "escalate after repeated warnings" path is dead code. `warningCount` never resets; `start()` isn't idempotent (double-call = double observers/timers); `stop()` is never called (timer + observer live for app lifetime); the only remediation is `MLXEngine.clearGPUCache()` — no llama-side cache drop, no model unload suggestion surfaced in UI. `os_proc_available_memory()` is sampled every 2 s but `warningCount` is the only escalation signal and it only increments.
**Fix:** observe the notification (banner: "Memory pressure — switch to a smaller model?"), reset `warningCount` after N quiet seconds, guard `start()`, call `stop()` on scenePhase background, and after K warnings offer one-tap model downgrade.

### P2-16. Entitlements / Info.plist vs. App Store review
**File:** `MLXChat/App/Info.plist`, `project.yml`
- `UIBackgroundModes` declares `audio` **and** `fetch`; the app neither plays background audio nor registers any `BGTaskScheduler` task — both are review-rejection bait (guideline 2.5.4). Remove both (dictation doesn't need `audio`; it needs the mic, which works in foreground).
- No `PrivacyInfo.xcprivacy` anywhere in the app — App Store now requires a privacy manifest; app uses no required-reason APIs directly, but swift-nio/swift-crypto/MLX may; audit and add an (empty-if-clean) manifest before submission.
- `NSSpeechRecognitionUsageDescription` is present but the SpeechAnalyzer path (iOS 26) needs only the mic; string is harmless but keep only if the SFSpeech fallback stays.
- `CFBundleShortVersionString` = `1.0` (Info.plist) vs `MARKETING_VERSION=1.0.0` (project.yml) — with `GENERATE_INFOPLIST_FILE=NO` the plist wins; align them.
- `EXCLUDED_ARCHS[sdk=iphonesimulator*] = arm64 x86_64` makes simulator builds impossible (presumably intentional for MLX) — but it also kills Xcode previews and any simulator CI; document it, or gate it behind a config.

### P2-17. Llama backend ignores `GenerateOptions`; stats fabricated as zeros
**File:** `Packages/MLXChatPackages/Sources/MLXChatEngineLlama/LlamaEngine.swift:29-35, 101-110`
`temperature`/`topK`/`topP` are fixed at load time; per-request `GenerateOptions` (from the server or future UI) are silently ignored — the MLX backend honors them. `promptTokens`/`peakResidentMemoryBytes` are hardcoded `0`, and `StatsBar` renders "0 B" / "0 tok" as if real. Also no pre-flight memory check (MLX path has one) — a 5.7 GB GGUF will be attempted regardless of headroom, and llama.cpp will happily jetsam the app.
**Fix:** apply per-request options if LocalLLMClient supports them (or document the limitation in the UI), mark unavailable stats as nil and hide them, add the same `os_proc_available_memory()` pre-flight as MLX.

## P3

- **P3-18.** `MLXEngine.swift:26,38,72` — deprecated `MLX.GPU.clearCache()` / `set(cacheLimit:)`; build warns. Use `Memory.clearCache()` / `Memory.cacheLimit = …` (mlx-swift 0.31.6). (Verified via build.)
- **P3-19.** `ChatView.swift:47` — both toolbar branches use `"server.rack"`; the off state presumably wanted a slash/outline variant.
- **P3-20.** `MessageListView.swift:26-28` — `onChange(of: streamingText)` scrolls to bottom on every token, yanking the view away from a user reading scrollback. Scroll only if already near bottom.
- **P3-21.** `VoiceInputBar.swift:18-20` — `text = newValue` overwrites whatever the user had typed before dictating. Append/replace only the dictated segment. (Mic internals are the other auditor's scope; this is the binding bug.)
- **P3-22.** `SFSpeechDictation.swift` — dead code at `IPHONEOS_DEPLOYMENT_TARGET = 26.0` (`#available(iOS 26.0, *)` always true); `SFSpeechRecognizer()` can be nil → `isListening = true` with no task and no error. Delete or wire properly.
- **P3-23.** `BufferConverter.swift:5-38` — `shared` singleton mutates `converter`/`sourceFormat` from the audio render thread with no synchronization; `AVAudioConverter` isn't RT-safe. (Overlaps mic-crash audit; noted for completeness.)
- **P3-24.** `Server.swift` — no `usage` in responses, no `/v1/models/{id}`, no request logging, no `finish_reason` on the final chunk, `[DONE]` sent without a terminal `finish_reason: "stop"` chunk (strict OpenAI clients wait for it), `tokenIndex` in `GenerationToken` is a chunk counter, not a token count.
- **P3-25.** `EngineStore.swift:78` — `String(describing: error)` yields `modelLoadFailed(underlying: "…")` in the UI; use `error.localizedDescription`.
- **P3-26.** `LlamaEngine.swift:91-93` — `dropLast()` + "last user message" double-counts when the client sends a trailing assistant (prefill) message; derive history/prompt from the trailing `.user` element properly.
- **P3-27.** `StatsBar` shows `promptTokensPerSecond` nowhere; `completionTokensPerSecond` only. Fine, but prompt-eval tok/s is the number that matters for TTFT — consider adding.
- **P3-28.** `ChatViewModel.swift:80` — `stats = await engine.lastStats` can read stats from a *later* generation if one started in between; capture stats atomically with the stream (e.g. return them from the stream's final element).
- **P3-29.** `MLXChatApp.swift` — no `scenePhase` handling: server keeps "running" (accepting nothing) while suspended; on memory pressure iOS may jetsam a process holding a 6 GB model with no chance to unload. Consider unloading on `.background` after N seconds.
- **P3-30.** `project.yml` + committed `MLXChat.xcodeproj` are two sources of truth (verified currently in sync for the settings checked: `SWIFT_STRICT_CONCURRENCY=complete`, `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`, manual signing). Regenerate or document the workflow.
- **P3-31.** Tests: 5 tests, all in `MLXChatCore` (catalog/Codable). Zero coverage of engines, server contract, `EngineStore` state machine, or `ChatViewModel` — the three places this audit found real bugs. At minimum: server contract tests (URLProtocol/Hummingbird test harness) and `EngineStore` single-flight tests.
- **P3-32.** `ModelCatalog.swift` — repo IDs verified to exist (2026-11-28) but byte sizes are estimates; `approximateBytesOnDisk` drives the 1.4× memory gate in `MLXEngine.load` (line 46) — a bad estimate = wrong go/no-go on a 16 GB device. Spot-check sizes against the HF API before release.
- **P3-33.** `MLXChatRAG` is dead weight (stub `Retriever`, `withRetrievedContext` unused) shipped in the app binary; `MLXChatRAG` product linked in `project.yml`. Remove until implemented.
- **P3-34.** `Server.swift:37` — `await engine.stream(...)` on a `nonisolated` function; harmless but misleading.
- **P3-35.** No `NSLocalNetworkUsageDescription` — correct for loopback-only today; add one if the server is ever exposed beyond loopback (and then P2-7 becomes mandatory).

## Cross-checks against the manual (v2, 2026-11-28)

| Manual claim | Reality |
|---|---|
| §8: server emits OpenAI schema (`choices[0].delta.content`) | **Not implemented** — custom `{content,isFinal}` shape (P1-3) |
| §8: non-streaming branch "still to write" | Written, but non-OpenAI shape (P1-3) |
| Entitlements: remove `app-sandbox`/`network.server`, keep `increased-memory-limit` + `extended-virtual-addressing` | **Done** — `MLXChat.entitlements` contains exactly the two kernel entitlements |
| §1/§9: mlx-swift-lm 3.31.3 pin due to swift-syntax 600 vs 602 | Confirmed in `Package.swift` comment + `Package.resolved` (mlx-swift-lm 3.31.3, swift-syntax 600.0.1) |
| §9 step 6: benchmark on-device before picking default model | Not done — default is 9B (~6 GB) with no benchmark gate (P2-12) |
| "MLX.GPU API status in mlx-swift 0.33 unverified" | Confirmed changed: deprecated in 0.31.x (build warnings) |
| Hummingbird 2.25.0 (manual) | 2.29.0 resolved; API used (`ResponseBody(asyncSequence:)`) exists and compiles |

## What's solid

- **Package builds clean** (macOS + generic iOS), 5/5 tests pass; Swift 6 language mode + `SWIFT_STRICT_CONCURRENCY=complete` + `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` throughout.
- **`LLMEngine` protocol + dual-backend design** is clean; `LLMEngine: Actor` with `nonisolated stream(...)` returning `AsyncThrowingStream` is the right shape; cancellation propagates from the stream's `onTermination` into the task.
- **MLX engine** uses `container.perform` (serial mutex) — concurrent generations can't corrupt the model; `progress` plumbing, `GPU.set(cacheLimit:)` before first op, and `os_proc_available_memory()` pre-flight are all the right ideas (see P2-10 for the execution bug).
- **No force-unwraps / `try!` / `print` of user content anywhere** in first-party code; `precondition`s in engine inits are legitimate invariant checks.
- **Entitlements are minimal and correct** for the feature set; no secrets, no ATS exceptions, loopback-only bind, `127.0.0.1` hardcoded default.
- **Server binds loopback by default** and the UI says so honestly; `/healthz` exists.
- **`ChatMessage`/`ModelDescriptor` Codable + `Sendable` throughout**; `@Observable` + `@MainActor` used correctly in the app layer.
- **Vendored LocalLLMClient** is documented (VENDORED.md, exact upstream SHA + local delta = module map `requires cplusplus` + `-std=c++17`), llama.cpp pinned as a submodule at `e365e658` — reproducible.
- **MLXChatCore has a real (if minimal) test target**; catalog invariants (unique ids, GGUF filename presence, default model validity) are tested.
- **Hummingbird decode → 400 mapping** works out of the box; malformed JSON bodies are rejected before any engine work.
- **Manual vs. code is unusually well cross-referenced** — the deviations found above are fixable in hours, not days.

## Suggested fix order

1. P1-5 (conversation corruption), P1-6/P2-14 (SSE disconnect), P1-1/P1-2 (load single-flight + error path) — small, high-value.
2. P1-3/P1-4 (OpenAI wire format + error mapping) — one focused change in `Server.swift` + tests.
3. P2-7 (loopback auth token), P2-8/P2-9 (server lifecycle + limits).
4. P2-12 on-device verification of the default model + download consent UX.
5. P2-15/16/17, then P3 sweep; add server contract tests (P3-31) to lock in the wire format.

*Not verified / out of scope:* mic-button crash (other auditor); actual on-device memory behavior of Qwen3.5-9B-4bit; SSE behavior under real network interruption; App Review outcome; whether `AsyncStream` backpressure propagates through Hummingbird's writer (assumed not, hence P2-14).
