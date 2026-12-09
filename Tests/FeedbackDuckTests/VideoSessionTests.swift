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
}
