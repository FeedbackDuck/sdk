@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Voice Form Review Fixes", .serialized)
@MainActor
struct VoiceFormReviewFixesTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "3.0.0",
        build: "1",
        locale: "en-US"
    )

    @Test("Typing during recording re-anchors without duplicating or dropping dictated text")
    func typingDuringRecordingReanchorsWithoutDuplicatesOrDrops() async {
        let transcriber = FakeTranscriber()
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: FakeAudioSessionController(),
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { FakeAudioWriter() },
            transcriber: transcriber,
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer()
        )
        let model = makeFormModel(voiceRecorder: recorder)
        model.message = "App"

        await model.startVoiceRecording()
        #expect(await waitUntil { recorder.isTranscriberReady })

        transcriber.emitTranscript(finalized: "", volatile: "crashes")
        #expect(await waitUntil { model.message == "App crashes" })

        model.message = "App crashes badly"
        transcriber.emitTranscript(finalized: "crashes", volatile: "on launch")
        #expect(await waitUntil { model.message == "App crashes badly on launch" })

        model.message = "My App crashes badly on launch!"
        transcriber.emitTranscript(finalized: "crashes on launch.", volatile: "please fix")
        #expect(await waitUntil { model.message == "My App crashes badly on launch! please fix" })

        transcriber.emitTranscript(finalized: "crashes on launch.", volatile: "please fix soon")
        #expect(await waitUntil { model.message == "My App crashes badly on launch! please fix soon" })

        model.cancelVoiceRecording()
        #expect(await waitUntil { recorder.state == .idle })
    }

    @Test("Dismissing runtime cancels active recording on registered form model and restores session")
    func runtimeDismissCancelsActiveRecording() async throws {
        let session = FakeAudioSessionController()
        let engine = FakeRecordingEngine()
        let writer = FakeAudioWriter()
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in engine },
            writerFactory: { writer },
            transcriber: AudioOnlyTranscriber(),
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer()
        )
        let model = makeFormModel(voiceRecorder: recorder)
        let defaults = try #require(UserDefaults(suiteName: "VoiceDismissTest"))
        let runtime = FeedbackDuckRuntime(
            config: FeedbackDuckConfig(appId: "demo-ios", appName: "Demo", endpoint: TestSupport.endpoint),
            state: FeedbackDuckState(),
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            client: FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint),
            preferences: FeedbackDuckPreferences(defaults: defaults),
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        runtime.registerActiveFormModel(model)

        await model.startVoiceRecording()
        #expect(model.isRecordingVoice)
        #expect(recorder.state == .recording)

        runtime.dismiss()
        let cancelled = await waitUntil {
            !model.isRecordingVoice
                && recorder.state == .idle
                && engine.stopCount == 1
                && writer.cancelCount == 1
                && session.restoreCalls.count == 1
        }
        #expect(cancelled)
    }

    private func makeFormModel(voiceRecorder: FeedbackDuckVoiceRecorder) -> FeedbackDuckFormModel {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(
            transport: FakeTransport(responses: [FakeTransport.http(status: 201)]),
            endpoint: TestSupport.endpoint
        )
        return FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            fields: FeedbackDuckFields(voice: .optional),
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            voiceRecorder: voiceRecorder,
            voicePlayer: FeedbackDuckAudioPlayer(
                sessionController: FakeAudioSessionController(),
                engine: FakePlaybackEngine()
            )
        )
    }
}
