import AVFoundation
import Foundation

/// AVFoundation transcoder used by the size guard. It never runs on the main thread.
final class FeedbackDuckVideoTranscoder: FeedbackDuckVideoTranscoding {
    func transcode(
        _ clip: VideoClip,
        bitrate: Int,
        lastMilliseconds: Int?
    ) async -> VideoClip? {
        let source = clip.fileURL
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: Self.run(
                        source: source,
                        bitrate: bitrate,
                        lastMilliseconds: lastMilliseconds
                    )
                )
            }
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func run(source: URL, bitrate: Int, lastMilliseconds: Int?) -> VideoClip? {
        let asset = AVURLAsset(url: source)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let assetDurationMs = max(0, Int(CMTimeGetSeconds(asset.duration) * 1000))
        guard assetDurationMs > 0 else { return nil }

        let startMs = lastMilliseconds.map { max(0, assetDurationMs - $0) } ?? 0
        let startTime = CMTime(value: CMTimeValue(startMs), timescale: 1000)
        let endTime = CMTime(value: CMTimeValue(assetDurationMs), timescale: 1000)
        let timeRange = CMTimeRange(start: startTime, end: endTime)

        let outputURL = FeedbackDuckVideoFiles.temporaryClipURL()
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let readerOutput = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(readerOutput)

        let audioTrack = asset.tracks(withMediaType: .audio).first
        var audioReaderOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let candidate = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM]
            )
            if reader.canAdd(candidate) {
                reader.add(candidate)
                audioReaderOutput = candidate
            }
        }
        reader.timeRange = timeRange
        guard reader.startReading() else { return nil }
        defer {
            if reader.status == .reading {
                reader.cancelReading()
            }
        }

        // The SDK writer always writes identity-orientation frames, so the natural size
        // is already upright. Do not apply `preferredTransform` or it rotates twice.
        let scaled = FeedbackDuckVideoRules.scaledSize(for: track.naturalSize)
        guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else { return nil }
        writer.shouldOptimizeForNetworkUse = true
        // swiftlint:disable trailing_comma
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(scaled.width),
            AVVideoHeightKey: Int(scaled.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: FeedbackDuckVideoRules.keyFrameInterval,
            ],
        ]
        // swiftlint:enable trailing_comma
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        writer.add(input)

        var audioWriterInput: AVAssetWriterInput?
        if audioReaderOutput != nil {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: FeedbackDuckVideoRules.audioSampleRate,
                AVNumberOfChannelsKey: FeedbackDuckVideoRules.audioChannels,
                // swiftlint:disable:next trailing_comma
                AVEncoderBitRateKey: FeedbackDuckVideoRules.audioBitrate,
            ]
            let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            candidate.expectsMediaDataInRealTime = false
            if writer.canAdd(candidate) {
                writer.add(candidate)
                audioWriterInput = candidate
            } else {
                audioReaderOutput = nil
            }
        }

        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        let pumpContext = TranscoderPumpContext(
            writer: writer,
            videoOutput: readerOutput,
            videoInput: input,
            audioOutput: audioReaderOutput,
            audioInput: audioWriterInput,
            startTime: startTime
        )
        let pumpResult = pumpTracks(pumpContext)

        if reader.status == .reading {
            reader.cancelReading()
        }
        guard pumpResult.completed else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        let finished = waitForFinish(writer)
        guard finished, writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: outputURL.path))?[.size] as? NSNumber)?.intValue
        let durationMs = max(0, assetDurationMs - startMs)
        guard let size, size > 0, durationMs > 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        return VideoClip(
            fileURL: outputURL,
            durationMs: durationMs,
            sizeBytes: size,
            hasAudio: pumpResult.wroteAudio
        )
    }

    /// Pumps video and optional audio concurrently via `requestMediaDataWhenReady` on one serial
    /// queue so multi-track AVAssetWriter interleaving never deadlocks.
    private static func pumpTracks(_ context: TranscoderPumpContext) -> TranscoderPumpResult {
        let queue = DispatchQueue(label: "com.eslamx.feedbackduck.video-transcode")
        let group = DispatchGroup()
        let videoState = TranscoderTrackPumpState()
        let audioState = TranscoderTrackPumpState()

        schedulePump(
            writer: context.writer,
            output: context.videoOutput,
            input: context.videoInput,
            startTime: context.startTime,
            state: videoState,
            queue: queue,
            group: group
        )
        if let audioOutput = context.audioOutput, let audioInput = context.audioInput {
            schedulePump(
                writer: context.writer,
                output: audioOutput,
                input: audioInput,
                startTime: context.startTime,
                state: audioState,
                queue: queue,
                group: group
            )
        }
        let completed = group.wait(timeout: .now() + 30) == .success
        let wroteAudio = completed ? queue.sync { audioState.wroteSample } : false
        return TranscoderPumpResult(completed: completed, wroteAudio: wroteAudio)
    }

    // swiftlint:disable:next function_parameter_count
    private static func schedulePump(
        writer: AVAssetWriter,
        output: AVAssetReaderTrackOutput,
        input: AVAssetWriterInput,
        startTime: CMTime,
        state: TranscoderTrackPumpState,
        queue: DispatchQueue,
        group: DispatchGroup
    ) {
        group.enter()
        input.requestMediaDataWhenReady(on: queue) {
            while !state.done, input.isReadyForMoreMediaData {
                if writer.status != .writing {
                    state.done = true
                    input.markAsFinished()
                    group.leave()
                    return
                }
                guard let sample = output.copyNextSampleBuffer() else {
                    state.done = true
                    input.markAsFinished()
                    group.leave()
                    return
                }
                guard let retimed = retime(sample, subtracting: startTime) else { continue }
                if input.append(retimed) {
                    state.wroteSample = true
                }
            }
        }
    }

    /// Counts `offset` in device uptime for one semaphore wait, then frees the semaphore.
    private static func waitForFinish(_ writer: AVAssetWriter) -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        return semaphore.wait(timeout: .now() + 30) == .success
    }

    /// Moves a sample to start at zero after a trim. `nil` drops an unusable sample.
    private static func retime(_ sample: CMSampleBuffer, subtracting offset: CMTime) -> CMSampleBuffer? {
        guard offset > .zero else { return sample }
        var count = 0
        CMSampleBufferGetSampleTimingInfoArray(
            sample,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &count
        )
        guard count > 0 else { return sample }
        var timing = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(),
            count: count
        )
        guard CMSampleBufferGetSampleTimingInfoArray(
            sample,
            entryCount: count,
            arrayToFill: &timing,
            entriesNeededOut: &count
        ) == noErr else {
            return nil
        }
        for index in timing.indices {
            if timing[index].presentationTimeStamp.isValid {
                let shifted = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
                timing[index].presentationTimeStamp = shifted < .zero ? .zero : shifted
            }
            if timing[index].decodeTimeStamp.isValid {
                let shifted = CMTimeSubtract(timing[index].decodeTimeStamp, offset)
                timing[index].decodeTimeStamp = shifted < .zero ? .zero : shifted
            }
        }
        var output: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sample,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timing,
            sampleBufferOut: &output
        )
        return status == noErr ? output : nil
    }
}

private struct TranscoderPumpContext: @unchecked Sendable {
    let writer: AVAssetWriter
    let videoOutput: AVAssetReaderTrackOutput
    let videoInput: AVAssetWriterInput
    let audioOutput: AVAssetReaderTrackOutput?
    let audioInput: AVAssetWriterInput?
    let startTime: CMTime
}

private final class TranscoderTrackPumpState: @unchecked Sendable {
    var done = false
    var wroteSample = false
}

private struct TranscoderPumpResult {
    let completed: Bool
    let wroteAudio: Bool
}
