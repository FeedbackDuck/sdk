@preconcurrency import AVFoundation
import CoreMedia
import Foundation

protocol FeedbackDuckRecordingEngine: AnyObject, Sendable {
    func prepareFormat() throws -> AVAudioFormat
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat
    func stop()
}

enum VoiceRecorderEngineError: Error {
    case invalidInputFormat
}

final class AVAudioEngineRecorder: FeedbackDuckRecordingEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var preparedFormat: AVAudioFormat?
    private var configObserver: NSObjectProtocol?
    private let onConfigurationChange: (@Sendable () -> Void)?

    init(onConfigurationChange: (@Sendable () -> Void)? = nil) {
        self.onConfigurationChange = onConfigurationChange
    }

    deinit {
        stop()
    }

    func prepareFormat() throws -> AVAudioFormat {
        stop()
        let audioEngine = AVAudioEngine()
        let format = audioEngine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw VoiceRecorderEngineError.invalidInputFormat
        }
        audioEngine.prepare()
        lock.withLock {
            engine = audioEngine
            preparedFormat = format
        }
        return format
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat {
        let prepared: (AVAudioEngine, AVAudioFormat)? = lock.withLock {
            if let engine, let preparedFormat {
                return (engine, preparedFormat)
            }
            return nil
        }
        let audioEngine: AVAudioEngine
        let format: AVAudioFormat
        if let prepared {
            (audioEngine, format) = prepared
        } else {
            stop()
            let newEngine = AVAudioEngine()
            let newFormat = newEngine.inputNode.outputFormat(forBus: 0)
            guard newFormat.channelCount > 0, newFormat.sampleRate > 0 else {
                throw VoiceRecorderEngineError.invalidInputFormat
            }
            newEngine.prepare()
            audioEngine = newEngine
            format = newFormat
        }
        let inputNode = audioEngine.inputNode
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            onBuffer(buffer)
        }
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            stop()
            throw error
        }
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: nil
        ) { [weak self] _ in
            self?.onConfigurationChange?()
        }
        lock.withLock {
            engine = audioEngine
            preparedFormat = format
            configObserver = observer
        }
        return format
    }

    func stop() {
        let (activeEngine, observer) = lock.withLock {
            let current = (engine, configObserver)
            engine = nil
            preparedFormat = nil
            configObserver = nil
            return current
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
        }
    }
}

struct AudioWriterResult: Sendable, Equatable {
    let data: Data
    let durationMs: Int?
}

protocol FeedbackDuckAudioWriting: AnyObject, Sendable {
    func open(url: URL, inputFormat: AVAudioFormat) throws
    func write(_ buffer: AVAudioPCMBuffer)
    func finish() async throws -> AudioWriterResult
    func cancel()
}

/// Writes mono 24 kbps AAC-LC `.m4a` files via `AVAssetWriter` on a dedicated serial queue.
final class AVAssetWriterAACWriter: FeedbackDuckAudioWriting, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.eslamx.feedbackduck.audio-writer")
    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var pcmFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var sourceFormatDesc: CMAudioFormatDescription?
    private var fileURL: URL?
    private var currentPTS: CMTime = .zero
    private var pendingBuffers: [AVAudioPCMBuffer] = []
    private var writeFailed = false
    private var isFinishing = false
    private var finishContinuation: CheckedContinuation<AudioWriterResult, any Error>?

    static var aacSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24000.0,
            AVNumberOfChannelsKey: 1,
            // swiftlint:disable:next trailing_comma
            AVEncoderBitRateKey: 24000,
        ]
    }

    func open(url: URL, inputFormat: AVAudioFormat) throws {
        try queue.sync {
            resetInternalState(removeExistingFile: true)
            guard let targetPCMFormat = AVAudioFormat(
                      commonFormat: .pcmFormatInt16,
                      sampleRate: inputFormat.sampleRate,
                      channels: 1,
                      interleaved: true
                  ),
                  let formatDesc = AudioBufferCopy.makeFormatDescription(from: targetPCMFormat)
            else {
                throw VoiceRecorderEngineError.invalidInputFormat
            }
            let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: Self.aacSettings,
                sourceFormatHint: formatDesc
            )
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else {
                throw VoiceRecorderEngineError.invalidInputFormat
            }
            writer.add(input)
            guard writer.startWriting() else {
                throw writer.error ?? VoiceRecorderEngineError.invalidInputFormat
            }
            writer.startSession(atSourceTime: .zero)
            assetWriter = writer
            audioInput = input
            pcmFormat = targetPCMFormat
            converter = inputFormat == targetPCMFormat
                ? nil
                : AVAudioConverter(from: inputFormat, to: targetPCMFormat)
            sourceFormatDesc = formatDesc
            fileURL = url
            currentPTS = .zero
            input.requestMediaDataWhenReady(on: queue) { [weak self] in
                self?.drainPendingBuffers()
            }
        }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard let copied = AudioBufferCopy.copyPCMBuffer(buffer) else { return }
        queue.async { [weak self] in
            guard let self, !isFinishing, !writeFailed, assetWriter != nil else { return }
            pendingBuffers.append(copied)
            drainPendingBuffers()
        }
    }

    func finish() async throws -> AudioWriterResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: AudioWriterResult(data: Data(), durationMs: 0))
                    return
                }
                guard !isFinishing, assetWriter != nil, audioInput != nil else {
                    continuation.resume(throwing: VoiceRecorderEngineError.invalidInputFormat)
                    return
                }
                isFinishing = true
                finishContinuation = continuation
                drainPendingBuffers()
            }
        }
    }

    func cancel() {
        queue.async { [weak self] in
            self?.cancelInternal()
        }
    }

    private func drainPendingBuffers() {
        guard let writer = assetWriter, let input = audioInput else { return }
        if writer.status == .failed || writer.status == .cancelled {
            writeFailed = true
            pendingBuffers.removeAll()
        }
        while !writeFailed, !pendingBuffers.isEmpty, input.isReadyForMoreMediaData {
            let next = pendingBuffers.removeFirst()
            guard appendBuffer(next, to: input) else {
                writeFailed = true
                pendingBuffers.removeAll()
                break
            }
        }
        if writeFailed, isFinishing {
            completeWithFailure(writer.error ?? VoiceRecorderEngineError.invalidInputFormat)
        } else if isFinishing, pendingBuffers.isEmpty {
            completeWriting(writer: writer, input: input)
        }
    }

    private func convertToTargetPCM(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let targetFormat = pcmFormat else { return nil }
        if buffer.format == targetFormat {
            return buffer
        }
        if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != targetFormat {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
        }
        guard let activeConverter = converter else { return nil }
        let ratio = targetFormat.sampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return nil
        }
        var conversionError: NSError?
        var provided = false
        let status = activeConverter.convert(to: converted, error: &conversionError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, conversionError == nil, converted.frameLength > 0 else {
            return nil
        }
        return converted
    }

    private func appendBuffer(_ buffer: AVAudioPCMBuffer, to input: AVAssetWriterInput) -> Bool {
        guard let pcmBuffer = convertToTargetPCM(buffer),
              let sampleBuffer = AudioBufferCopy.makeSampleBuffer(
                  from: pcmBuffer,
                  presentationTime: currentPTS,
                  formatDescription: sourceFormatDesc
              ), input.append(sampleBuffer)
        else {
            return false
        }
        let duration = CMTime(
            value: CMTimeValue(pcmBuffer.frameLength),
            timescale: CMTimeScale(max(1, Int32(pcmBuffer.format.sampleRate.rounded())))
        )
        currentPTS = CMTimeAdd(currentPTS, duration)
        return true
    }

    private func completeWriting(writer: AVAssetWriter, input: AVAssetWriterInput) {
        guard let continuation = finishContinuation else { return }
        finishContinuation = nil
        let url = fileURL
        input.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self else {
                if let url {
                    try? FileManager.default.removeItem(at: url)
                }
                continuation.resume(throwing: VoiceRecorderEngineError.invalidInputFormat)
                return
            }
            queue.async {
                let error = self.assetWriter?.error
                let status = self.assetWriter?.status
                let seconds = CMTimeGetSeconds(self.currentPTS)
                let writtenDurationMs = seconds.isFinite ? max(0, Int((seconds * 1000).rounded())) : 0
                self.resetInternalState(removeExistingFile: false)
                guard status == .completed, let url else {
                    if let url {
                        try? FileManager.default.removeItem(at: url)
                    }
                    continuation.resume(throwing: error ?? VoiceRecorderEngineError.invalidInputFormat)
                    return
                }
                let result: AudioWriterResult
                do {
                    let data = try Data(contentsOf: url)
                    result = AudioWriterResult(data: data, durationMs: writtenDurationMs)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(throwing: error)
                    return
                }
                // Remove the scratch file before the awaiting task resumes. A caller that
                // checks the path right after `finish()` must never see a leftover file.
                try? FileManager.default.removeItem(at: url)
                continuation.resume(returning: result)
            }
        }
    }

    private func completeWithFailure(_ error: any Error) {
        let continuation = finishContinuation
        finishContinuation = nil
        assetWriter?.cancelWriting()
        resetInternalState(removeExistingFile: true)
        continuation?.resume(throwing: error)
    }

    private func cancelInternal() {
        let continuation = finishContinuation
        finishContinuation = nil
        assetWriter?.cancelWriting()
        resetInternalState(removeExistingFile: true)
        continuation?.resume(throwing: CancellationError())
    }

    private func resetInternalState(removeExistingFile: Bool) {
        let oldURL = fileURL
        assetWriter = nil
        audioInput = nil
        pcmFormat = nil
        converter = nil
        sourceFormatDesc = nil
        fileURL = nil
        currentPTS = .zero
        pendingBuffers.removeAll()
        writeFailed = false
        isFinishing = false
        if removeExistingFile, let oldURL {
            try? FileManager.default.removeItem(at: oldURL)
        }
    }
}
