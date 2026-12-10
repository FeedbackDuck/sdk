import AVFoundation
import Foundation

/// Serial AVAssetWriter pipeline. Every buffer and every state change hops onto one
/// queue, so the writer never runs two appends at once.
final class FeedbackDuckVideoAssetWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.eslamx.feedbackduck.video-writer")
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var includeAudio = false
    private var didWriteAudio = false
    private var outputURL: URL?
    private var firstPresentation: CMTime?
    private var lastPresentation: CMTime?

    /// Drops the previous session and makes the next start clean.
    func reset(includeAudio: Bool = false) async {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                input?.markAsFinished()
                audioInput?.markAsFinished()
                writer?.cancelWriting()
                if let outputURL {
                    try? FileManager.default.removeItem(at: outputURL)
                }
                clear()
                self.includeAudio = includeAudio
                continuation.resume()
            }
        }
    }

    /// Appends one ReplayKit video buffer. A buffer that arrives before the writer starts
    /// starts the writer, and a busier encoder drops the frame.
    func append(_ sampleBuffer: CMSampleBuffer) {
        queue.async { [weak self] in
            self?.appendOnQueue(sampleBuffer)
        }
    }

    /// Appends one ReplayKit microphone audio buffer once the writer session has started.
    /// Early buffers before the first video frame are dropped so both tracks share one anchor.
    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        queue.async { [weak self] in
            self?.appendAudioOnQueue(sampleBuffer)
        }
    }

    func finish() async -> FeedbackDuckVideoStopOutcome {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: .failed)
                    return
                }
                continuation.resume(returning: finishOnQueue())
            }
        }
    }

    func cancel() {
        queue.async { [weak self] in
            guard let self else { return }
            input?.markAsFinished()
            audioInput?.markAsFinished()
            writer?.cancelWriting()
            if let outputURL {
                try? FileManager.default.removeItem(at: outputURL)
            }
            clear()
        }
    }

    // MARK: - Queue work

    private func appendOnQueue(_ sampleBuffer: CMSampleBuffer) {
        let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard presentation.isValid, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        if writer == nil, !startWriter(pixelBuffer: pixelBuffer, presentation: presentation) {
            return
        }
        guard let input, let writer, writer.status == .writing else { return }
        // Drop frames while the encoder is busy. Real-time capture must never block.
        guard input.isReadyForMoreMediaData, input.append(sampleBuffer) else { return }
        if firstPresentation == nil {
            firstPresentation = presentation
        }
        lastPresentation = presentation
    }

    private func appendAudioOnQueue(_ sampleBuffer: CMSampleBuffer) {
        guard includeAudio,
              let audioInput,
              let writer,
              writer.status == .writing,
              let firstPresentation
        else { return }
        let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard presentation.isValid,
              presentation >= firstPresentation,
              audioInput.isReadyForMoreMediaData,
              audioInput.append(sampleBuffer)
        else { return }
        didWriteAudio = true
        if let currentLast = lastPresentation {
            if presentation > currentLast {
                lastPresentation = presentation
            }
        } else {
            lastPresentation = presentation
        }
    }

    private func startWriter(pixelBuffer: CVImageBuffer, presentation: CMTime) -> Bool {
        let size = CGSize(
            width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)),
            height: CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        )
        let scaled = FeedbackDuckVideoRules.scaledSize(for: size)
        let url = FeedbackDuckVideoFiles.temporaryClipURL()
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        // `moov` goes at the front, so a partial download plays before the file ends.
        writer.shouldOptimizeForNetworkUse = true

        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: FeedbackDuckVideoRules.targetBitrate,
            AVVideoMaxKeyFrameIntervalKey: FeedbackDuckVideoRules.keyFrameInterval,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            // swiftlint:disable:next trailing_comma
            AVVideoExpectedSourceFrameRateKey: FeedbackDuckVideoRules.maximumFramesPerSecond,
        ]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(scaled.width),
            AVVideoHeightKey: Int(scaled.height),
            // swiftlint:disable:next trailing_comma
            AVVideoCompressionPropertiesKey: compression,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        writer.add(input)

        var micInput: AVAssetWriterInput?
        if includeAudio {
            let candidate = makeAudioInput()
            if writer.canAdd(candidate) {
                writer.add(candidate)
                micInput = candidate
            }
        }

        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        // ReplayKit timestamps come from the host clock, so the session starts at the
        // first buffer and not at zero.
        writer.startSession(atSourceTime: presentation)

        self.writer = writer
        self.input = input
        audioInput = micInput
        outputURL = url
        return true
    }

    private func finishOnQueue() -> FeedbackDuckVideoStopOutcome {
        guard let writer, let input, let outputURL, writer.status == .writing else {
            clear()
            return .failed
        }
        let wroteAudio = didWriteAudio
        if audioInput == nil, let lastPresentation {
            writer.endSession(atSourceTime: lastPresentation)
        }
        input.markAsFinished()
        audioInput?.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }

        // finishWriting runs its block on its own queue. Wait with a bound so a stuck
        // encoder cannot freeze the app.
        let deadline = DispatchTime.now() + 15
        guard semaphore.wait(timeout: deadline) == .success, writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            clear()
            return .failed
        }

        let durationMs = durationMilliseconds()
        let size = FeedbackDuckVideoFiles.size(of: outputURL)
        clear()
        guard durationMs > 0, size > 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            return .failed
        }
        guard !FeedbackDuckVideoRules.isTooShort(durationMs: durationMs) else {
            try? FileManager.default.removeItem(at: outputURL)
            return .droppedTooShort
        }
        return .finished(
            VideoClip(
                fileURL: outputURL,
                durationMs: min(durationMs, FeedbackDuckVideoRules.maximumDurationMs),
                sizeBytes: size,
                hasAudio: wroteAudio
            )
        )
    }

    private func durationMilliseconds() -> Int {
        guard let firstPresentation, let lastPresentation else { return 0 }
        let seconds = CMTimeGetSeconds(CMTimeSubtract(lastPresentation, firstPresentation))
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int((seconds * 1000).rounded())
    }

    private func makeAudioInput() -> AVAssetWriterInput {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: FeedbackDuckVideoRules.audioSampleRate,
            AVNumberOfChannelsKey: FeedbackDuckVideoRules.audioChannels,
            // swiftlint:disable:next trailing_comma
            AVEncoderBitRateKey: FeedbackDuckVideoRules.audioBitrate,
        ]
        let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        candidate.expectsMediaDataInRealTime = true
        return candidate
    }

    private func clear() {
        writer = nil
        input = nil
        audioInput = nil
        includeAudio = false
        didWriteAudio = false
        outputURL = nil
        firstPresentation = nil
        lastPresentation = nil
    }
}
