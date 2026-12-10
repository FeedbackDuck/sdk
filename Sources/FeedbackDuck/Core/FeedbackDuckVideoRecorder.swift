import AVFoundation
import Foundation
import ReplayKit
import UIKit

/// Seam for the screen recorder so the flow tests never start ReplayKit.
@MainActor
protocol FeedbackDuckVideoRecording: AnyObject {
    var isAvailable: Bool { get }
    var onAvailabilityChange: (@MainActor (Bool) -> Void)? { get set }
    /// The system stopped the capture, or an interruption asked for a stop and keep.
    var onAutoStop: (@MainActor (FeedbackDuckVideoAutoStopReason) -> Void)? { get set }
    /// Three capture errors in a row. Stop and keep.
    var onCaptureFailure: (@MainActor () -> Void)? { get set }

    func start(includeAudio: Bool) async -> FeedbackDuckVideoStartOutcome
    func stop() async -> FeedbackDuckVideoStopOutcome
    func cancel()
}

extension FeedbackDuckVideoRecording {
    func start() async -> FeedbackDuckVideoStartOutcome {
        await start(includeAudio: false)
    }
}

/// ReplayKit app capture into H.264 MP4.
///
/// Source:
/// https://developer.apple.com/documentation/replaykit/rpscreenrecorder/startcapture(handler:completionhandler:)
/// ReplayKit shows its consent alert once per app process and again after a long background stay.
/// `RPScreenRecorder` is deprecated in the iOS 27 SDK in favor of ScreenCaptureKit. This SDK
/// supports iOS 17+, so it keeps ReplayKit until the deployment target allows ScreenCaptureKit.
@MainActor
final class FeedbackDuckReplayKitRecorder: NSObject, FeedbackDuckVideoRecording {
    var onAvailabilityChange: (@MainActor (Bool) -> Void)?
    var onAutoStop: (@MainActor (FeedbackDuckVideoAutoStopReason) -> Void)?
    var onCaptureFailure: (@MainActor () -> Void)?

    private let recorder: RPScreenRecorder
    private let audioSession: any FeedbackDuckAudioSessionControlling
    private let writer = FeedbackDuckVideoAssetWriter()
    private let captureErrors = FeedbackDuckCaptureErrorTracker()
    private var availabilityObservation: NSKeyValueObservation?
    private var recordingObservation: NSKeyValueObservation?
    private var observerTokens: [NSObjectProtocol] = []
    private var savedAudioSession: AudioSessionSnapshot?
    private var isCapturing = false
    private var didRequestStop = false
    private var startOrientation: UIDeviceOrientation = .portrait

    init(
        recorder: RPScreenRecorder = .shared(),
        audioSession: any FeedbackDuckAudioSessionControlling = AVAudioSessionController()
    ) {
        self.recorder = recorder
        self.audioSession = audioSession
        super.init()
        recorder.isMicrophoneEnabled = false
        recorder.isCameraEnabled = false
        // KVO instead of the delegate: a host app may keep the ReplayKit delegate.
        // https://developer.apple.com/documentation/replaykit/rpscreenrecorder/isavailable
        // ReplayKit may post KVO changes off the main thread. See the callbacks section.
        availabilityObservation = recorder.observe(
            \.isAvailable,
            options: [.initial, .new],
            changeHandler: Self.makeKVOHandler(Self.makeAvailabilityHandler(owner: self))
        )
        recordingObservation = recorder.observe(
            \.isRecording,
            options: [.new],
            changeHandler: Self.makeKVOHandler(Self.makeRecordingHandler(owner: self))
        )
    }

    var isAvailable: Bool {
        recorder.isAvailable
    }

    func start(includeAudio: Bool) async -> FeedbackDuckVideoStartOutcome {
        guard recorder.isAvailable else { return .unavailable }
        guard !isCapturing else { return .started }
        captureErrors.reset()
        didRequestStop = false

        var effectiveAudio = false
        if includeAudio {
            if let snapshot = try? audioSession.beginVideoRecordingSession() {
                savedAudioSession = snapshot
                effectiveAudio = true
            }
        }
        // Always set explicitly so ReplayKit never carries over a prior session's mic flag.
        recorder.isMicrophoneEnabled = effectiveAudio
        await writer.reset(includeAudio: effectiveAudio)

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        startOrientation = UIDevice.current.orientation
        installObservers()

        let started: FeedbackDuckVideoStartOutcome = await withCheckedContinuation { continuation in
            recorder.startCapture(
                handler: Self.makeSampleHandler(owner: self, includeAudio: effectiveAudio),
                completionHandler: Self.makeStartCompletion(owner: self, continuation: continuation)
            )
        }
        if started != .started {
            restoreAudioSessionAndMicFlag()
            await writer.reset()
        }
        return started
    }

    func stop() async -> FeedbackDuckVideoStopOutcome {
        let taskID = beginFinishBackgroundTask()
        defer { endFinishBackgroundTask(taskID) }
        guard isCapturing else {
            removeObservers()
            endOrientationNotifications()
            restoreAudioSessionAndMicFlag()
            return await writer.finish()
        }
        didRequestStop = true
        await stopCapture()
        isCapturing = false
        removeObservers()
        endOrientationNotifications()
        restoreAudioSessionAndMicFlag()
        return await writer.finish()
    }

    func cancel() {
        isCapturing = false
        didRequestStop = true
        removeObservers()
        endOrientationNotifications()
        restoreAudioSessionAndMicFlag()
        // Capture recorder and writer strongly so teardown/reconfigure never leaves
        // ReplayKit capturing after this wrapper deallocates.
        let activeRecorder = recorder
        let activeWriter = writer
        Task { @MainActor in
            await Self.stopCapture(on: activeRecorder)
            activeWriter.cancel()
        }
    }

    // MARK: - ReplayKit callbacks

    // ReplayKit calls these closures on its own background queues. In Swift 6 a
    // non-`@Sendable` closure written in a `@MainActor` method inherits main-actor
    // isolation, and the runtime traps when another queue calls it (issue #14).
    // Build every callback in a `nonisolated` factory so it carries no isolation
    // check. Hop to the main actor only inside `Task { @MainActor in }`.

    typealias SampleHandler = @Sendable (CMSampleBuffer, RPSampleBufferType, (any Error)?) -> Void

    nonisolated static func makeSampleHandler(
        owner: FeedbackDuckReplayKitRecorder,
        includeAudio: Bool = false
    ) -> SampleHandler {
        { [weak owner] sampleBuffer, bufferType, error in
            owner?.handle(
                sampleBuffer: sampleBuffer,
                type: bufferType,
                error: error,
                includeAudio: includeAudio
            )
        }
    }

    nonisolated static func makeStartCompletion(
        owner: FeedbackDuckReplayKitRecorder,
        continuation: CheckedContinuation<FeedbackDuckVideoStartOutcome, Never>
    ) -> @Sendable ((any Error)?) -> Void {
        { [weak owner] error in
            let outcome = startOutcome(for: error)
            Task { @MainActor in
                guard let owner else {
                    continuation.resume(returning: outcome == .started ? .failed : outcome)
                    return
                }
                owner.applyStartOutcome(outcome)
                continuation.resume(returning: outcome)
            }
        }
    }

    nonisolated static func startOutcome(for error: (any Error)?) -> FeedbackDuckVideoStartOutcome {
        guard let nsError = error as NSError? else { return .started }
        let declined = nsError.domain == RPRecordingErrorDomain
            && nsError.code == RPRecordingErrorCode.userDeclined.rawValue
        return declined ? .declined : .failed
    }

    nonisolated static func makeAvailabilityHandler(owner: FeedbackDuckReplayKitRecorder) -> @Sendable (Bool) -> Void {
        { [weak owner] available in
            Task { @MainActor in
                owner?.onAvailabilityChange?(available)
            }
        }
    }

    nonisolated static func makeRecordingHandler(owner: FeedbackDuckReplayKitRecorder) -> @Sendable (Bool) -> Void {
        { [weak owner] isRecording in
            guard !isRecording else { return }
            Task { @MainActor in
                owner?.handleSystemStop()
            }
        }
    }

    nonisolated static func makeKVOHandler(
        _ body: @escaping @Sendable (Bool) -> Void
    ) -> @Sendable (RPScreenRecorder, NSKeyValueObservedChange<Bool>) -> Void {
        { _, change in
            guard let value = change.newValue else { return }
            body(value)
        }
    }

    nonisolated static func makeStopCompletion(
        continuation: CheckedContinuation<Void, Never>
    ) -> @Sendable ((any Error)?) -> Void {
        { _ in continuation.resume() }
    }

    private func applyStartOutcome(_ outcome: FeedbackDuckVideoStartOutcome) {
        if outcome == .started {
            isCapturing = true
        } else {
            isCapturing = false
            removeObservers()
            endOrientationNotifications()
        }
    }

    private func handleSystemStop() {
        guard isCapturing, !didRequestStop else { return }
        didRequestStop = true
        onAutoStop?(.system)
    }

    // MARK: - Capture

    /// Called on ReplayKit's background queue. It only touches thread-safe state.
    private nonisolated func handle(
        sampleBuffer: CMSampleBuffer,
        type: RPSampleBufferType,
        error: (any Error)?,
        includeAudio: Bool
    ) {
        if type == .audioMic {
            guard includeAudio, error == nil,
                  CMSampleBufferDataIsReady(sampleBuffer),
                  CMSampleBufferGetNumSamples(sampleBuffer) > 0
            else { return }
            writer.appendAudio(sampleBuffer)
            return
        }
        // Only video and (when enabled) mic audio reach the writer. Skip `.audioApp`.
        guard type == .video else { return }
        if error != nil {
            if captureErrors.recordError() {
                Task { @MainActor [weak self] in
                    self?.onCaptureFailure?()
                }
            }
            return
        }
        captureErrors.reset()
        guard CMSampleBufferDataIsReady(sampleBuffer), CMSampleBufferGetNumSamples(sampleBuffer) > 0 else {
            return
        }
        writer.append(sampleBuffer)
    }

    private func restoreAudioSessionAndMicFlag() {
        recorder.isMicrophoneEnabled = false
        if let snapshot = savedAudioSession {
            savedAudioSession = nil
            audioSession.restoreSession(snapshot)
        }
    }

    private func stopCapture() async {
        await Self.stopCapture(on: recorder)
    }

    private static func stopCapture(on recorder: RPScreenRecorder) async {
        await withCheckedContinuation { continuation in
            recorder.stopCapture(handler: makeStopCompletion(continuation: continuation))
        }
    }

    private func beginFinishBackgroundTask() -> UIBackgroundTaskIdentifier {
        let app = UIApplication.shared
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = app.beginBackgroundTask(withName: "FeedbackDuckVideoFinish") {
            let expired = taskID
            taskID = .invalid
            if expired != .invalid {
                Task { @MainActor in
                    UIApplication.shared.endBackgroundTask(expired)
                }
            }
        }
        return taskID
    }

    private func endFinishBackgroundTask(_ taskID: UIBackgroundTaskIdentifier) {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
    }
}

// MARK: - Interruptions

extension FeedbackDuckReplayKitRecorder {
    private func installObservers() {
        guard observerTokens.isEmpty else { return }
        // A background jump, a phone call, or data protection ends the clip and keeps it.
        // Screen rotation also ends the clip: the writer has one fixed frame size.
        observerTokens.append(
            observe(UIApplication.didEnterBackgroundNotification) { .background }
        )
        observerTokens.append(
            observe(UIApplication.protectedDataWillBecomeUnavailableNotification) { .protectedData }
        )
        observerTokens.append(
            observe(AVAudioSession.interruptionNotification) { .audioInterruption }
        )
        observerTokens.append(
            observe(UIDevice.orientationDidChangeNotification) { [weak self] () -> FeedbackDuckVideoAutoStopReason? in
                guard let self else { return nil }
                let current = UIDevice.current.orientation
                guard current.isValidInterfaceOrientation else { return nil }
                if !startOrientation.isValidInterfaceOrientation {
                    startOrientation = current
                    return nil
                }
                return current == startOrientation ? nil : .rotation
            }
        )
    }

    private func observe(
        _ name: Notification.Name,
        reason: @escaping @MainActor () -> FeedbackDuckVideoAutoStopReason?
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCapturing, !self.didRequestStop, let reason = reason() else {
                    return
                }
                self.didRequestStop = true
                self.onAutoStop?(reason)
            }
        }
    }

    private func removeObservers() {
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens.removeAll()
    }

    private func endOrientationNotifications() {
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }
}

/// Thread-safe run of capture errors. Resets on a good buffer.
final class FeedbackDuckCaptureErrorTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Returns true when the run reaches the stop limit.
    func recordError() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count == FeedbackDuckVideoRules.consecutiveCaptureErrorLimit
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        count = 0
    }
}

private extension UIDeviceOrientation {
    var isValidInterfaceOrientation: Bool {
        self == .portrait || self == .portraitUpsideDown || self == .landscapeLeft || self == .landscapeRight
    }
}
