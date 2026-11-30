import Foundation
import Combine
import AVFoundation
import Speech

/// Fallback dictation for iPadOS 18–25 via SFSpeechRecognizer.
/// Same threading rule as SpeechAnalyzerDictation: the tap closure must not
/// be MainActor-isolated — see SpeechAnalyzerDictation for details.
@MainActor
final class SFSpeechDictation: Dictation, ObservableObject {
    @Published private(set) var transcript = ""
    @Published private(set) var isListening = false

    private let recognizer = SFSpeechRecognizer()
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() async throws {
        guard let recognizer, recognizer.isAvailable else {
            throw NSError(domain: "Dictation", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Speech recognition is not available on this device"])
        }
        let authorized = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard authorized else {
            throw NSError(domain: "Dictation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Speech recognition access denied"])
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        self.request = request

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                Task { @MainActor in
                    self.transcript = result.bestTranscription.formattedString
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                Task { @MainActor in await self.stop() }
            }
        }

        do {
            try startMic(request: request)
        } catch {
            audioEngine.inputNode.removeTap(onBus: 0)
            task?.cancel()
            self.request = nil
            self.task = nil
            throw error
        }
        isListening = true
    }

    func stop() async {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// nonisolated so the tap closure is not MainActor-isolated.
    private nonisolated func startMic(request: SFSpeechAudioBufferRecognitionRequest) throws {
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let box = RequestBox(request)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            box.request.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    /// Lets the tap closure capture the (non-Sendable) recognition request safely;
    /// the tap is the only caller and runs on the audio tap thread.
    private nonisolated final class RequestBox: @unchecked Sendable {
        let request: SFSpeechAudioBufferRecognitionRequest
        nonisolated init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }
    }
}
