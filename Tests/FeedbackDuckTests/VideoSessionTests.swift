@testable import FeedbackDuck
import Foundation
import Testing

// MARK: - Recording session

@Suite("Screen Video Session", .serialized)
@MainActor
struct VideoSessionTests {
    @Test("Start records, stop returns the clip, and the timer runs")
    func startAndStop() async throws {
        let clip = try VideoTests.makeClip()
        let recorder = FakeVideoRecorder()
        recorder.stopResult = .finished(clip)
        let timer = FakeVideoTimer()
        let haptics = FakeVideoHaptics()
        let box = VideoOutcomeBox()
        let clock = VideoClockBox()
        let session = FeedbackDuckVideoSession(
            recorder: recorder,
            transcoder: FakeVideoTranscoder(),
            haptics: haptics,
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: timer,
            allowsRecording: { true },
            now: { clock.now },
            onOutcome: { box.outcome = $0 }
        )

        await session.start(source: .bubble)
        #expect(session.isRecording)
        #expect(session.isAvailable)
        #expect(recorder.startCalls == 1)
        #expect(timer.isRunning)
        #expect(haptics.startCalls == 1)
        #expect(FeedbackDuck.state.isRecordingVideo)

        await session.stop()
        #expect(!session.isRecording)
        #expect(recorder.stopCalls == 1)
        #expect(box.outcome == .ready(clip))
        #expect(!timer.isRunning)
    }

    @Test("Declined consent returns the notice outcome")
    func declinedConsent() async {
        let recorder = FakeVideoRecorder()
        recorder.startOutcome = .declined
        let box = VideoOutcomeBox()
        let session = VideoTests.makeSession(recorder: recorder, box: box)

        await session.start(source: .form)
        #expect(!session.isRecording)
        #expect(box.outcome == .declined)
    }

    @Test("Auto-stop at 30 s with a soft haptic")
    func autoStopAtCap() async {
        let recorder = FakeVideoRecorder()
        let clip = try? VideoTests.makeClip()
        recorder.stopResult = clip.map { .finished($0) } ?? .failed
        let timer = FakeVideoTimer()
        let haptics = FakeVideoHaptics()
        let box = VideoOutcomeBox()
        let clock = VideoClockBox()
        let session = FeedbackDuckVideoSession(
            recorder: recorder,
            transcoder: FakeVideoTranscoder(),
            haptics: haptics,
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: timer,
            allowsRecording: { true },
            now: { clock.now },
            onOutcome: { box.outcome = $0 }
        )

        await session.start(source: .bubble)
        clock.now = clock.now.advanced(by: .seconds(31))
        timer.fireTick()
        #expect(await waitUntil { box.outcome != nil })
        #expect(recorder.stopCalls == 1)
        #expect(haptics.softCalls == 1)
        #expect(box.outcome == clip.map { FeedbackDuckVideoOutcome.ready($0) })
    }

    @Test("Background, audio, lock, rotation, and capture errors each stop and keep")
    func interruptionStopAndKeep() async throws {
        let clip = try VideoTests.makeClip()
        for reason in [
            FeedbackDuckVideoAutoStopReason.background,
            .audioInterruption,
            .protectedData,
            .rotation,
            // swiftlint:disable trailing_comma
            .captureErrors,
            .system,
            // swiftlint:enable trailing_comma
        ] {
            let recorder = FakeVideoRecorder()
            recorder.stopResult = .finished(clip)
            let box = VideoOutcomeBox()
            let session = VideoTests.makeSession(recorder: recorder, box: box)
            await session.start(source: .bubble)
            recorder.onAutoStop?(reason)
            #expect(await waitUntil { box.outcome != nil })
            #expect(recorder.stopCalls == 1)
            #expect(box.outcome == .ready(clip))
        }
    }

    @Test("A clip under one second is dropped, and an unavailable recorder reports")
    func shortClipAndUnavailable() async {
        let recorder = FakeVideoRecorder()
        recorder.stopResult = .droppedTooShort
        let box = VideoOutcomeBox()
        let session = VideoTests.makeSession(recorder: recorder, box: box)
        await session.start(source: .bubble)
        await session.stop()
        #expect(box.outcome == .droppedTooShort)

        recorder.isAvailable = false
        let unavailableBox = VideoOutcomeBox()
        let unavailableSession = VideoTests.makeSession(recorder: recorder, box: unavailableBox)
        await unavailableSession.start(source: .bubble)
        #expect(unavailableBox.outcome == .unavailable)
    }

    @Test("Opt-in videoAudio checks permission only when enabled and falls back cleanly")
    func optInVideoMicAudioFlow() async {
        // Default off: never requests microphone permission.
        let audioDefault = FakeAudioSessionController()
        let recorderDefault = FakeVideoRecorder()
        let sessionDefault = FeedbackDuckVideoSession(
            recorder: recorderDefault,
            transcoder: FakeVideoTranscoder(),
            haptics: FakeVideoHaptics(),
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: FakeVideoTimer(),
            audioSession: audioDefault,
            allowsRecording: { true },
            allowsMicAudio: { false },
            onOutcome: { _ in }
        )
        await sessionDefault.start(source: .form)
        #expect(audioDefault.requestPermissionCalls == 0)
        #expect(recorderDefault.lastIncludeAudio == false)
        #expect(!sessionDefault.isRecordingAudio)
        sessionDefault.cancel()

        // Opt-in enabled but host omitted NSMicrophoneUsageDescription: never prompts, records muted.
        let audioMissingKey = FakeAudioSessionController()
        audioMissingKey.hasMicrophoneUsageDescription = false
        let recorderMissingKey = FakeVideoRecorder()
        let sessionMissingKey = FeedbackDuckVideoSession(
            recorder: recorderMissingKey,
            transcoder: FakeVideoTranscoder(),
            haptics: FakeVideoHaptics(),
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: FakeVideoTimer(),
            audioSession: audioMissingKey,
            allowsRecording: { true },
            allowsMicAudio: { true },
            onOutcome: { _ in }
        )
        await sessionMissingKey.start(source: .form)
        #expect(audioMissingKey.requestPermissionCalls == 0)
        #expect(recorderMissingKey.lastIncludeAudio == false)
        #expect(!sessionMissingKey.isRecordingAudio)
        sessionMissingKey.cancel()
    }

    @Test("Opt-in videoAudio handles permission denial and zero-audio fallback")
    func optInVideoMicAudioDeniedAndGranted() async throws {
        // Opt-in enabled and user denies mic: records muted with fallback flag set.
        let audioDenied = FakeAudioSessionController()
        audioDenied.requestedPermissionResult = false
        let recorderDenied = FakeVideoRecorder()
        let sessionDenied = FeedbackDuckVideoSession(
            recorder: recorderDenied,
            transcoder: FakeVideoTranscoder(),
            haptics: FakeVideoHaptics(),
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: FakeVideoTimer(),
            audioSession: audioDenied,
            allowsRecording: { true },
            allowsMicAudio: { true },
            onOutcome: { _ in }
        )
        await sessionDenied.start(source: .form)
        #expect(audioDenied.requestPermissionCalls == 1)
        #expect(recorderDenied.lastIncludeAudio == false)
        #expect(sessionDenied.didFallbackToMutedAudio)
        sessionDenied.cancel()

        // Opt-in enabled and granted: records with mic active, zero captured audio triggers fallback note.
        let audioGranted = FakeAudioSessionController()
        audioGranted.requestedPermissionResult = true
        let recorderGranted = FakeVideoRecorder()
        recorderGranted.stopResult = try .finished(VideoTests.makeClip(hasAudio: false))
        let sessionGranted = FeedbackDuckVideoSession(
            recorder: recorderGranted,
            transcoder: FakeVideoTranscoder(),
            haptics: FakeVideoHaptics(),
            strings: FeedbackDuckStrings(appName: "Demo"),
            timer: FakeVideoTimer(),
            audioSession: audioGranted,
            allowsRecording: { true },
            allowsMicAudio: { true },
            onOutcome: { _ in }
        )
        await sessionGranted.start(source: .bubble)
        #expect(audioGranted.requestPermissionCalls == 1)
        #expect(recorderGranted.lastIncludeAudio == true)
        #expect(sessionGranted.isRecordingAudio)
        await sessionGranted.stop()
        #expect(!sessionGranted.isRecordingAudio)
        #expect(sessionGranted.didFallbackToMutedAudio)
    }
}
