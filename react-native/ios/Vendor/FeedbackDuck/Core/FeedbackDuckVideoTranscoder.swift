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
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        while let sample = readerOutput.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData {
                if writer.status != .writing {
                    break
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard writer.status == .writing else { break }
            guard let retimed = retime(sample, subtracting: startTime) else { continue }
            input.append(retimed)
        }

        if reader.status == .reading {
            reader.cancelReading()
        }
        input.markAsFinished()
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
        return VideoClip(fileURL: outputURL, durationMs: durationMs, sizeBytes: size)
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
                timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
            }
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, offset)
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
