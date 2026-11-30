import Foundation
import Hummingbird
import MLXChatCore

/// Embedded OpenAI-compatible HTTP server. Loopback-only by default.
/// iPadOS suspends the app in the background — the server lives only while the app does.
public actor ChatServer {
    private let engineProvider: @Sendable () async -> (any LLMEngine)?
    private var task: Task<Void, Never>?

    public init(engineProvider: @Sendable @escaping () async -> (any LLMEngine)?) {
        self.engineProvider = engineProvider
    }

    public func start(host: String = "127.0.0.1", port: Int = 8765) {
        guard task == nil else { return }
        task = Task { [engineProvider] in
            let router = Router()

            router.get("/healthz") { _, _ in
                "ok"
            }

            router.get("/v1/models") { _, _ in
                ModelsResponse(
                    object: "list",
                    data: ModelCatalog.all.map(ModelObject.init)
                )
            }

            router.post("/v1/chat/completions") { [engineProvider] req, ctx in
                let body: ChatCompletionRequest
                do {
                    body = try await req.decode(as: ChatCompletionRequest.self, context: ctx)
                } catch {
                    return Self.errorResponse(status: .badRequest, message: "Invalid request body: \(error.localizedDescription)", type: "invalid_request_error")
                }

                guard !body.messages.isEmpty else {
                    return Self.errorResponse(status: .badRequest, message: "`messages` must not be empty", type: "invalid_request_error")
                }
                var messages: [ChatMessage] = []
                for msg in body.messages {
                    guard let role = ChatMessage.Role(rawValue: msg.role) else {
                        return Self.errorResponse(status: .badRequest, message: "Unsupported role '\(msg.role)'. Use system, user or assistant.", type: "invalid_request_error")
                    }
                    messages.append(ChatMessage(role: role, content: msg.content))
                }

                guard let engine = await engineProvider() else {
                    return Self.errorResponse(status: .serviceUnavailable, message: "Model is not loaded. Open the app and wait for it to finish loading.", type: "service_unavailable")
                }

                var options = GenerateOptions()
                if let t = body.temperature { options.temperature = Float(t) }
                if let p = body.top_p { options.topP = Float(p) }
                if let m = body.max_tokens { options.maxTokens = max(1, min(m, 8192)) }
                if let stop = body.stop { options.stopTokens = stop.values }

                let modelID = engine.descriptor.huggingFaceRepo
                let completionID = "chatcmpl-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
                let created = Int(Date().timeIntervalSince1970)

                if body.stream == true {
                    let stream = engine.stream(messages: messages, options: options)
                    let bytes = AsyncStream<ByteBuffer>(bufferingPolicy: .bufferingNewest(16)) { continuation in
                        let task = Task {
                            let encoder = JSONEncoder()
                            func emit(_ chunk: ChatCompletionChunk) {
                                guard let data = try? encoder.encode(chunk),
                                      let line = String(data: data, encoding: .utf8) else { return }
                                continuation.yield(ByteBuffer(string: "data: \(line)\n\n"))
                            }
                            do {
                                for try await token in stream {
                                    if Task.isCancelled { break }
                                    if token.isFinal { continue }
                                    emit(ChatCompletionChunk(
                                        id: completionID, created: created, model: modelID,
                                        delta: .init(role: nil, content: token.text),
                                        finishReason: nil
                                    ))
                                }
                                emit(ChatCompletionChunk(
                                    id: completionID, created: created, model: modelID,
                                    delta: .init(role: nil, content: nil),
                                    finishReason: "stop"
                                ))
                            } catch {
                                if let data = try? encoder.encode(ErrorBody(error: .init(message: error.localizedDescription, type: "server_error"))),
                                   let line = String(data: data, encoding: .utf8) {
                                    continuation.yield(ByteBuffer(string: "data: \(line)\n\n"))
                                }
                            }
                            continuation.yield(ByteBuffer(string: "data: [DONE]\n\n"))
                            continuation.finish()
                        }
                        continuation.onTermination = { _ in task.cancel() }
                    }
                    return Response(
                        status: .ok,
                        headers: [.contentType: "text/event-stream", .cacheControl: "no-cache"],
                        body: ResponseBody(asyncSequence: bytes)
                    )
                } else {
                    do {
                        let (text, stats) = try await engine.respond(messages: messages, options: options)
                        let payload = ChatCompletionResponse(
                            id: completionID, created: created, model: modelID,
                            choices: [.init(index: 0, message: .init(role: "assistant", content: text), finish_reason: "stop")],
                            usage: .init(prompt_tokens: stats.promptTokens,
                                         completion_tokens: stats.completionTokens,
                                         total_tokens: stats.promptTokens + stats.completionTokens)
                        )
                        let data = try JSONEncoder().encode(payload)
                        return Response(
                            status: .ok,
                            headers: [.contentType: "application/json"],
                            body: ResponseBody(byteBuffer: ByteBuffer(data: data))
                        )
                    } catch {
                        return Self.errorResponse(status: .serviceUnavailable, message: error.localizedDescription, type: "server_error")
                    }
                }
            }

            let app = Application(
                router: router,
                configuration: .init(address: .hostname(host, port: port))
            )
            do {
                try await app.runService()
            } catch {
                // Server stopped or failed to bind; nothing actionable from inside the task.
            }
        }
    }

    public func stop() async {
        task?.cancel()
        task = nil
    }

    private static func errorResponse(status: HTTPResponse.Status, message: String, type: String) -> Response {
        let body = ErrorBody(error: .init(message: message, type: type))
        let data = (try? JSONEncoder().encode(body)) ?? Data()
        return Response(
            status: status,
            headers: [.contentType: "application/json"],
            body: ResponseBody(byteBuffer: ByteBuffer(data: data))
        )
    }
}

// MARK: - DTOs (OpenAI wire format)

struct ChatCompletionRequest: Codable {
    struct Msg: Codable {
        let role: String
        let content: String
    }

    /// Accepts either a single string or an array of strings (OpenAI allows both).
    struct StopSequences: Codable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let single = try? decoder.singleValueContainer().decode(String.self)
            if let single { values = [single]; return }
            values = try decoder.singleValueContainer().decode([String].self)
        }
    }

    let model: String?
    let messages: [Msg]
    let stream: Bool?
    let temperature: Double?
    let top_p: Double?
    let max_tokens: Int?
    let stop: StopSequences?
}

struct ChatCompletionResponse: Codable {
    struct Choice: Codable {
        struct Message: Codable {
            let role: String
            let content: String
        }
        let index: Int
        let message: Message
        let finish_reason: String
    }
    struct Usage: Codable {
        let prompt_tokens: Int
        let completion_tokens: Int
        let total_tokens: Int
    }
    let id: String
    let object: String = "chat.completion"
    let created: Int
    let model: String
    let choices: [Choice]
    let usage: Usage
}

struct ChatCompletionChunk: Codable {
    struct Delta: Codable {
        let role: String?
        let content: String?
    }
    struct Choice: Codable {
        let index: Int
        let delta: Delta
        let finish_reason: String?

        init(index: Int, delta: Delta, finish_reason: String?) {
            self.index = index
            self.delta = delta
            self.finish_reason = finish_reason
        }
    }
    let id: String
    let object: String = "chat.completion.chunk"
    let created: Int
    let model: String
    let choices: [Choice]

    init(id: String, created: Int, model: String, delta: Delta, finishReason: String?) {
        self.id = id
        self.created = created
        self.model = model
        self.choices = [Choice(index: 0, delta: delta, finish_reason: finishReason)]
    }
}

struct ErrorBody: Codable {
    struct Detail: Codable {
        let message: String
        let type: String
    }
    let error: Detail
}

struct ModelObject: Codable {
    let id: String
    let object: String = "model"
    let created: Int
    let owned_by: String

    init(_ descriptor: ModelDescriptor) {
        self.id = descriptor.huggingFaceRepo
        self.created = 1_700_000_000
        self.owned_by = "mlxchat"
    }
}

struct ModelsResponse: Codable, ResponseEncodable {
    let object: String
    let data: [ModelObject]
}
