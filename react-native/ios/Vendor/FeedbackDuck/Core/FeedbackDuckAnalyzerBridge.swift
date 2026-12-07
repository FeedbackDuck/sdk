import AVFoundation
import Foundation

/// No-op transcriber used below iOS 26 or when Speech is unavailable.
struct AudioOnlyTranscriber: Transcriber {
    func requestPermissionIfNeeded() async -> Bool {
        true
    }

    func isLocaleSupported() async -> Bool {
        false
    }

    func start(
        tapFormat _: AVAudioFormat?,
        onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void,
        onTranscript _: @escaping @Sendable (TranscriptSegment) -> Void
    ) async -> Bool {
        onAssetState(.unavailable)
        return false
    }

    func feed(_: AVAudioPCMBuffer) {}
    func finish() async {}
    func cancel() async {}
}

#if canImport(Speech)
    import Speech

    @available(iOS 26, *)
    final class AnalyzerInputBridge: @unchecked Sendable {
        let stream: AsyncStream<AnalyzerInput>
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let queue = DispatchQueue(label: "com.eslamx.feedbackduck.transcriber-bridge")
        private let lock = NSLock()
        private let targetFormat: AVAudioFormat?
        private var converter: AVAudioConverter?
        private var isClosed = false
        private var isCancelled = false

        init(sourceFormat: AVAudioFormat?, targetFormat: AVAudioFormat?) {
            var capturedContinuation: AsyncStream<AnalyzerInput>.Continuation!
            stream = AsyncStream<AnalyzerInput> { continuation in
                capturedContinuation = continuation
            }
            continuation = capturedContinuation
            self.targetFormat = targetFormat
            if let sourceFormat, let targetFormat, sourceFormat != targetFormat {
                converter = AVAudioConverter(from: sourceFormat, to: targetFormat)
            }
        }

        func yield(_ buffer: AVAudioPCMBuffer) {
            let closed = lock.withLock { isClosed }
            guard !closed, let copied = AudioBufferCopy.copyPCMBuffer(buffer) else { return }
            queue.async { [weak self] in
                self?.processCopiedBuffer(copied)
            }
        }

        func finish(immediately: Bool) {
            let shouldFinish = lock.withLock { () -> Bool in
                guard !isClosed else { return false }
                isClosed = true
                if immediately {
                    isCancelled = true
                }
                return true
            }
            guard shouldFinish else { return }
            if immediately {
                continuation.finish()
            } else {
                queue.async { [continuation] in
                    continuation.finish()
                }
            }
        }

        private func processCopiedBuffer(_ copied: AVAudioPCMBuffer) {
            let cancelled = lock.withLock { isCancelled }
            guard !cancelled else { return }
            if let converted = Self.convertIfNeeded(
                buffer: copied,
                targetFormat: targetFormat,
                converter: &converter
            ) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }

        private static func convertIfNeeded(
            buffer: AVAudioPCMBuffer,
            targetFormat: AVAudioFormat?,
            converter: inout AVAudioConverter?
        ) -> AVAudioPCMBuffer? {
            guard buffer.frameLength > 0 else { return nil }
            let outputFormat = targetFormat ?? buffer.format
            if buffer.format == outputFormat {
                return buffer
            }
            if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != outputFormat {
                converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            }
            guard let converter else { return nil }
            let ratio = outputFormat.sampleRate / max(1, buffer.format.sampleRate)
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
                return nil
            }
            var error: NSError?
            var provided = false
            let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, error == nil, outBuffer.frameLength > 0 else {
                return nil
            }
            return outBuffer
        }
    }
#endif
