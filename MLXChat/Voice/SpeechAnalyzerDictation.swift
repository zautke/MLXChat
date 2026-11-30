import Foundation
import Combine
import AVFoundation
import Speech

/// On-device dictation via SpeechAnalyzer + SpeechTranscriber (iPadOS/iOS 26+).
/// No speech-recognition permission needed — only the microphone.
///
/// Threading note: the AVAudioEngine tap block is invoked on a realtime audio
/// queue, NOT the main thread. Everything the tap touches is created inside a
/// `nonisolated` helper and captures only Sendable values. Do not capture
/// `self` or any MainActor state in the tap closure — under
/// SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor that traps at runtime
/// (dispatch_assert_queue).
@available(iOS 26.0, *)
@MainActor
final class SpeechAnalyzerDictation: Dictation {
    @Published private(set) var transcript = ""
    @Published private(set) var isListening = false

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private let audioEngine = AVAudioEngine()
    private var resultsTask: Task<Void, Never>?

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw NSError(domain: "Dictation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Microphone access denied"])
        }

        let transcriber = SpeechTranscriber(
            locale: .current,
            preset: .progressiveTranscription
        )
        try await ensureModel(for: transcriber)

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        self.transcriber = transcriber

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw NSError(domain: "Dictation", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "No compatible audio format for on-device transcription"])
        }
        self.format = format

        let (stream, builder) = AsyncStream<AnalyzerInput>.makeStream()
        self.inputBuilder = builder

        resultsTask = Task { @MainActor [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.transcript = String(result.text.characters)
                }
            } catch {
                // Stream ended or was cancelled; nothing to recover here.
            }
        }

        try await analyzer.start(inputSequence: stream)
        do {
            try startMic(format: format, builder: builder)
        } catch {
            // Don't leave a half-configured engine/tap behind.
            audioEngine.inputNode.removeTap(onBus: 0)
            builder.finish()
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            self.analyzer = nil
            self.transcriber = nil
            self.inputBuilder = nil
            throw error
        }
        isListening = true
    }

    func stop() async {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        inputBuilder?.finish()
        resultsTask?.cancel()
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        analyzer = nil
        transcriber = nil
        inputBuilder = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Installs the mic tap. `nonisolated` so the tap closure is not
    /// MainActor-isolated; captures only Sendable values.
    private nonisolated func startMic(
        format: AVAudioFormat,
        builder: AsyncStream<AnalyzerInput>.Continuation
    ) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let converter = BufferConverter(targetFormat: format)
        let inputNode = audioEngine.inputNode
        let nativeFormat = inputNode.outputFormat(forBus: 0)

        let tap: AVAudioNodeTapBlock = { buffer, _ in
            // Realtime audio thread — no MainActor access allowed here.
            if let converted = try? converter.convert(buffer) {
                builder.yield(AnalyzerInput(buffer: converted))
            }
        }

        if #available(iOS 27.0, *) {
            try inputNode.installTap(onBus: 0, bufferSize: 4096, format: nativeFormat, block: tap)
        } else {
            inputNode.installTap(onBus: 0, bufferSize: 4096, format: nativeFormat, block: tap)
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func ensureModel(for transcriber: SpeechTranscriber) async throws {
        let locale = Locale.current
        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: { $0.identifier == locale.identifier }) else {
            throw NSError(domain: "Dictation", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Locale \(locale.identifier) is not supported for on-device transcription"])
        }
        let installed = await SpeechTranscriber.installedLocales
        if installed.contains(where: { $0.identifier == locale.identifier }) { return }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }
}
