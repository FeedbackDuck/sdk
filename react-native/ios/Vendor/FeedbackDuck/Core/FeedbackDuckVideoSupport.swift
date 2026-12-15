import CoreGraphics
import Foundation

/// Where a recording started. The form hides for both, but a bubble start
/// never had the form on screen.
enum FeedbackDuckVideoSource: Sendable, Equatable {
    case form
    case bubble
}

/// Result of the consent prompt and the capture start.
enum FeedbackDuckVideoStartOutcome: Sendable, Equatable {
    case started
    /// The user tapped "Don't Allow" on the system recording alert.
    case declined
    /// `RPScreenRecorder.shared().isAvailable` is false (AirPlay, another recorder, simulator).
    case unavailable
    case failed
}

/// Why a recording stopped before the user tapped Stop.
enum FeedbackDuckVideoAutoStopReason: Sendable, Equatable {
    case cap
    case background
    case audioInterruption
    case protectedData
    case rotation
    case captureErrors
    case system

    /// True for the soft haptic that marks the 30 s cap.
    var isSoftHaptic: Bool {
        self == .cap
    }
}

/// Result of one complete recording, as the form consumes it.
enum FeedbackDuckVideoOutcome: Sendable, Equatable {
    /// Ready to attach.
    case ready(VideoClip)
    /// Over 4 MiB even after one re-encode. The form offers "Trim to the last 20 s".
    case needsTrim(VideoClip)
    case droppedTooShort
    case tooLarge
    case declined
    case unavailable
    case failed

    var clip: VideoClip? {
        switch self {
        case let .ready(clip), let .needsTrim(clip): clip
        default: nil
        }
    }
}

/// Result of one recording buffer pipeline.
enum FeedbackDuckVideoStopOutcome: Sendable, Equatable {
    case finished(VideoClip)
    case droppedTooShort
    case failed
}

/// Limits and pure rules for screen video. No ReplayKit and no AVFoundation here.
enum FeedbackDuckVideoRules {
    static let maximumDurationMs = FeedbackDuckContract.maximumVideoDurationMs
    static let maximumBytes = FeedbackDuckContract.maximumVideoBytes
    static let minimumDurationMs = 1000
    static let shortSidePx = 720
    static let targetBitrate = 1_000_000
    static let reducedBitrate = 700_000
    static let keyFrameInterval = 30
    static let maximumFramesPerSecond = 30
    static let consecutiveCaptureErrorLimit = 3
    static let trimWindowMs = 20000
    static let audioSampleRate: Double = 44100
    static let audioChannels = 1
    static let audioBitrate = 64000

    /// The entry points show only for a private repo, when the host opts in, and when
    /// ReplayKit says it can record.
    static func canRecord(fields: FeedbackDuckFields, isPublicRepo: Bool, isAvailable: Bool) -> Bool {
        guard !isPublicRepo, fields.video == .optional else { return false }
        return isAvailable
    }

    /// True when the host opted into microphone narration inside screen video on a private repo.
    static func wantsMicAudio(fields: FeedbackDuckFields, isPublicRepo: Bool) -> Bool {
        !isPublicRepo && fields.video == .optional && fields.videoAudio
    }

    /// Rounds down to whole seconds for the running timer.
    static func elapsedSeconds(durationMs: Int) -> Int {
        max(0, durationMs / 1000)
    }

    /// Timer text for the stop pill and the row. Uses the shared voice formatter so
    /// `0:07` looks the same in both places.
    static func clock(durationMs: Int) -> String {
        FeedbackDuckTranscriptMerger.formatDuration(durationMs: durationMs)
    }

    /// The 30 s cap. The session stops at or after this point.
    static func reachedCap(durationMs: Int) -> Bool {
        durationMs >= maximumDurationMs
    }

    /// A clip under one second is dropped with an inline notice.
    static func isTooShort(durationMs: Int) -> Bool {
        durationMs < minimumDurationMs
    }

    /// Start of the last 20 s of a clip, in milliseconds.
    static func trimStartMs(durationMs: Int) -> Int {
        max(0, durationMs - trimWindowMs)
    }

    /// Even width and height with the requested short side. Keeps the aspect ratio.
    static func scaledSize(for source: CGSize, shortSide: Int = shortSidePx) -> CGSize {
        let width = abs(source.width.rounded())
        let height = abs(source.height.rounded())
        guard width > 0, height > 0 else {
            return CGSize(width: CGFloat(shortSide), height: CGFloat(shortSide))
        }
        let scale = CGFloat(shortSide) / min(width, height)
        let scaledWidth = width * scale
        let scaledHeight = height * scale
        return CGSize(
            width: CGFloat(evenDimension(scaledWidth)),
            height: CGFloat(evenDimension(scaledHeight))
        )
    }

    /// H.264 requires an even width and height.
    static func evenDimension(_ value: CGFloat) -> Int {
        let rounded = Int(value.rounded())
        let clamped = max(2, rounded)
        return clamped % 2 == 0 ? clamped : clamped - 1
    }

    /// Label used in the waiting-draft panel and the issue title tail:
    /// `Screen video (0:24)`. The Worker builds the full issue title.
    static func mediaLabel(durationMs: Int) -> String {
        "Screen video (\(clock(durationMs: durationMs)))"
    }

    /// The form unlocks Preview with a video and an empty message (private repos only).
    static func messageMayBeEmpty(hasVoiceNote: Bool, hasVideo: Bool, isPublicRepo: Bool) -> Bool {
        !isPublicRepo && (hasVoiceNote || hasVideo)
    }
}

/// One step of the size guard. The order is fixed: 1 Mbps, then one 700 kbps re-encode,
/// then the "Trim to the last 20 s" offer.
enum FeedbackDuckVideoSizeGuard {
    enum Stage: Sendable, Equatable {
        case initial
        case afterReencode
        case afterTrim
    }

    enum Decision: Sendable, Equatable {
        case accept
        case reencode
        case offerTrim
        case reject
    }

    static func decision(sizeBytes: Int, stage: Stage) -> Decision {
        switch stage {
        case .initial:
            sizeBytes <= FeedbackDuckVideoRules.maximumBytes ? .accept : .reencode
        case .afterReencode:
            sizeBytes <= FeedbackDuckVideoRules.maximumBytes ? .accept : .offerTrim
        case .afterTrim:
            sizeBytes <= FeedbackDuckVideoRules.maximumBytes ? .accept : .reject
        }
    }
}

/// Temp files for recordings. A clip starts in the cache and moves into the draft
/// folder when the draft saves.
enum FeedbackDuckVideoFiles {
    static let directoryName = "FeedbackDuckVideo"

    /// `Caches/FeedbackDuckVideo` on iOS, or the temporary directory elsewhere.
    static func temporaryDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func temporaryClipURL(fileManager: FileManager = .default) -> URL {
        let directory = temporaryDirectory(fileManager: fileManager)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
            .appendingPathExtension("mp4")
    }

    /// A clip older than this is abandoned. The same value as Android `ABANDONED_TEMP_MS`.
    static let abandonedAge: TimeInterval = 60

    /// Removes clips a crash or a kill left behind. Never touches the draft folder.
    /// A clip younger than `abandonedAge` stays, because a live form or upload can own it.
    static func removeAbandonedTemporaryClips(now: Date = Date(), fileManager: FileManager = .default) {
        let directory = temporaryDirectory(fileManager: fileManager)
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return
        }
        let cutoff = now.addingTimeInterval(-abandonedAge)
        for url in contents where url.pathExtension.lowercased() == "mp4" {
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    static func size(of url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// True when the clip is still in the SDK cache folder.
    static func isTemporary(_ url: URL, fileManager: FileManager = .default) -> Bool {
        let folder = temporaryDirectory(fileManager: fileManager).standardizedFileURL.path + "/"
        return url.standardizedFileURL.path.hasPrefix(folder)
    }

    /// Deletes only SDK temp files. A draft sidecar is owned by the draft store.
    static func removeIfTemporary(_ url: URL, fileManager: FileManager = .default) {
        guard isTemporary(url, fileManager: fileManager) else { return }
        try? fileManager.removeItem(at: url)
    }
}

/// Re-encodes and trims a clip. A test uses a fake; the app uses AVFoundation.
protocol FeedbackDuckVideoTranscoding: Sendable {
    /// Writes a new clip. `lastMilliseconds` keeps only the tail of the clip.
    func transcode(_ clip: VideoClip, bitrate: Int, lastMilliseconds: Int?) async -> VideoClip?
}

/// Runs the size guard after a recording stops.
struct FeedbackDuckVideoPreparer: Sendable {
    let transcoder: any FeedbackDuckVideoTranscoding

    func prepare(_ clip: VideoClip) async -> FeedbackDuckVideoOutcome {
        switch FeedbackDuckVideoSizeGuard.decision(sizeBytes: clip.sizeBytes, stage: .initial) {
        case .accept:
            return .ready(clip)
        case .reencode:
            guard let smaller = await transcoder.transcode(
                clip,
                bitrate: FeedbackDuckVideoRules.reducedBitrate,
                lastMilliseconds: nil
            ) else {
                return .failed
            }
            return outcomeAfterReencode(smaller)
        case .offerTrim, .reject:
            return .needsTrim(clip)
        }
    }

    /// Re-encodes the last 20 s after the user taps the trim offer.
    func trim(_ clip: VideoClip) async -> FeedbackDuckVideoOutcome {
        guard let trimmed = await transcoder.transcode(
            clip,
            bitrate: FeedbackDuckVideoRules.reducedBitrate,
            lastMilliseconds: FeedbackDuckVideoRules.trimWindowMs
        ) else {
            return .failed
        }
        switch FeedbackDuckVideoSizeGuard.decision(sizeBytes: trimmed.sizeBytes, stage: .afterTrim) {
        case .accept:
            return .ready(trimmed)
        case .reencode, .offerTrim, .reject:
            return .tooLarge
        }
    }

    private func outcomeAfterReencode(_ clip: VideoClip) -> FeedbackDuckVideoOutcome {
        switch FeedbackDuckVideoSizeGuard.decision(sizeBytes: clip.sizeBytes, stage: .afterReencode) {
        case .accept:
            .ready(clip)
        case .offerTrim, .reencode, .reject:
            .needsTrim(clip)
        }
    }
}
