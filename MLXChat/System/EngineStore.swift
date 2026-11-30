import Foundation
import Observation
import MLXChatCore
import MLXChatEngineMLX
import MLXChatEngineLlama

/// Owns the currently selected model and its engine. Shared by the chat UI,
/// the HTTP server, and the memory governor.
///
/// Load is single-flight: concurrent callers await the same in-flight load.
/// A generation counter invalidates stale loads so a slow load can't overwrite
/// a newer selection.
@MainActor
@Observable
final class EngineStore {
    enum LoadState: Equatable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    private struct LoadFailure: Error, Sendable {
        let message: String
    }

    var selectedModel: ModelDescriptor = ModelCatalog.default
    var loadState: LoadState = .idle

    private(set) var engine: (any LLMEngine)?

    @ObservationIgnored private var loadTask: Task<Result<any LLMEngine, LoadFailure>, Never>?
    @ObservationIgnored private var loadGeneration = 0

    func makeEngine(for descriptor: ModelDescriptor) -> any LLMEngine {
        switch descriptor.backend {
        case .mlx: return MLXEngine(descriptor: descriptor)
        case .llamaCpp: return LlamaEngine(descriptor: descriptor)
        }
    }

    func ensureLoaded() async {
        if case .ready = loadState, engine?.descriptor == selectedModel { return }
        // A failed load stays failed until the user explicitly retries or switches models.
        if case .failed = loadState { return }
        await performLoad()
    }

    /// Explicit user retry after a failure.
    func retryLoad() async {
        if case .failed = loadState { loadState = .idle }
        await performLoad()
    }

    func switchModel(to descriptor: ModelDescriptor) async {
        guard descriptor != selectedModel else { return }
        loadGeneration &+= 1          // invalidate any in-flight load
        let stale = engine
        engine = nil
        selectedModel = descriptor
        loadState = .idle
        await stale?.unload()
        await performLoad()
    }

    func unload() async {
        loadGeneration &+= 1
        await engine?.unload()
        engine = nil
        loadState = .idle
    }

    /// Engine only if already loaded; nil otherwise (never triggers a load).
    func currentEngineIfReady() -> (any LLMEngine)? {
        guard case .ready = loadState else { return nil }
        return engine
    }

    /// Engine for the HTTP server. Never triggers a load — returns nil unless ready.
    func currentEngine() async -> (any LLMEngine)? {
        currentEngineIfReady()
    }

    private func performLoad() async {
        if let loadTask {
            _ = await loadTask.value
            return
        }
        let generation = loadGeneration &+ 1
        loadGeneration = generation
        loadState = .loading
        let descriptor = selectedModel
        let newEngine = makeEngine(for: descriptor)

        let task = Task { @MainActor () -> Result<any LLMEngine, LoadFailure> in
            do {
                try await newEngine.load { [weak self] fraction in
                    let clamped = fraction.isFinite ? min(max(fraction, 0), 1) : 0
                    Task { @MainActor in self?.noteProgress(clamped, generation: generation) }
                }
                return .success(newEngine)
            } catch {
                return .failure(LoadFailure(message: error.localizedDescription))
            }
        }
        loadTask = task
        let result = await task.value
        loadTask = nil

        guard generation == loadGeneration else { return } // superseded by a newer selection
        switch result {
        case .success(let loaded):
            engine = loaded
            loadState = .ready
        case .failure(let failure):
            engine = nil
            loadState = .failed(failure.message)
        }
    }

    private func noteProgress(_ fraction: Double, generation: Int) {
        guard generation == loadGeneration, case .loading = loadState else { return }
        loadState = .downloading(fraction)
    }
}
