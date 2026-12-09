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

    func start() async -> FeedbackDuckVideoStartOutcome
    func stop() async -> FeedbackDuckVideoStopOutcome
    func cancel()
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
    private let writer = FeedbackDuckVideoAssetWriter()
    private let captureErrors = FeedbackDuckCaptureErrorTracker()
    private var availabilityObservation: NSKeyValueObservation?
    private var recordingObservation: NSKeyValueObservation?
    private var observerTokens: [NSObjectProtocol] = []
    private var isCapturing = false
    private var didRequestStop = false
    private var startOrientation: UIDeviceOrientation = .portrait

    init(recorder: RPScreenRecorder = .shared()) {
        self.recorder = recorder
        super.init()
        recorder.isMicrophoneEnabled = false
        recorder.isCameraEnabled = false
        // KVO instead of the delegate: a host app may keep the ReplayKit delegate.
        // https://developer.apple.com/documentation/replaykit/rpscreenrecorder/isavailable
        availabilityObservation = recorder.observe(\.isAvailable, options: [.initial, .new]) { [weak self] _, change in
            guard let available = change.newValue else { return }
            Task { @MainActor in
                self?.onAvailabilityChange?(available)
            }
        }
        recordingObservation = recorder.observe(\.isRecording, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            Task { @MainActor in
                guard let self, self.isCapturing, !self.didRequestStop else { return }
                self.didRequestStop = true
                self.onAutoStop?(.system)
            }
        }
    }

    var isAvailable: Bool {
        recorder.isAvailable
    }

    func start() async -> FeedbackDuckVideoStartOutcome {
        guard recorder.isAvailable else { return .unavailable }
        guard !isCapturing else { return .started }
        captureErrors.reset()
        didRequestStop = false
        await writer.reset()

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        startOrientation = UIDevice.current.orientation
        installObservers()

        let started: FeedbackDuckVideoStartOutcome = await withCheckedContinuation { continuation in
            recorder.startCapture(handler: { [weak self] sampleBuffer, bufferType, error in
                guard let self else { return }
                handle(sampleBuffer: sampleBuffer, type: bufferType, error: error)
            }, completionHandler: { [weak self] error in
                let nsError = error as NSError?
                let declined = nsError?.domain == RPRecordingErrorDomain
                    && nsError?.code == RPRecordingErrorCode.userDeclined.rawValue
                let hasError = error != nil
                Task { @MainActor in
                    guard let self else { return }
                    if hasError {
                        self.isCapturing = false
                        self.removeObservers()
                        self.endOrientationNotifications()
                        continuation.resume(returning: declined ? .declined : .failed)
                    } else {
                        self.isCapturing = true
                        continuation.resume(returning: .started)
                    }
                }
            })
        }
        if started != .started {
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
            return await writer.finish()
        }
        didRequestStop = true
        await stopCapture()
        isCapturing = false
        removeObservers()
        endOrientationNotifications()
        return await writer.finish()
    }

    func cancel() {
        isCapturing = false
        didRequestStop = true
        removeObservers()
        endOrientationNotifications()
        // Capture recorder and writer strongly so teardown/reconfigure never leaves
        // ReplayKit capturing after this wrapper deallocates.
        let activeRecorder = recorder
        let activeWriter = writer
        Task { @MainActor in
            await Self.stopCapture(on: activeRecorder)
            activeWriter.cancel()
        }
    }

    // MARK: - Capture

    /// Called on ReplayKit's background queue. It only touches thread-safe state.
    private nonisolated func handle(
        sampleBuffer: CMSampleBuffer,
        type: RPSampleBufferType,
        error: (any Error)?
    ) {
        // No audio track: only video buffers reach the writer.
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

    private func stopCapture() async {
        await Self.stopCapture(on: recorder)
    }

    private static func stopCapture(on recorder: RPScreenRecorder) async {
        await withCheckedContinuation { continuation in
            recorder.stopCapture { _ in
                continuation.resume()
            }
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

    // MARK: - Interruptions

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
