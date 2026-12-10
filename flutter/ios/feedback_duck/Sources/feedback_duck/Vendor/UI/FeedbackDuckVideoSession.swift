import Observation
import SwiftUI
import UIKit

/// Haptics for recording start, the 30 s cap, and errors.
@MainActor
protocol FeedbackDuckVideoHaptics: AnyObject {
    func playStart()
    func playSoft()
}

@MainActor
final class UIKitVideoHaptics: FeedbackDuckVideoHaptics {
    func playStart() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    func playSoft() {
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.prepare()
        generator.impactOccurred()
    }
}

/// What the form model needs from a recording session. A test uses a fake.
@MainActor
protocol FeedbackDuckVideoSessionControlling: AnyObject {
    var isAvailable: Bool { get }
    var isRecording: Bool { get }
    var isRecordingAudio: Bool { get }
    var didFallbackToMutedAudio: Bool { get }
    var elapsedSeconds: Int { get }

    func start(source: FeedbackDuckVideoSource) async
    func trim(_ clip: VideoClip) async -> FeedbackDuckVideoOutcome
    func cancel()
}

extension FeedbackDuckVideoSessionControlling {
    var isRecordingAudio: Bool {
        false
    }

    var didFallbackToMutedAudio: Bool {
        false
    }
}

/// Used when the form model has no runtime (unit tests and previews).
@MainActor
final class FeedbackDuckDisabledVideoSession: FeedbackDuckVideoSessionControlling {
    let isAvailable = false
    let isRecording = false
    let elapsedSeconds = 0

    func start(source _: FeedbackDuckVideoSource) async {}
    func trim(_: VideoClip) async -> FeedbackDuckVideoOutcome {
        .failed
    }

    func cancel() {}
}

/// Owns one recording from consent to the finished clip, and the floating stop pill.
/// The form and the bubble both enter here. The form hides while this runs, and the
/// runtime presents a fresh form with the outcome.
@MainActor
@Observable
final class FeedbackDuckVideoSession: FeedbackDuckVideoSessionControlling {
    private static var didLogMissingMicUsageKey = false

    private(set) var isAvailable: Bool
    private(set) var isRecording = false
    private(set) var isRecordingAudio = false
    private(set) var didFallbackToMutedAudio = false
    private(set) var elapsedSeconds = 0

    private let recorder: any FeedbackDuckVideoRecording
    private let preparer: FeedbackDuckVideoPreparer
    private let haptics: any FeedbackDuckVideoHaptics
    private let strings: FeedbackDuckStrings
    private let timer: any VideoRecordingTimerControlling
    private let audioSession: any FeedbackDuckAudioSessionControlling
    private let allowsRecording: @MainActor () -> Bool
    private let allowsMicAudio: @MainActor () -> Bool
    private let now: @MainActor () -> ContinuousClock.Instant
    var onOutcome: @MainActor (FeedbackDuckVideoOutcome) -> Void
    private var startedAt: ContinuousClock.Instant?
    private var stopPillWindow: FeedbackDuckRecordingWindow?
    private var isStarting = false
    private var isStopping = false
    private var requestedAudioForCurrentRun = false

    /// True while starting, capturing, or finalizing a clip.
    var isBusy: Bool {
        isRecording || isStarting || isStopping
    }

    init(
        recorder: any FeedbackDuckVideoRecording,
        transcoder: any FeedbackDuckVideoTranscoding,
        haptics: any FeedbackDuckVideoHaptics = UIKitVideoHaptics(),
        strings: FeedbackDuckStrings,
        timer: any VideoRecordingTimerControlling = RunLoopVideoRecordingTimer(),
        audioSession: any FeedbackDuckAudioSessionControlling = AVAudioSessionController(),
        allowsRecording: @escaping @MainActor () -> Bool,
        allowsMicAudio: @escaping @MainActor () -> Bool = { false },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now },
        onOutcome: @escaping @MainActor (FeedbackDuckVideoOutcome) -> Void
    ) {
        self.recorder = recorder
        preparer = FeedbackDuckVideoPreparer(transcoder: transcoder)
        self.haptics = haptics
        self.strings = strings
        self.timer = timer
        self.audioSession = audioSession
        self.allowsRecording = allowsRecording
        self.allowsMicAudio = allowsMicAudio
        self.now = now
        self.onOutcome = onOutcome
        isAvailable = recorder.isAvailable
        recorder.onAvailabilityChange = { [weak self] available in
            self?.isAvailable = available
        }
        recorder.onAutoStop = { [weak self] reason in
            self?.handleAutoStop(reason)
        }
        recorder.onCaptureFailure = { [weak self] in
            self?.handleAutoStop(.captureErrors)
        }
        FeedbackDuckVideoFiles.removeAbandonedTemporaryClips()
    }

    /// Records a clip from the form or the bubble. The caller hides the form first.
    func start(source: FeedbackDuckVideoSource) async {
        guard !isStarting else { return }
        guard canStart else {
            present(.unavailable)
            return
        }
        isStarting = true
        defer { isStarting = false }
        isStopping = false
        isRecordingAudio = false
        didFallbackToMutedAudio = false
        requestedAudioForCurrentRun = false
        // A crash or a kill can leave a half-written clip in the cache.
        FeedbackDuckVideoFiles.removeAbandonedTemporaryClips()
        if source == .form {
            // Let the full-screen form finish its dismissal so it never appears in the clip.
            try? await Task.sleep(for: .milliseconds(450))
        }
        let includeAudio = await resolveMicAudioPermission()
        requestedAudioForCurrentRun = includeAudio
        let outcome = await recorder.start(includeAudio: includeAudio)
        switch outcome {
        case .started:
            beginRunning(includeAudio: includeAudio)
        case .declined:
            present(.declined)
        case .unavailable:
            present(.unavailable)
        case .failed:
            present(.failed)
        }
    }

    /// Stops capture and hands back the clip, trimmed to fit if needed.
    func stop(reason: FeedbackDuckVideoAutoStopReason? = nil) async {
        guard isRecording, !isStopping else { return }
        isStopping = true
        if reason?.isSoftHaptic == true {
            haptics.playSoft()
        }
        timer.stop()
        elapsedSeconds = 0
        isRecording = false
        isRecordingAudio = false
        FeedbackDuck.state.isRecordingVideo = false
        FeedbackDuck.syncOverlayState()
        hideStopPill()

        let result = await recorder.stop()
        switch result {
        case let .finished(clip):
            if requestedAudioForCurrentRun, !clip.hasAudio {
                didFallbackToMutedAudio = true
            }
            let outcome = await preparer.prepare(clip)
            present(outcome)
        case .droppedTooShort:
            present(.droppedTooShort)
        case .failed:
            present(.failed)
        }
    }

    /// Rebuilds the clip from its last 20 s after the user accepts the trim offer.
    func trim(_ clip: VideoClip) async -> FeedbackDuckVideoOutcome {
        await preparer.trim(clip)
    }

    /// A user cancel deletes the temp file. A stop keeps it.
    func cancel() {
        timer.stop()
        elapsedSeconds = 0
        isRecording = false
        isRecordingAudio = false
        isStopping = false
        FeedbackDuck.state.isRecordingVideo = false
        FeedbackDuck.syncOverlayState()
        hideStopPill()
        recorder.cancel()
    }

    // MARK: - Internals

    private var canStart: Bool {
        isAvailable && !isRecording && allowsRecording()
    }

    private func resolveMicAudioPermission() async -> Bool {
        guard allowsMicAudio() else { return false }
        guard audioSession.hasMicrophoneUsageDescription else {
            if !Self.didLogMissingMicUsageKey {
                Self.didLogMissingMicUsageKey = true
                NSLog(
                    "FeedbackDuck: fields.videoAudio is enabled, but NSMicrophoneUsageDescription " +
                        "is missing from Info.plist. Recording muted."
                )
            }
            return false
        }
        let granted = await audioSession.requestRecordPermission()
        if !granted {
            didFallbackToMutedAudio = true
        }
        return granted
    }

    private func beginRunning(includeAudio: Bool) {
        isRecording = true
        isRecordingAudio = includeAudio
        startedAt = now()
        elapsedSeconds = 0
        FeedbackDuck.state.isRecordingVideo = true
        FeedbackDuck.syncOverlayState()
        haptics.playStart()
        showStopPill()
        timer.start(interval: 0.2) { [weak self] in
            self?.tick()
        }
    }

    private func tick() {
        guard let startedAt else { return }
        let elapsed = startedAt.duration(to: now())
        let milliseconds = Int(elapsed.components.seconds * 1000)
            + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        elapsedSeconds = FeedbackDuckVideoRules.elapsedSeconds(durationMs: milliseconds)
        if FeedbackDuckVideoRules.reachedCap(durationMs: milliseconds) {
            Task { [weak self] in
                await self?.stop(reason: .cap)
            }
        }
    }

    private func handleAutoStop(_ reason: FeedbackDuckVideoAutoStopReason) {
        Task { [weak self] in
            await self?.stop(reason: reason)
        }
    }

    private func present(_ outcome: FeedbackDuckVideoOutcome) {
        isStopping = false
        isRecording = false
        onOutcome(outcome)
    }

    private func showStopPill() {
        guard stopPillWindow == nil, let scene = Self.foregroundScene() else { return }
        let window = FeedbackDuckRecordingWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.isOpaque = false
        let controller = UIHostingController(
            rootView: FeedbackStopPillView(
                session: self,
                strings: strings,
                theme: FeedbackDuck.runtime?.config.theme ?? .default,
                a11yID: "feedback.video.stop"
            ) { [weak window] frame in
                window?.pillFrame = frame
            }
        )
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        window.rootViewController = controller
        window.isHidden = false
        stopPillWindow = window
    }

    private func hideStopPill() {
        stopPillWindow?.isHidden = true
        stopPillWindow?.rootViewController = nil
        stopPillWindow = nil
    }

    private static func foregroundScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
}

/// One window above the app for the stop pill. Touches outside the pill pass through.
@MainActor
final class FeedbackDuckRecordingWindow: UIWindow {
    var pillFrame: CGRect = .zero

    override var canBecomeKey: Bool {
        false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !pillFrame.isEmpty, pillFrame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

@MainActor
protocol VideoRecordingTimerControlling: AnyObject {
    func start(interval: TimeInterval, onTick: @escaping @MainActor () -> Void)
    func stop()
}

@MainActor
final class RunLoopVideoRecordingTimer: VideoRecordingTimerControlling {
    private var timer: Timer?

    func start(interval: TimeInterval, onTick: @escaping @MainActor () -> Void) {
        stop()
        let scheduled = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor in
                onTick()
            }
        }
        RunLoop.main.add(scheduled, forMode: .common)
        timer = scheduled
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
