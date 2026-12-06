@preconcurrency import AVFoundation
@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Audio Session Review Fixes", .serialized)
@MainActor
struct VoiceAudioSessionReviewFixesTests {
    @Test("Audio session restores previous category/mode/options if setActive throws")
    func audioSessionRestoresSnapshotWhenSetActiveThrows() {
        let backing = FakeAudioSessionBacking(
            category: .playback,
            mode: .spokenAudio,
            categoryOptions: [.duckOthers]
        )
        backing.setActiveError = NSError(domain: "FeedbackDuckTest", code: 42)
        let controller = AVAudioSessionController(backing: backing)

        #expect(throws: NSError.self) {
            try controller.beginRecordingSession()
        }
        #expect(backing.category == .playback)
        #expect(backing.mode == .spokenAudio)
        #expect(backing.categoryOptions == [.duckOthers])
        #expect(backing.setActiveCalls.count == 1)
        #expect(backing.setActiveCalls[0].0 == true)
    }

    @Test("Audio session deactivates with notifyOthersOnDeactivation only when SDK activated non-host session")
    func audioSessionDeactivatesOnlyWhenSDKActivatedNonHostSession() throws {
        let ambientBacking = FakeAudioSessionBacking(
            category: .ambient,
            mode: .default,
            categoryOptions: [.mixWithOthers],
            isOtherAudioPlaying: true
        )
        let ambientController = AVAudioSessionController(backing: ambientBacking)
        let ambientSnapshot = try ambientController.beginRecordingSession()
        #expect(ambientSnapshot.wasOtherAudioPlaying)
        #expect(ambientSnapshot.didActivateSession)
        ambientController.restoreSession(ambientSnapshot)
        #expect(ambientBacking.category == .ambient)
        #expect(ambientBacking.setActiveCalls.count == 2)
        #expect(ambientBacking.setActiveCalls[1].0 == false)
        #expect(ambientBacking.setActiveCalls[1].1 == .notifyOthersOnDeactivation)

        let playbackBacking = FakeAudioSessionBacking(
            category: .playback,
            mode: .spokenAudio,
            categoryOptions: [],
            isOtherAudioPlaying: false
        )
        let playbackController = AVAudioSessionController(backing: playbackBacking)
        let playbackSnapshot = try playbackController.beginRecordingSession()
        playbackController.restoreSession(playbackSnapshot)
        #expect(playbackBacking.category == .playback)
        #expect(playbackBacking.mode == .spokenAudio)
        #expect(playbackBacking.setActiveCalls.count == 1)
    }
}

@Suite("Voice Review Fixes", .serialized)
@MainActor
struct VoiceReviewFixesTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "3.0.0",
        build: "1",
        locale: "en-US"
    )

    @Test("Recorder opens writer before starting audio engine and uses writer durationMs")
    func recorderOpensWriterBeforeEngineStartAndUsesWriterDuration() async {
        let log = LifecycleEventLog()
        let engine = FakeRecordingEngine()
        engine.onLifecycleEvent = { log.record($0) }
        let writer = FakeAudioWriter()
        writer.onLifecycleEvent = { log.record($0) }
        writer.overrideDurationMs = 2450
        let clock = FakeClock()

        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: FakeAudioSessionController(),
            engineFactory: { _ in engine },
            writerFactory: { writer },
            transcriber: AudioOnlyTranscriber(),
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer(),
            now: { clock.now }
        )

        let started = recorder.start(
            useTranscriber: false,
            onElapsedSeconds: { _ in },
            onAssetState: { _ in },
            onTranscript: { _ in },
            onAutoStop: { _ in }
        )
        #expect(started)
        #expect(log.events == ["engine.prepare", "writer.open", "engine.start"])

        clock.advance(by: 3.0)
        let result = await recorder.stop()
        #expect(result == .finished(m4aData: writer.outputData, durationMs: 2450))
    }

    @Test("Stop and quick restart race ignores stale transcriber start completion and callbacks")
    func stopAndQuickRestartRaceIgnoresStaleTranscriberStart() async {
        let transcriber = FakeTranscriber()
        let clock = FakeClock()
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: FakeAudioSessionController(),
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { FakeAudioWriter() },
            transcriber: transcriber,
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer(),
            now: { clock.now }
        )

        transcriber.suspendNextStart = true
        var session1Transcripts: [String] = []
        let startedFirst = recorder.start(
            useTranscriber: true,
            onElapsedSeconds: { _ in },
            onAssetState: { _ in },
            onTranscript: { session1Transcripts.append($0.combinedText) },
            onAutoStop: { _ in }
        )
        #expect(startedFirst)
        let firstStartIssued = await waitUntil { transcriber.startCalls == 1 }
        #expect(firstStartIssued)

        await recorder.cancel()

        transcriber.shouldStart = true
        var session2Assets: [TranscriberAssetState] = []
        var session2Transcripts: [String] = []
        let startedSecond = recorder.start(
            useTranscriber: true,
            onElapsedSeconds: { _ in },
            onAssetState: { session2Assets.append($0) },
            onTranscript: { session2Transcripts.append($0.combinedText) },
            onAutoStop: { _ in }
        )
        #expect(startedSecond)
        let secondReady = await waitUntil { transcriber.startCalls == 2 && recorder.isTranscriberReady }
        #expect(secondReady)

        transcriber.resumeSuspendedStart(at: 0, returning: false)
        transcriber.emitAssetState(.unavailable, forStartIndex: 0)
        transcriber.emitTranscript(finalized: "stale text", volatile: "", forStartIndex: 0)
        try? await Task.sleep(for: .milliseconds(30))

        #expect(recorder.state == .recording)
        #expect(recorder.isTranscriberReady)
        #expect(!session2Assets.contains(.unavailable))
        #expect(session2Transcripts.isEmpty)
        #expect(session1Transcripts.isEmpty)

        transcriber.emitTranscript(finalized: "fresh text", volatile: "", forStartIndex: 1)
        let sawFresh = await waitUntil { session2Transcripts == ["fresh text"] }
        #expect(sawFresh)
        await recorder.cancel()
    }

    @Test("Late auto-stop tick after user stop does not emit stale failure or stop restarted session")
    func lateAutoStopTickAfterUserStopDoesNotEmitFailed() async {
        let session = FakeAudioSessionController()
        let writer = FakeAudioWriter()
        let timer = FakeRecorderTimer()
        let clock = FakeClock()
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { writer },
            transcriber: AudioOnlyTranscriber(),
            haptics: FakeHapticPlayer(),
            timer: timer,
            now: { clock.now }
        )

        var autoStopResults: [VoiceRecordingStopResult] = []
        let startedFirst = startAudioOnly(recorder, onAutoStop: { autoStopResults.append($0) })
        #expect(startedFirst)

        clock.advance(by: 120.0)
        timer.fireTick()
        let userResult = await recorder.stop()
        try? await Task.sleep(for: .milliseconds(30))

        #expect(userResult == .finished(m4aData: writer.outputData, durationMs: 120_000))
        #expect(autoStopResults.isEmpty)
        #expect(recorder.state == .idle)

        let startedSecond = startAudioOnly(recorder, onAutoStop: { autoStopResults.append($0) })
        #expect(startedSecond)
        clock.advance(by: 120.0)
        timer.fireTick()
        _ = await recorder.stop()
        let startedThird = startAudioOnly(recorder, onAutoStop: { autoStopResults.append($0) })
        #expect(startedThird)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(recorder.state == .recording)
        #expect(autoStopResults.isEmpty)
        await recorder.cancel()
    }

    private func startAudioOnly(
        _ recorder: FeedbackDuckVoiceRecorder,
        onAutoStop: @escaping @MainActor (VoiceRecordingStopResult) -> Void
    ) -> Bool {
        recorder.start(
            useTranscriber: false,
            onElapsedSeconds: { _ in },
            onAssetState: { _ in },
            onTranscript: { _ in },
            onAutoStop: onAutoStop
        )
    }

    @Test("Hung transcriber finish times out cleanly, restores session, and preserves recording")
    func hungTranscriberFinishTimesOutAndRestoresSession() async {
        let session = FakeAudioSessionController()
        let writer = FakeAudioWriter()
        let transcriber = FakeTranscriber()
        transcriber.hangFinish = true
        defer { transcriber.releaseHungFinish() }
        let clock = FakeClock()

        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { writer },
            transcriber: transcriber,
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer(),
            transcriberFinishTimeout: .milliseconds(50),
            now: { clock.now }
        )

        let started = recorder.start(
            useTranscriber: true,
            onElapsedSeconds: { _ in },
            onAssetState: { _ in },
            onTranscript: { _ in },
            onAutoStop: { _ in }
        )
        #expect(started)
        let ready = await waitUntil { recorder.isTranscriberReady }
        #expect(ready)

        clock.advance(by: 2.0)
        let result = await recorder.stop()

        #expect(transcriber.finishCalls == 1)
        #expect(recorder.state == .idle)
        #expect(session.restoreCalls.count == 1)
        #expect(result == .finished(m4aData: writer.outputData, durationMs: 2000))
    }

    @Test("Recorder deinit tears down active engine, writer, timer, transcriber, and session")
    func recorderTeardownCleansUpActiveResources() async {
        let session = FakeAudioSessionController()
        let engine = FakeRecordingEngine()
        let writer = FakeAudioWriter()
        let transcriber = FakeTranscriber()
        let timer = FakeRecorderTimer()

        do {
            let recorder = FeedbackDuckVoiceRecorder(
                sessionController: session,
                engineFactory: { _ in engine },
                writerFactory: { writer },
                transcriber: transcriber,
                haptics: FakeHapticPlayer(),
                timer: timer
            )
            let started = recorder.start(
                useTranscriber: true,
                onElapsedSeconds: { _ in },
                onAssetState: { _ in },
                onTranscript: { _ in },
                onAutoStop: { _ in }
            )
            #expect(started)
            _ = await waitUntil { recorder.isTranscriberReady }
        }

        let cleanedUp = await waitUntil {
            engine.stopCount == 1
                && writer.cancelCount == 1
                && !timer.isRunning
                && session.restoreCalls.count == 1
                && transcriber.cancelCalls == 1
        }
        #expect(cleanedUp)
    }
}

private final class LifecycleEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var events: [String] {
        lock.withLock { recorded }
    }

    func record(_ event: String) {
        lock.withLock { recorded.append(event) }
    }
}
