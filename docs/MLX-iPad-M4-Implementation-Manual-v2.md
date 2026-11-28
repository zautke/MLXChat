# MLX iOS Wrapper for iPad Pro M4 (16 GB) — Manual v2 (Research Refresh)

**Date of research:** Saturday, November 28, 2026
**Supersedes (does not delete):** `MLX-iPad-M4-Implementation-Manual.md` (v1)
**Owner:** Luke (zautke)
**Target device:** iPad Pro 11" M4, 1 TB/2 TB tier — 16 GB unified memory, 120 GB/s memory bandwidth
**Working app name:** `MLXChat` (pending your decision; see §11)

Acronyms used: SOTA (State-of-the-Art), LLM (Large Language Model), QAT (Quantization-Aware Training), MTP (Multi-Token Prediction), MoE (Mixture of Experts), KV (Key-Value, as in KV cache), SDK (Software Development Kit), SPM (Swift Package Manager), GGUF (GPT-Generated Unified Format), TTFT (Time To First Token), PCC (Private Cloud Compute), SSE (Server-Sent Events).

---

## 0. Why v2 exists — what was stale or wrong in v1

v1 was framed around April 2026. Seven months of releases changed the picture, and re-reading v1 against current sources exposed errors that were mine, not just staleness.

| # | v1 said | Now (Nov 28, 2026) | Type |
|---|---|---|---|
| 1 | `mlx-swift-lm` pinned `3.31.3` | **3.33.0** released Nov 17, 2026, picks up `mlx-swift` 0.33.0 | Stale |
| 2 | `swift-transformers` `0.1.14+` | Current README uses **`swift-transformers` 1.3.0** and **`swift-huggingface` 0.9.0**, wired through a new `MLXHuggingFace` product | Stale |
| 3 | Load via `LLMModelFactory.shared.loadContainer(...)` | README quick-start now uses the `#huggingFaceLoadModelContainer(configuration:)` macro and `ChatSession` | Stale |
| 4 | Default model Qwen3-8B-4bit-AWQ | Superseded by Qwen3.5 (Feb–Mar 2026) and Gemma 4 incl. 12B + QAT (Apr–Jun 2026). **Qwen3.8 has no small model**, so it is not an option for this iPad | Stale |
| 5 | "22–32 tok/s for Qwen3-8B on iPad M4" | **Too optimistic.** Decode is memory-bandwidth-bound; see §3 for the arithmetic. Expect roughly 12–20 tok/s for 8–9B 4-bit | **My error** |
| 6 | "MLX = Machine Learning eXchange" | MLX is Apple's array framework; I do not have a source that it is an acronym. v1's expansion was unsupported | **My error** |
| 7 | Hummingbird server code (§8 of v1) | Blocking `runService()`, wrong response-body API, non-OpenAI JSON shape, misapplied entitlements. Corrected in §8 below | **My error** |
| 8 | Entitlements: `app-sandbox`, `network.server` | Those are macOS concepts; iOS does not use them. `NSAllowsLocalNetworking` governs outgoing connections, not hosting | **My error** |
| 9 | Hand-rolled `LLMEngine` as the only abstraction | iOS 27 added Apple's own `LanguageModel` protocol in Foundation Models, with an MLX bridge. Additive option in §4 | New |

---

## 1. Verified stack findings (sources in §12)

**mlx-swift-lm 3.33.0 (Nov 17, 2026)** — the notable items for this app:

- New model support: Qwen 3.8, LiquidAI LFM3 and LFM2.5, Nemotron 3.5, JetBrains Mellum 2.1, plus a Gemma 4 family already present from 3.31.x.
- **Reasoning streams separately from the answer.** Models with a reasoning config (`<think>` families, Gemma 4, LFM2.5 and others) emit thinking as distinct `.reasoning` events without delimiters. The string APIs (`respond`, `streamResponse`) no longer include thinking text. This resolves v1's open question about collapsible thinking blocks, but means you need the event-level API (not the string API) if you want to *display* the reasoning.
- **`ChatSession` gained** `interrupt(response:)` (stop at the next safe point, keeping output), mid-turn `steer(...)`, `fork(history:)`, and speculative decoding via MTP drafters.
- **Memory reporting:** `ModelContainer.memory()` and `memoryBytes` on KV cache status. Use these to *measure* instead of guessing.
- **Load progress** now reports download and weight-reading as separate phases (`LoadProgressHandlers`); the old `progressHandler:` overloads are deprecated.
- Text-only prompts on several VLMs no longer carry an attention mask, so `ChatSession` reuses the KV cache across turns. The buffer cache is also cleared after each prefill chunk.
- New library `MLXGuidedGeneration` (JSON-schema or grammar-constrained output) and `MLXFoundationModels` (see §4).
- **Build requirement:** the package requires the **27.0 SDK** (Xcode 27). The Foundation Models bridge compiles to an empty module on older SDKs. Your *deployment target* can be lower than 27; confirm with a spike build (§9, step 0).

**LocalLLMClient** (the GGUF backend in v1): still labeled experimental with an unstable API, and its README recommends depending on `branch: "main"`. A tag `0.5.0` (April 2026) says it updated tested models to include Gemma 4, but an open issue reported that its bundled llama.cpp lacked the `gemma4` architecture at one point. **Risk:** pulling both `mlx-swift-lm` directly and `LocalLLMClient` can create an SPM version conflict if LocalLLMClient constrains `mlx-swift-lm` tightly. Resolve this first (§9, step 0).

**Hummingbird:** 2.25.0 existed by late May 2026 (I did not find a later number). The `from: "2.0.0"` range in v1 is fine; the code is what needed fixing.

**Apple's stack (WWDC26, shipped with iOS 27):**

- Foundation Models now sits behind a public `LanguageModel` protocol. Conforming backends include the on-device system model, PCC, Core AI, and an `MLXLanguageModel` bridge for Hugging Face MLX models.
- **Core AI** is a new OS framework for running your own converted models on-device. I found one independent benchmark effort comparing Core AI, MLX, and Core ML on iPhone 17 Pro, but I did **not** retrieve its results, so I cannot say which is faster. Treat Core AI as an alternative worth benchmarking, not a recommendation.
- The Apple on-device system model's context window was stated as 4,096 tokens, shared. It is not a substitute for a 9–12B open model for long-context chat.

---

## 2. Model landscape for a 16 GB iPad

**Eliminated:** Qwen 3.8. The smallest open Qwen 3.8 model is a 27B dense model (about 18 GB in Ollama), which cannot fit your ~12 GB practical ceiling. Qwen 3.6's open models are 27B and 35B-A3B, also too large.

**Candidates that fit:**

| Tier | Model | MLX repo | Weights (approx.) | Notes |
|---|---|---|---|---|
| **Quality** | Gemma 4 12B, QAT 4-bit | `mlx-community/gemma-4-12B-it-qat-4bit` | ~6.7–7 GB | 12B added June 2026. Google's QAT trains for 4-bit rather than quantizing afterward. One third-party comparison reported MMLU-Pro of 77.2% for the 12B, well ahead of small peers |
| **Balanced** | Qwen3.5 9B, 4-bit | `mlx-community/Qwen3.5-9B-MLX-4bit` | ~5–6.6 GB | Qwen3.5 small series is 0.8B/2B/4B/9B (March 2026). Honors a hard thinking budget in mlx-swift-lm 3.33.0 |
| **Fast** | Gemma 4 E4B, QAT 4-bit | `mlx-community/gemma-4-E4B-it-qat-4bit` | ~4.5 GB | Multimodal-capable family |
| Tiny | Qwen3.5 4B / Gemma 4 E2B | verify repo before use | 2–3 GB | E2B appeared as `nvfp4`/`mxfp8` in the listing I saw; I did not confirm a plain 4-bit repo |
| Legacy | Qwen3-8B-4bit-AWQ | `mlx-community/Qwen3-8B-4bit-AWQ` | ~4.7 GB | v1 default; still valid, no longer SOTA |

**My recommendation (medium confidence):** make **Gemma 4 12B QAT 4-bit** the quality default and **Qwen3.5 9B** the alternative, but **do not lock the default until the step-6 on-device benchmark** in §9. A 12B model at ~7 GB sits close to the memory ceiling and decodes more slowly, so whether it is a good *default* is an empirical question on your specific iPad. If it disappoints, Qwen3.5 9B or E4B becomes the default with no architectural change.

**Not verified:** that mlx-swift-lm's Gemma 4 12B ("unified") variant loads cleanly on iOS in 3.33.0. The release notes reference `Gemma4Unified`, which suggests support, but I did not see an explicit 12B line item.

---

## 3. Performance and memory — corrected arithmetic

Token-by-token decoding of a dense model reads essentially all weights per token. That makes decode speed roughly bounded by **memory bandwidth ÷ weight bytes**.

| Model | Weights | Theoretical ceiling at 120 GB/s | Realistic (60–75% efficiency, my estimate) |
|---|---|---|---|
| Gemma 4 12B QAT 4-bit | ~7 GB | ~17 tok/s | **~10–13 tok/s** |
| Qwen3.5 9B 4-bit | ~5–6.6 GB | ~18–24 tok/s | **~11–17 tok/s** |
| Gemma 4 E4B QAT 4-bit | ~4.5 GB | ~27 tok/s | **~16–20 tok/s** |
| Qwen3-8B 4-bit AWQ (v1 default) | ~4.7 GB | ~25 tok/s | ~15–19 tok/s |

v1's "22–32 tok/s for Qwen3-8B" exceeded the theoretical ceiling for 4.7 GB at 120 GB/s. That was wrong. For cross-checking, one third-party estimator lists about 13 tok/s for Qwen3.5 9B (Q4_K_M, 6.6 GB) on a 16 GB iPad Pro M4; that figure is a model-based estimate, not a measurement, and the same site's numbers for other chips came out similar in spirit to the arithmetic above.

**Treat all of these as hypotheses.** MoE models and speculative decoding can beat the dense ceiling (fewer bytes read per accepted token), but I have no verified iPad M4 numbers for either.

**Sustained vs burst:** a CoreML-LLM project's iPhone 17 Pro data showed MLX/GPU decode dropping from a 48 tok/s burst to 18 tok/s sustained over ten minutes (38% retained). That is iPhone and a small model, so an iPad will throttle less, but **benchmark ten-minute sustained runs, not first-answer speed.**

**Memory budget (revised for a 12B default, estimates):**

| Bucket | Reserve |
|---|---|
| Weights (Gemma 4 12B QAT 4-bit) | ~7.0 GB |
| KV cache at 16k context (not 32k) | ~1–2 GB (unverified; Gemma 4 uses sliding-window layers, which should shrink this) |
| MLX buffer cache cap | 256 MB |
| Tokenizer + chat template | ~150 MB |
| App, SwiftUI, speech | ~500 MB |
| Headroom | ≥2.5 GB |
| **Total** | **~11.4–12.4 GB** |

That is at or beyond the ~12 GB ceiling developers have reported for the Increased Memory Limit entitlement on 16 GB iPads (undocumented by Apple; always trust `os_proc_available_memory()`). **Consequences:** cap the 12B at 16k context by default, and measure real usage with `ModelContainer.memory()` instead of trusting this table. A 9B or E4B default has far more headroom.

---

## 4. Architecture — additive changes only

v1's three layers (L1 Swift API, L2 SwiftUI, L3 HTTP) stand. Two additive changes:

**4.1 Optional `FoundationModelsEngine` (iPadOS 27+).** Because Foundation Models now accepts any `LanguageModel`, add a fourth engine that wraps `LanguageModelSession`. It gives you Apple's system model and PCC as extra "backends" behind the same `LLMEngine` protocol, and lets `MLXFoundationModels` supply an `MLXLanguageModel` with `@Generable` structured output. **I am not proposing to replace `LLMEngine`**: your protocol also covers llama.cpp/GGUF, which Foundation Models does not. This is an addition, gated by `#available(iOS 27.0, *)`.

**4.2 Stateful conversation path (needs your confirmation).** v1's `stream(messages:)` re-sends full history each call. `ChatSession` now keeps the KV cache across turns, which cuts time-to-first-token on long chats. Using it properly means a stateful API (`resetConversation(system:)` plus `send(_:)`) alongside the stateless one. v1's stateless method keeps working (it just builds a fresh session each call and loses the cache benefit). **I have not changed the protocol; tell me if you want the stateful variant added.**

---

## 5. Updated `Package.swift` (MLXChatCore)

```swift
// MLXChatCore/Package.swift
// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MLXChatCore",
    platforms: [
        .iOS(.v18),     // deployment target; build needs the 27.0 SDK (Xcode 27). Confirm in step 0.
        .macOS(.v14),
    ],
    products: [
        .library(name: "MLXChatCore", targets: ["MLXChatCore"]),
        .library(name: "MLXChatEngineMLX", targets: ["MLXChatEngineMLX"]),
        .library(name: "MLXChatEngineLlama", targets: ["MLXChatEngineLlama"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
        .package(url: "https://github.com/tattn/LocalLLMClient.git", branch: "main"),
    ],
    targets: [
        .target(name: "MLXChatCore"),
        .target(
            name: "MLXChatEngineMLX",
            dependencies: [
                "MLXChatCore",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .target(
            name: "MLXChatEngineLlama",
            dependencies: [
                "MLXChatCore",
                .product(name: "LocalLLMClient", package: "LocalLLMClient"),
                .product(name: "LocalLLMClientLlama", package: "LocalLLMClient"),
                .product(name: "LocalLLMClientUtility", package: "LocalLLMClient"),
            ]
        ),
        .testTarget(name: "MLXChatCoreTests", dependencies: ["MLXChatCore"]),
    ],
    swiftLanguageModes: [.v6]
)
```

The README recommends `.upToNextMinor` because mlx-swift-lm tracks mlx-swift minor versions closely.

---

## 6. Updated MLX engine (shape sketch — verify signatures in step 6)

The load call and `ChatSession` usage below follow the current README. The progress wiring, the `instructions:` and `history:` initializer parameters, and `GPU` cache API names are **unverified for 3.33.0**; confirm each in Xcode autocomplete before relying on it.

```swift
// MLXChatEngineMLX/MLXEngine.swift
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
import MLXChatCore

public actor MLXEngine: LLMEngine {
    public nonisolated let descriptor: ModelDescriptor
    public private(set) var isLoaded = false
    public private(set) var lastStats: EngineStats?

    private var container: ModelContainer?

    public init(descriptor: ModelDescriptor) {
        precondition(descriptor.backend == .mlx)
        self.descriptor = descriptor
    }

    public func load(progress: @Sendable @escaping (Double) -> Void) async throws {
        guard !isLoaded else { return }

        // VERIFY: in mlx-swift 0.33 the cache-limit call may live elsewhere than MLX.GPU.
        MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)

        let available = UInt64(os_proc_available_memory())
        let required = UInt64(Double(descriptor.approximateBytesOnDisk) * 1.2)
        guard available >= required else {
            throw EngineError.insufficientMemory(availableBytes: available, requiredBytes: required)
        }

        do {
            // The README macro shows no progress parameter. Download/weights progress is
            // exposed through LoadProgressHandlers in 3.33.0; wire it once the signature is confirmed.
            let configuration = ModelConfiguration(id: descriptor.huggingFaceRepo)
            self.container = try await #huggingFaceLoadModelContainer(configuration: configuration)
            self.isLoaded = true
            progress(1.0)
        } catch {
            throw EngineError.modelLoadFailed(underlying: String(describing: error))
        }
    }

    public func unload() async {
        container = nil
        isLoaded = false
        MLX.GPU.clearCache() // VERIFY name, as above
    }

    public func respond(messages: [ChatMessage], options: GenerateOptions) async throws
        -> (text: String, stats: EngineStats) {
        var text = ""
        for try await token in stream(messages: messages, options: options) { text += token.text }
        guard let stats = lastStats else {
            throw EngineError.generationFailed(underlying: "no stats produced")
        }
        return (text, stats)
    }

    public nonisolated func stream(messages: [ChatMessage], options: GenerateOptions)
        -> AsyncThrowingStream<GenerationToken, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do { try await self.run(messages: messages, options: options, continuation: continuation) }
                catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(messages: [ChatMessage], options: GenerateOptions,
                     continuation: AsyncThrowingStream<GenerationToken, Error>.Continuation) async throws {
        guard let container else { throw EngineError.modelNotLoaded }

        let system = messages.first(where: { $0.role == .system })?.content
        guard let prompt = messages.last(where: { $0.role == .user })?.content else {
            throw EngineError.generationFailed(underlying: "no user message")
        }

        // Stateless path: fresh session per call. Prior turns are NOT replayed here (see §4.2);
        // replaying history needs the history-taking initializer, to be verified.
        let session = ChatSession(container, instructions: system)

        let start = ContinuousClock.now
        var index = 0
        for try await chunk in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            continuation.yield(GenerationToken(text: chunk, tokenIndex: index, isFinal: false))
            index += 1
            if index >= options.maxTokens { break }
        }
        let seconds = start.duration(to: .now).seconds

        // Chunks are not guaranteed to be single tokens; use GenerateCompletionInfo for real counts.
        lastStats = EngineStats(
            promptTokens: 0,
            completionTokens: index,
            promptTokensPerSecond: 0,
            completionTokensPerSecond: seconds > 0 ? Double(index) / seconds : 0,
            peakResidentMemoryBytes: 0
        )
        continuation.yield(GenerationToken(text: "", tokenIndex: index, isFinal: true))
        continuation.finish()
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
```

Known simplifications in this sketch: `options` (temperature and so on) are not yet passed to the session, and stats are approximate. Both are fixable once the `GenerateParameters` and `GenerateCompletionInfo` call sites are confirmed against 3.33.0.

---

## 7. Updated model catalog (additive; v1 entries remain)

```swift
// MLXChatCore/ModelCatalog+2026.swift
public extension ModelCatalog {
    static let gemma4_12B_qat_4bit = ModelDescriptor(
        displayName: "Gemma 4 12B (QAT 4-bit, MLX)",
        huggingFaceRepo: "mlx-community/gemma-4-12B-it-qat-4bit",
        backend: .mlx,
        approximateBytesOnDisk: 7_000_000_000,      // estimate
        recommendedContextWindow: 16_384,           // capped for memory headroom (§3)
        supportsThinking: true
    )
    static let qwen3_5_9B_4bit = ModelDescriptor(
        displayName: "Qwen3.5 9B (4-bit, MLX)",
        huggingFaceRepo: "mlx-community/Qwen3.5-9B-MLX-4bit",
        backend: .mlx,
        approximateBytesOnDisk: 5_500_000_000,      // estimate
        recommendedContextWindow: 32_768,
        supportsThinking: true
    )
    static let gemma4_E4B_qat_4bit = ModelDescriptor(
        displayName: "Gemma 4 E4B (QAT 4-bit, MLX)",
        huggingFaceRepo: "mlx-community/gemma-4-E4B-it-qat-4bit",
        backend: .mlx,
        approximateBytesOnDisk: 4_500_000_000,
        recommendedContextWindow: 32_768,
        supportsThinking: true
    )

    /// Candidate order for the picker. The default is decided by the step-6 benchmark (§9).
    static let all2026: [ModelDescriptor] = [
        gemma4_12B_qat_4bit, qwen3_5_9B_4bit, gemma4_E4B_qat_4bit
    ] + all
}
```

GGUF repo IDs from v1 (`lmstudio-community/Qwen3-8B-GGUF`) were not re-verified. Verify any GGUF entry in step 8 before shipping it.

---

## 8. Corrected local server (replaces v1 §8)

Fixes: `runService()` runs inside a cancellable `Task`; streaming uses `ResponseBody(asyncSequence:)` over `ByteBuffer`; JSON matches the OpenAI schema (`choices[0].delta.content` for chunks). **Not compiled.** Build it on your Mac first.

```swift
// MLXChatServer/ChatRoutes.swift
import Foundation
import Hummingbird
import NIOCore
import MLXChatCore

struct ChatCompletionRequest: Decodable {
    struct Message: Decodable { let role: String; let content: String }
    let model: String
    let messages: [Message]
    let stream: Bool?
}

struct ChatCompletionChunk: Encodable {
    struct Choice: Encodable {
        struct Delta: Encodable { let content: String? }
        let index: Int
        let delta: Delta
        let finish_reason: String?
    }
    let id: String
    let object: String
    let created: Int
    let model: String
    let choices: [Choice]
}

func addChatRoutes(to router: Router<BasicRequestContext>, engine: any LLMEngine) {
    router.get("healthz") { _, _ in "ok" }

    router.post("v1/chat/completions") { request, context in
        let body = try await request.decode(as: ChatCompletionRequest.self, context: context)
        let messages = body.messages.map {
            ChatMessage(role: ChatMessage.Role(rawValue: $0.role) ?? .user, content: $0.content)
        }
        let completionID = "chatcmpl-" + UUID().uuidString
        let created = Int(Date().timeIntervalSince1970)

        let events = AsyncThrowingStream<ByteBuffer, Error> { continuation in
            let task = Task {
                do {
                    for try await token in engine.stream(messages: messages, options: GenerateOptions()) {
                        if token.isFinal { break }
                        let chunk = ChatCompletionChunk(
                            id: completionID, object: "chat.completion.chunk",
                            created: created, model: body.model,
                            choices: [.init(index: 0, delta: .init(content: token.text), finish_reason: nil)]
                        )
                        let json = String(decoding: try JSONEncoder().encode(chunk), as: UTF8.self)
                        continuation.yield(ByteBuffer(string: "data: \(json)\n\n"))
                    }
                    continuation.yield(ByteBuffer(string: "data: [DONE]\n\n"))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }

        return Response(
            status: .ok,
            headers: [.contentType: "text/event-stream", .cacheControl: "no-cache"],
            body: ResponseBody(asyncSequence: events)
        )
    }
}
```

```swift
// MLXChatServer/ChatServer.swift
import Hummingbird
import MLXChatCore

public actor ChatServer {
    private var serverTask: Task<Void, Error>?

    public init() {}

    public func start(engine: any LLMEngine, host: String = "127.0.0.1", port: Int = 8765) {
        guard serverTask == nil else { return }
        let router = Router()
        addChatRoutes(to: router, engine: engine)
        let app = Application(router: router, configuration: .init(address: .hostname(host, port: port)))
        // runService() blocks until shutdown, so it lives in its own task; cancel to stop.
        serverTask = Task { try await app.runService() }
    }

    public func stop() {
        serverTask?.cancel()
        serverTask = nil
    }
}
```

Still to write: the non-streaming branch (`choices[0].message.content` plus `usage`) and `GET /v1/models`. iOS entitlement cleanup: remove `app-sandbox` and `network.server` from the iOS entitlements file. The `increased-memory-limit` and `extended-virtual-addressing` entitlements stay. Whether a Local Network permission prompt appears for a listening socket is **unverified**; test on device.

---

## 9. Build order — delta from v1 §11

| # | Task | Gate |
|---|---|---|
| **0 (new)** | **Dependency spike.** Empty package that depends on `mlx-swift-lm` 3.33.0 **and** `LocalLLMClient` (main) together, built with Xcode 27. | If SPM cannot resolve both, defer the GGUF backend and ship MLX-only first. Also confirms the deployment-target question in §1 |
| 1–5 | As v1, using §5 and §6 code | Compiles |
| **6 (changed)** | Hello-world on the real iPad, **then benchmark all three candidate models**: first-token latency, 10-minute sustained tok/s, peak memory from `ModelContainer.memory()` | **Pick the default here**, not before |
| 7–15 | As v1 | |
| **16 (new, optional)** | `FoundationModelsEngine` (§4.1), iPadOS 27 only | Compiles under `#available` |
| **17 (new, optional)** | Evaluate speculative decoding (MTP drafter). An official Gemma 4 12B drafter file is roughly 465 MB; mlx-swift-lm 3.33.0 supports MTP drafters | Only keep it if it improves sustained tok/s and still fits memory |

---

## 10. Risks (updated)

| Risk | Likelihood | Mitigation |
|---|---|---|
| mlx-swift-lm and LocalLLMClient fail to resolve together | Medium | Step 0 spike; ship MLX-only first if needed |
| Gemma 4 12B at ~7 GB triggers jetsam or throttles badly | Medium | 16k context cap, benchmark in step 6, fall back to Qwen3.5 9B or E4B |
| API names in §6 differ in 3.33.0 | Medium–High | They are marked VERIFY; fix at step 6 |
| 3.x API churn (3.33.0 lists several source-breaking changes) | Medium | Pin `.upToNextMinor`, read release notes before each bump |
| Xcode 27 SDK requirement blocks your current toolchain | Low–Medium | Step 0 |
| Speech framework changed in iPadOS 27 | Unknown | v1 §7 was **not** re-checked for iOS 27 |

---

## 11. Open questions for you

1. **App name and bundle identifier.** Your preferences forbid placeholders; `MLXChat` is a working name from v1 only. I need the real name and reverse-DNS bundle ID to finalize entitlements, `Info.plist`, and App Store prep.
2. Do you want the **stateful conversation API** (§4.2) added alongside the stateless one?
3. Do you want the optional **Foundation Models engine** (§4.1) and the Core AI benchmark in scope, or MLX plus GGUF only?

---

## 12. Sources and confidence register

**Verified directly from fetched pages:** mlx-swift-lm 3.33.0 release notes (Nov 17, 2026) and README (install snippet, `#huggingFaceLoadModelContainer`, `ChatSession`, 27.0 SDK requirement, swift-huggingface 0.9.0, swift-transformers 1.3.0).

**From search-result snippets (not fully read):** Qwen 3.8 size lineup (smallest open model 27B); Gemma 4 12B launch (June 2026) and Google's per-size memory table (12B Q4_0 ≈ 6.7 GB); `mlx-community` Gemma 4 QAT repo listing; WWDC26 Foundation Models, Core AI, `LanguageModel` protocol and MLX bridge coverage; LocalLLMClient README and issue #90; CoreML-LLM sustained-throughput table (iPhone); Hummingbird 2.25.0 reference (May 2026); third-party iPad Pro M4 16 GB estimates.

**Not verified:** actual measured tok/s for any model on an iPad Pro M4; Gemma 4 12B loading under mlx-swift-lm on iOS; `MLX.GPU` API status in mlx-swift 0.33; SpeechAnalyzer changes in iPadOS 27; Core AI vs MLX results; Hummingbird versions after 2.25.0; whether the latest LocalLLMClient resolves cleanly against mlx-swift-lm 3.33.0.

— end of v2 —
