import AVFoundation

/// Converts PCM buffers from the mic tap to the analyzer's format.
///
/// Not thread-safe by design: each instance must be confined to a single
/// audio tap thread (one instance per tap). `@unchecked Sendable` is used so
/// the tap closure can capture it; never share an instance across taps.
nonisolated final class BufferConverter: @unchecked Sendable {
    private let targetFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?

    nonisolated init(targetFormat: AVAudioFormat) {
        self.targetFormat = targetFormat
    }

    nonisolated func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if converter == nil || sourceFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
            sourceFormat = buffer.format
        }
        guard let converter else {
            throw NSError(domain: "BufferConverter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create audio converter"])
        }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw NSError(domain: "BufferConverter", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Could not allocate output buffer"])
        }
        var error: NSError?
        var consumed = false
        converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if let error { throw error }
        return output
    }
}
