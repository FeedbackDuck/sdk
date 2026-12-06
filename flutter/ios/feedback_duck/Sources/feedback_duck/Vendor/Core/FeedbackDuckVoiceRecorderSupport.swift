import Foundation
import UIKit

/// Outcome produced when a voice recording stops.
enum VoiceRecordingStopResult: Sendable, Equatable {
    case finished(m4aData: Data, durationMs: Int)
    case droppedTooShort
    case failed
}

@MainActor
protocol FeedbackDuckVoiceHapticPlaying: AnyObject {
    func playSoftImpact()
}

@MainActor
final class UIKitVoiceHapticPlayer: FeedbackDuckVoiceHapticPlaying {
    func playSoftImpact() {
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.prepare()
        generator.impactOccurred()
    }
}

@MainActor
protocol VoiceRecorderTimerControlling: AnyObject {
    func start(interval: TimeInterval, onTick: @escaping @MainActor () -> Void)
    func stop()
}

@MainActor
final class RunLoopVoiceRecorderTimer: VoiceRecorderTimerControlling {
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

enum VoiceRecorderFinalizer {
    static func finalize(
        _ writer: (any FeedbackDuckAudioWriting)?,
        fallbackDurationMs: Int
    ) async -> VoiceRecordingStopResult {
        guard fallbackDurationMs >= FeedbackDuckVoiceRecorder.minimumDurationMs else {
            writer?.cancel()
            return .droppedTooShort
        }
        guard let writer else { return .failed }
        do {
            let result = try await writer.finish()
            let durationMs = min(
                FeedbackDuckVoiceRecorder.maxDurationMs,
                max(0, result.durationMs ?? fallbackDurationMs)
            )
            guard durationMs >= FeedbackDuckVoiceRecorder.minimumDurationMs else {
                return .droppedTooShort
            }
            guard !result.data.isEmpty, result.data.count <= FeedbackDuckContract.maximumAudioBytes else {
                return .failed
            }
            return .finished(m4aData: result.data, durationMs: durationMs)
        } catch {
            return .failed
        }
    }
}

final class TranscriberReadyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false

    var isReady: Bool {
        lock.withLock { ready }
    }

    func setReady(_ value: Bool) {
        lock.withLock { ready = value }
    }
}

final class FinishTimeoutGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var isDone = false

    func wait(continuation: CheckedContinuation<Void, Never>) {
        let resumeNow = lock.withLock {
            if isDone {
                return true
            }
            self.continuation = continuation
            return false
        }
        if resumeNow {
            continuation.resume()
        }
    }

    func resumeIfPending() {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            guard !isDone else { return nil }
            isDone = true
            let current = continuation
            continuation = nil
            return current
        }
        pending?.resume()
    }
}

final class RecorderTeardownBox: @unchecked Sendable {
    struct MainActorResources: @unchecked Sendable {
        let timer: (any VoiceRecorderTimerControlling)?
        let sessionController: (any FeedbackDuckAudioSessionControlling)?
        let observerToken: AnyObject?
        let savedSession: AudioSessionSnapshot?
    }

    private let lock = NSLock()
    private var engine: (any FeedbackDuckRecordingEngine)?
    private var writer: (any FeedbackDuckAudioWriting)?
    private var startTask: Task<Void, Never>?
    private var transcriptionActive = false
    private var transcriber: (any Transcriber)?
    private var mainActorResources: MainActorResources?

    // swiftlint:disable:next function_parameter_count
    func update(
        engine: (any FeedbackDuckRecordingEngine)?,
        writer: (any FeedbackDuckAudioWriting)?,
        startTask: Task<Void, Never>?,
        transcriptionActive: Bool,
        transcriber: (any Transcriber)?,
        mainActorResources: MainActorResources?
    ) {
        lock.withLock {
            self.engine = engine
            self.writer = writer
            self.startTask = startTask
            self.transcriptionActive = transcriptionActive
            self.transcriber = transcriber
            self.mainActorResources = mainActorResources
        }
    }

    func clear() {
        lock.withLock {
            engine = nil
            writer = nil
            startTask = nil
            transcriptionActive = false
            transcriber = nil
            mainActorResources = nil
        }
    }

    func teardown() {
        let captured = lock.withLock {
            let state = (engine, writer, startTask, transcriptionActive, transcriber, mainActorResources)
            engine = nil
            writer = nil
            startTask = nil
            transcriptionActive = false
            transcriber = nil
            mainActorResources = nil
            return state
        }
        captured.2?.cancel()
        captured.0?.stop()
        captured.1?.cancel()
        let activeTranscriber = captured.3 ? captured.4 : nil
        let resources = captured.5
        if resources != nil || activeTranscriber != nil {
            Task { @MainActor in
                resources?.timer?.stop()
                if let token = resources?.observerToken {
                    resources?.sessionController?.stopObservingEvents(token)
                }
                if let savedSession = resources?.savedSession {
                    resources?.sessionController?.restoreSession(savedSession)
                }
                if let activeTranscriber {
                    await activeTranscriber.cancel()
                }
            }
        }
    }
}
