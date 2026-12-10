@testable import FeedbackDuck
import Foundation
import Testing

// MARK: - Fakes

@MainActor
final class FakeVideoRecorder: FeedbackDuckVideoRecording {
    var isAvailable = true
    var onAvailabilityChange: (@MainActor (Bool) -> Void)?
    var onAutoStop: (@MainActor (FeedbackDuckVideoAutoStopReason) -> Void)?
    var onCaptureFailure: (@MainActor () -> Void)?

    var startOutcome: FeedbackDuckVideoStartOutcome = .started
    var stopResult: FeedbackDuckVideoStopOutcome = .failed
    private(set) var startCalls = 0
    private(set) var lastIncludeAudio: Bool?
    private(set) var stopCalls = 0
    private(set) var cancelCalls = 0

    func start(includeAudio: Bool) async -> FeedbackDuckVideoStartOutcome {
        startCalls += 1
        lastIncludeAudio = includeAudio
        return startOutcome
    }

    func stop() async -> FeedbackDuckVideoStopOutcome {
        stopCalls += 1
        return stopResult
    }

    func cancel() {
        cancelCalls += 1
    }
}

final class FakeVideoTranscoder: FeedbackDuckVideoTranscoding, @unchecked Sendable {
    private let lock = NSLock()
    var fullResult: VideoClip?
    var trimResult: VideoClip?
    private var recordedBitrates: [Int] = []
    private var recordedWindows: [Int?] = []

    func transcode(_: VideoClip, bitrate: Int, lastMilliseconds: Int?) async -> VideoClip? {
        lock.withLock {
            recordedBitrates.append(bitrate)
            recordedWindows.append(lastMilliseconds)
        }
        return lastMilliseconds == nil ? fullResult : trimResult
    }

    var bitrates: [Int] {
        lock.withLock { recordedBitrates }
    }

    var windows: [Int?] {
        lock.withLock { recordedWindows }
    }
}

@MainActor
final class FakeVideoTimer: VideoRecordingTimerControlling {
    private var tickHandler: (@MainActor () -> Void)?
    private(set) var isRunning = false

    func start(interval _: TimeInterval, onTick: @escaping @MainActor () -> Void) {
        tickHandler = onTick
        isRunning = true
    }

    func stop() {
        isRunning = false
        tickHandler = nil
    }

    func fireTick() {
        tickHandler?()
    }
}

@MainActor
final class FakeVideoHaptics: FeedbackDuckVideoHaptics {
    private(set) var startCalls = 0
    private(set) var softCalls = 0

    func playStart() {
        startCalls += 1
    }

    func playSoft() {
        softCalls += 1
    }
}

@MainActor
final class FakeVideoSession: FeedbackDuckVideoSessionControlling {
    var isAvailable = true
    var isRecording = false
    var elapsedSeconds = 0
    var trimOutcome: FeedbackDuckVideoOutcome = .failed
    private(set) var startSources: [FeedbackDuckVideoSource] = []
    private(set) var trimCalls: [VideoClip] = []
    private(set) var cancelCalls = 0

    func start(source: FeedbackDuckVideoSource) async {
        startSources.append(source)
    }

    func trim(_ clip: VideoClip) async -> FeedbackDuckVideoOutcome {
        trimCalls.append(clip)
        return trimOutcome
    }

    func cancel() {
        cancelCalls += 1
    }
}

/// Keeps real sidecar files in a per-test folder.
final class FakeDraftClips: FeedbackDuckDraftClipStoring, @unchecked Sendable {
    let directory: URL

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-duck-draft-clips-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func store(_ source: URL) throws -> String? {
        let name = "\(UUID().uuidString.lowercased()).mp4"
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent(name))
        return name
    }

    func url(for name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }
}

// MARK: - Helpers

enum VideoTests {
    /// A real temp file with fake size metadata. The size guard reads `sizeBytes`.
    static func makeClip(durationMs: Int = 4000, sizeBytes: Int = 512, hasAudio: Bool = false) throws -> VideoClip {
        let url = FeedbackDuckVideoFiles.temporaryClipURL()
        try Data(repeating: 0xAB, count: max(8, min(sizeBytes, 4096))).write(to: url)
        return VideoClip(fileURL: url, durationMs: durationMs, sizeBytes: sizeBytes, hasAudio: hasAudio)
    }

    static func report(clip: VideoClip, reportId: String = "video-report") throws -> FeedbackReport {
        try FeedbackReport.make(
            appId: "demo-ios",
            type: .bug,
            title: nil,
            message: "Video report",
            email: nil,
            isPublicRepo: false,
            videoClip: clip,
            diagnostics: UploadFixtures.diagnostics,
            installId: UploadFixtures.installId,
            reportId: reportId
        )
    }

    @MainActor
    static func makeSession(recorder: FakeVideoRecorder, box: VideoOutcomeBox) -> FeedbackDuckVideoSession {
        let clock = VideoClockBox()
        return FeedbackDuckVideoSession(
            recorder: recorder,
            transcoder: FakeVideoTranscoder(),
            haptics: FakeVideoHaptics(),
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: FakeVideoTimer(),
            allowsRecording: { true },
            now: { clock.now },
            onOutcome: { box.outcome = $0 }
        )
    }
}

@MainActor
final class VideoOutcomeBox {
    var outcome: FeedbackDuckVideoOutcome?
}

@MainActor
final class VideoClockBox {
    var now = ContinuousClock.now
}
