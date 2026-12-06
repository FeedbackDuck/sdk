@preconcurrency import AVFoundation
import Foundation

/// Coordinates the single input tap, AAC writer, transcriber, 120 s cap, and audio session restoration.
@MainActor
final class FeedbackDuckVoiceRecorder {
    nonisolated static let maxDurationSeconds = 120
    nonisolated static let maxDurationMs = 120_000
    nonisolated static let minimumDurationMs = 1000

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
    private let transcriberFinishTimeout: Duration
    private let now: @Sendable () -> TimeInterval

    private var activeEngine: (any FeedbackDuckRecordingEngine)?
    private var activeWriter: (any FeedbackDuckAudioWriting)?
    private var savedSession: AudioSessionSnapshot?
    private var sessionObserverToken: AnyObject?
    private var startTime: TimeInterval = 0
    private var lastReportedSecond = -1
    private var recordingSessionToken: UInt64 = 0
    private var transcriptionStartTask: Task<Void, Never>?
    private var transcriptionActive = false
    private let transcriberReadyGate = TranscriberReadyGate()
    private let teardownBox = RecorderTeardownBox()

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
        transcriberFinishTimeout: Duration = .seconds(2),
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.sessionController = sessionController
        self.engineFactory = engineFactory
        self.writerFactory = writerFactory
        self.transcriber = transcriber
        self.haptics = haptics
        self.timer = timer
        self.transcriberFinishTimeout = transcriberFinishTimeout
        self.now = now
    }

    deinit {
        teardownBox.teardown()
    }

    func stop() async -> VoiceRecordingStopResult {
        await stopInternal(cappedAtMax: false)
    }
}

private extension FeedbackDuckVoiceRecorder {
    func startEngineAndWriter(
        engine: any FeedbackDuckRecordingEngine,
        writer: any FeedbackDuckAudioWriting
    ) -> AVAudioFormat? {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-duck-voice-\(UUID().uuidString).m4a")
        transcriberReadyGate.setReady(false)
        let readyGate = transcriberReadyGate
        let activeTranscriber = transcriber
        do {
            let preparedFormat = try engine.prepareFormat()
            try writer.open(url: tempURL, inputFormat: preparedFormat)
            return try engine.start { buffer in
                writer.write(buffer)
                if readyGate.isReady {
                    activeTranscriber.feed(buffer)
                }
            }
        } catch {
            engine.stop()
            writer.cancel()
            return nil
        }
    }

    // swiftlint:disable:next function_parameter_count
    func activateRecordingState(
        snapshot: AudioSessionSnapshot,
        engine: any FeedbackDuckRecordingEngine,
        writer: any FeedbackDuckAudioWriting,
        useTranscriber: Bool,
        onElapsedSeconds: @escaping @MainActor (Int) -> Void,
        onAssetState: @escaping @MainActor (TranscriberAssetState) -> Void,
        onTranscript: @escaping @MainActor (TranscriptSegment) -> Void,
        onAutoStop: @escaping @MainActor (VoiceRecordingStopResult) -> Void
    ) -> UInt64 {
        recordingSessionToken &+= 1
        let sessionToken = recordingSessionToken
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
                await self?.handleInterruptionOrRouteStop(sessionToken: sessionToken)
            }
        }
        timer.start(interval: 0.2) { [weak self] in
            self?.handleTimerTick(sessionToken: sessionToken)
        }
        syncTeardownBox()
        return sessionToken
    }

    func beginTranscriptionIfNeeded(
        useTranscriber: Bool,
        tapFormat: AVAudioFormat,
        sessionToken: UInt64
    ) {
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
                        guard let recorder, recorder.recordingSessionToken == sessionToken else { return }
                        recorder.onAssetState?(assetState)
                    }
                },
                onTranscript: { [weak recorder] segment in
                    Task { @MainActor in
                        guard let recorder, recorder.recordingSessionToken == sessionToken else { return }
                        recorder.onTranscript?(segment)
                    }
                }
            )
            guard recorder.state == .recording, recorder.recordingSessionToken == sessionToken else { return }
            recorder.transcriberReadyGate.setReady(started)
        }
        syncTeardownBox()
    }

    func handleInterruptionOrRouteStop(sessionToken: UInt64) async {
        guard state == .recording, recordingSessionToken == sessionToken else { return }
        let completion = onAutoStop
        let result = await stopInternal(cappedAtMax: false)
        completion?(result)
    }

    func stopInternal(cappedAtMax: Bool) async -> VoiceRecordingStopResult {
        guard state == .recording else { return .failed }
        state = .stopping
        let elapsedSeconds = max(0, now() - startTime)
        let rawDurationMs = Int((elapsedSeconds * 1000).rounded())
        let fallbackDurationMs = cappedAtMax
            ? Self.maxDurationMs
            : min(Self.maxDurationMs, max(0, rawDurationMs))

        let wasTranscriberReady = transcriberReadyGate.isReady
        cleanupObserversAndEngine()
        let startTask = transcriptionStartTask
        transcriptionStartTask = nil
        startTask?.cancel()
        syncTeardownBox()

        if transcriptionActive {
            if wasTranscriberReady {
                await finishTranscriberWithTimeout()
            } else {
                await transcriber.cancel()
            }
        }
        let writer = activeWriter
        activeWriter = nil
        restoreSavedSession()

        let result = await VoiceRecorderFinalizer.finalize(writer, fallbackDurationMs: fallbackDurationMs)
        recordingSessionToken &+= 1
        clearCallbacks()
        teardownBox.clear()
        state = .idle
        return result
    }

    func finishTranscriberWithTimeout() async {
        let activeTranscriber = transcriber
        let timeout = transcriberFinishTimeout
        let gate = FinishTimeoutGate()
        let finishTask = Task {
            await activeTranscriber.finish()
            gate.resumeIfPending()
        }
        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            finishTask.cancel()
            gate.resumeIfPending()
        }
        await withCheckedContinuation { continuation in
            gate.wait(continuation: continuation)
        }
        timeoutTask.cancel()
    }

    func cleanupObserversAndEngine() {
        timer.stop()
        sessionController.stopObservingEvents(sessionObserverToken)
        sessionObserverToken = nil
        transcriberReadyGate.setReady(false)
        activeEngine?.stop()
        activeEngine = nil
        syncTeardownBox()
    }

    func restoreSavedSession() {
        if let savedSession {
            self.savedSession = nil
            syncTeardownBox()
            sessionController.restoreSession(savedSession)
        }
    }

    func clearCallbacks() {
        transcriptionActive = false
        onElapsedSeconds = nil
        onAssetState = nil
        onTranscript = nil
        onAutoStop = nil
    }

    func syncTeardownBox() {
        let hasMainActorResources = (state == .recording) || savedSession != nil || sessionObserverToken != nil
        let resources = hasMainActorResources
            ? RecorderTeardownBox.MainActorResources(
                timer: state == .recording ? timer : nil,
                sessionController: sessionController,
                observerToken: sessionObserverToken,
                savedSession: savedSession
            )
            : nil
        teardownBox.update(
            engine: activeEngine,
            writer: activeWriter,
            startTask: transcriptionStartTask,
            transcriptionActive: transcriptionActive,
            transcriber: transcriber,
            mainActorResources: resources
        )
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
                guard let self else { return }
                await handleInterruptionOrRouteStop(sessionToken: recordingSessionToken)
            }
        }
        guard let tapFormat = startEngineAndWriter(engine: engine, writer: writer) else {
            sessionController.restoreSession(snapshot)
            return false
        }
        let sessionToken = activateRecordingState(
            snapshot: snapshot,
            engine: engine,
            writer: writer,
            useTranscriber: useTranscriber,
            onElapsedSeconds: onElapsedSeconds,
            onAssetState: onAssetState,
            onTranscript: onTranscript,
            onAutoStop: onAutoStop
        )
        beginTranscriptionIfNeeded(
            useTranscriber: useTranscriber,
            tapFormat: tapFormat,
            sessionToken: sessionToken
        )
        return true
    }

    func cancel() async {
        guard state == .recording else { return }
        state = .stopping
        recordingSessionToken &+= 1
        cleanupObserversAndEngine()
        transcriptionStartTask?.cancel()
        transcriptionStartTask = nil
        syncTeardownBox()
        if transcriptionActive {
            await transcriber.cancel()
        }
        activeWriter?.cancel()
        activeWriter = nil
        restoreSavedSession()
        clearCallbacks()
        teardownBox.clear()
        state = .idle
    }

    func handleTimerTick(sessionToken: UInt64? = nil) {
        let activeToken = sessionToken ?? recordingSessionToken
        guard state == .recording, recordingSessionToken == activeToken else { return }
        let elapsed = max(0, now() - startTime)
        let wholeSeconds = min(Self.maxDurationSeconds, Int(elapsed))
        if wholeSeconds != lastReportedSecond {
            lastReportedSecond = wholeSeconds
            onElapsedSeconds?(wholeSeconds)
        }
        if elapsed >= TimeInterval(Self.maxDurationSeconds) {
            timer.stop()
            haptics.playSoftImpact()
            let completion = onAutoStop
            Task { @MainActor [weak self] in
                guard let self,
                      state == .recording,
                      recordingSessionToken == activeToken
                else { return }
                let result = await stopInternal(cappedAtMax: true)
                completion?(result)
            }
        }
    }
}
