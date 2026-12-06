@preconcurrency import AVFoundation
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

/// Coordinates the single input tap, AAC writer, transcriber, 120 s cap, and audio session restoration.
@MainActor
final class FeedbackDuckVoiceRecorder {
    static let maxDurationSeconds = 120
    static let maxDurationMs = 120_000
    static let minimumDurationMs = 1000

    enum State: Equatable {
        case idle
        case recording
        case stopping
    }

    var isTranscriberReady: Bool {
        transcriberReadyGate.isReady
    }

    private(set) var state: State = .idle

    private let sessionController: any FeedbackDuckAudioSessionControlling
    private let engineFactory: @MainActor (@escaping @Sendable () -> Void) -> any FeedbackDuckRecordingEngine
    private let writerFactory: @MainActor () -> any FeedbackDuckAudioWriting
    private let transcriber: any Transcriber
    private let haptics: any FeedbackDuckVoiceHapticPlaying
    private let timer: any VoiceRecorderTimerControlling
    private let now: @Sendable () -> TimeInterval

    private var activeEngine: (any FeedbackDuckRecordingEngine)?
    private var activeWriter: (any FeedbackDuckAudioWriting)?
    private var savedSession: AudioSessionSnapshot?
    private var sessionObserverToken: AnyObject?
    private var startTime: TimeInterval = 0
    private var lastReportedSecond = -1
    private var transcriptionStartTask: Task<Void, Never>?
    private var transcriptionActive = false
    private let transcriberReadyGate = TranscriberReadyGate()

    private var onElapsedSeconds: (@MainActor (Int) -> Void)?
    private var onAssetState: (@MainActor (TranscriberAssetState) -> Void)?
    private var onTranscript: (@MainActor (TranscriptSegment) -> Void)?
    private var onAutoStop: (@MainActor (VoiceRecordingStopResult) -> Void)?

    init(
        sessionController: any FeedbackDuckAudioSessionControlling = AVAudioSessionController(),
        engineFactory: @escaping @MainActor (
            @escaping @Sendable () -> Void
        ) -> any FeedbackDuckRecordingEngine = { onConfigChange in
            AVAudioEngineRecorder(onConfigurationChange: onConfigChange)
        },
        writerFactory: @escaping @MainActor () -> any FeedbackDuckAudioWriting = { AVAssetWriterAACWriter() },
        transcriber: any Transcriber = FeedbackDuckTranscriberFactory.makeDefault(),
        haptics: any FeedbackDuckVoiceHapticPlaying = UIKitVoiceHapticPlayer(),
        timer: any VoiceRecorderTimerControlling = RunLoopVoiceRecorderTimer(),
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.sessionController = sessionController
        self.engineFactory = engineFactory
        self.writerFactory = writerFactory
        self.transcriber = transcriber
        self.haptics = haptics
        self.timer = timer
        self.now = now
    }

    func stop() async -> VoiceRecordingStopResult {
        await stopInternal(cappedAtMax: false)
    }

    private func startEngineAndWriter(
        engine: any FeedbackDuckRecordingEngine,
        writer: any FeedbackDuckAudioWriting
    ) -> AVAudioFormat? {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-duck-voice-\(UUID().uuidString).m4a")
        transcriberReadyGate.setReady(false)
        let readyGate = transcriberReadyGate
        let activeTranscriber = transcriber
        do {
            let tapFormat = try engine.start { buffer in
                writer.write(buffer)
                if readyGate.isReady {
                    activeTranscriber.feed(buffer)
                }
            }
            try writer.open(url: tempURL, inputFormat: tapFormat)
            return tapFormat
        } catch {
            engine.stop()
            writer.cancel()
            return nil
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func activateRecordingState(
        snapshot: AudioSessionSnapshot,
        engine: any FeedbackDuckRecordingEngine,
        writer: any FeedbackDuckAudioWriting,
        useTranscriber: Bool,
        onElapsedSeconds: @escaping @MainActor (Int) -> Void,
        onAssetState: @escaping @MainActor (TranscriberAssetState) -> Void,
        onTranscript: @escaping @MainActor (TranscriptSegment) -> Void,
        onAutoStop: @escaping @MainActor (VoiceRecordingStopResult) -> Void
    ) {
        savedSession = snapshot
        activeEngine = engine
        activeWriter = writer
        startTime = now()
        lastReportedSecond = 0
        state = .recording
        transcriptionActive = useTranscriber

        self.onElapsedSeconds = onElapsedSeconds
        self.onAssetState = onAssetState
        self.onTranscript = onTranscript
        self.onAutoStop = onAutoStop
        onElapsedSeconds(0)

        sessionObserverToken = sessionController.startObservingEvents { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleInterruptionOrRouteStop()
            }
        }
        timer.start(interval: 0.2) { [weak self] in
            self?.handleTimerTick()
        }
    }

    private func beginTranscriptionIfNeeded(useTranscriber: Bool, tapFormat: AVAudioFormat) {
        guard useTranscriber else {
            onAssetState?(.unavailable)
            return
        }
        let activeTranscriber = transcriber
        transcriptionStartTask = Task { @MainActor [weak self] in
            guard let recorder = self else { return }
            let started = await activeTranscriber.start(
                tapFormat: tapFormat,
                onAssetState: { [weak recorder] assetState in
                    Task { @MainActor in
                        recorder?.onAssetState?(assetState)
                    }
                },
                onTranscript: { [weak recorder] segment in
                    Task { @MainActor in
                        recorder?.onTranscript?(segment)
                    }
                }
            )
            guard recorder.state == .recording else { return }
            recorder.transcriberReadyGate.setReady(started)
        }
    }

    private func handleInterruptionOrRouteStop() async {
        guard state == .recording else { return }
        let completion = onAutoStop
        let result = await stopInternal(cappedAtMax: false)
        completion?(result)
    }

    private func stopInternal(cappedAtMax: Bool) async -> VoiceRecordingStopResult {
        guard state == .recording else { return .failed }
        state = .stopping
        let elapsedSeconds = max(0, now() - startTime)
        let rawDurationMs = Int((elapsedSeconds * 1000).rounded())
        let finalDurationMs = cappedAtMax
            ? Self.maxDurationMs
            : min(Self.maxDurationMs, max(0, rawDurationMs))

        let wasTranscriberReady = transcriberReadyGate.isReady
        cleanupObserversAndEngine()
        let startTask = transcriptionStartTask
        transcriptionStartTask = nil
        startTask?.cancel()

        if transcriptionActive {
            if wasTranscriberReady {
                await transcriber.finish()
            } else {
                await transcriber.cancel()
            }
        }
        let writer = activeWriter
        activeWriter = nil
        restoreSavedSession()

        let result = await Self.finalizeWriter(writer, durationMs: finalDurationMs)
        clearCallbacks()
        state = .idle
        return result
    }

    private func cleanupObserversAndEngine() {
        timer.stop()
        sessionController.stopObservingEvents(sessionObserverToken)
        sessionObserverToken = nil
        transcriberReadyGate.setReady(false)
        activeEngine?.stop()
        activeEngine = nil
    }

    private func restoreSavedSession() {
        if let savedSession {
            self.savedSession = nil
            sessionController.restoreSession(savedSession)
        }
    }

    private func clearCallbacks() {
        transcriptionActive = false
        onElapsedSeconds = nil
        onAssetState = nil
        onTranscript = nil
        onAutoStop = nil
    }
}

extension FeedbackDuckVoiceRecorder {
    func requestPermissions() async -> (micGranted: Bool, speechGranted: Bool) {
        let micGranted = await sessionController.requestRecordPermission()
        guard micGranted else { return (false, false) }
        guard await transcriber.isLocaleSupported() else { return (true, false) }
        let speechGranted = await transcriber.requestPermissionIfNeeded()
        return (true, speechGranted)
    }

    func start(
        useTranscriber: Bool,
        onElapsedSeconds: @escaping @MainActor (Int) -> Void,
        onAssetState: @escaping @MainActor (TranscriberAssetState) -> Void,
        onTranscript: @escaping @MainActor (TranscriptSegment) -> Void,
        onAutoStop: @escaping @MainActor (VoiceRecordingStopResult) -> Void
    ) -> Bool {
        guard state == .idle, let snapshot = try? sessionController.beginRecordingSession() else {
            return false
        }
        let writer = writerFactory()
        let engine = engineFactory { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleInterruptionOrRouteStop()
            }
        }
        guard let tapFormat = startEngineAndWriter(engine: engine, writer: writer) else {
            sessionController.restoreSession(snapshot)
            return false
        }
        activateRecordingState(
            snapshot: snapshot,
            engine: engine,
            writer: writer,
            useTranscriber: useTranscriber,
            onElapsedSeconds: onElapsedSeconds,
            onAssetState: onAssetState,
            onTranscript: onTranscript,
            onAutoStop: onAutoStop
        )
        beginTranscriptionIfNeeded(useTranscriber: useTranscriber, tapFormat: tapFormat)
        return true
    }

    func cancel() async {
        guard state == .recording else { return }
        state = .stopping
        cleanupObserversAndEngine()
        transcriptionStartTask?.cancel()
        transcriptionStartTask = nil
        if transcriptionActive {
            await transcriber.cancel()
        }
        activeWriter?.cancel()
        activeWriter = nil
        restoreSavedSession()
        clearCallbacks()
        state = .idle
    }

    func handleTimerTick() {
        guard state == .recording else { return }
        let elapsed = max(0, now() - startTime)
        let wholeSeconds = min(Self.maxDurationSeconds, Int(elapsed))
        if wholeSeconds != lastReportedSecond {
            lastReportedSecond = wholeSeconds
            onElapsedSeconds?(wholeSeconds)
        }
        if elapsed >= TimeInterval(Self.maxDurationSeconds) {
            haptics.playSoftImpact()
            let completion = onAutoStop
            Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await stopInternal(cappedAtMax: true)
                completion?(result)
            }
        }
    }

    private static func finalizeWriter(
        _ writer: (any FeedbackDuckAudioWriting)?,
        durationMs: Int
    ) async -> VoiceRecordingStopResult {
        guard durationMs >= minimumDurationMs else {
            writer?.cancel()
            return .droppedTooShort
        }
        guard let writer else { return .failed }
        do {
            let data = try await writer.finish()
            guard !data.isEmpty, data.count <= FeedbackDuckContract.maximumAudioBytes else {
                return .failed
            }
            return .finished(m4aData: data, durationMs: durationMs)
        } catch {
            return .failed
        }
    }
}

private final class TranscriberReadyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false

    var isReady: Bool {
        lock.withLock { ready }
    }

    func setReady(_ value: Bool) {
        lock.withLock { ready = value }
    }
}
