@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Voice Form Rules & Transcript Merge", .serialized)
@MainActor
struct VoiceFormAndTranscriptTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "3.0.0",
        build: "1",
        locale: "en-US"
    )

    @Test("Transcript merger preserves typed prefix and formats M:SS")
    func transcriptMergeAndDurationFormatting() {
        #expect(FeedbackDuckTranscriptMerger.merge(transcript: "Hello", into: "") == "Hello")
        #expect(
            FeedbackDuckTranscriptMerger.merge(transcript: "crashes on save", into: "Settings page")
                == "Settings page crashes on save"
        )
        #expect(
            FeedbackDuckTranscriptMerger.merge(transcript: "crashes on save", into: "Settings page ")
                == "Settings page crashes on save"
        )
        #expect(
            FeedbackDuckTranscriptMerger.merge(transcript: "crashes on save", into: "Settings page\n")
                == "Settings page\ncrashes on save"
        )
        #expect(
            FeedbackDuckTranscriptMerger.merge(transcript: "   ", into: "Typed note")
                == "Typed note"
        )

        #expect(FeedbackDuckTranscriptMerger.formatDuration(seconds: 0) == "0:00")
        #expect(FeedbackDuckTranscriptMerger.formatDuration(seconds: 5) == "0:05")
        #expect(FeedbackDuckTranscriptMerger.formatDuration(seconds: 120) == "2:00")
        #expect(FeedbackDuckTranscriptMerger.formatDuration(durationMs: 1100) == "0:01")
    }

    @Test("Mic visibility rules: hidden when off or publicRepo, visible when optional and private")
    func micVisibilityRules() {
        let offModel = makeFormModel(fields: FeedbackDuckFields(voice: .off), isPublicRepo: false)
        #expect(!offModel.canShowMicButton)

        let optionalModel = makeFormModel(fields: FeedbackDuckFields(voice: .optional), isPublicRepo: false)
        #expect(optionalModel.canShowMicButton)

        let publicModel = makeFormModel(
            fields: FeedbackDuckFields(voice: .optional),
            isPublicRepo: true,
            publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo")
        )
        #expect(!publicModel.canShowMicButton)
    }

    @Test("Denied mic permission shows inline note and does not start recording")
    func permissionDeniedFlow() async {
        let session = FakeAudioSessionController()
        session.permission = .undetermined
        session.requestedPermissionResult = false
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { FakeAudioWriter() },
            transcriber: FakeTranscriber(),
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer()
        )
        let model = makeFormModel(
            fields: FeedbackDuckFields(voice: .optional),
            voiceRecorder: recorder
        )

        await model.startVoiceRecording()
        #expect(session.requestPermissionCalls == 1)
        #expect(model.voicePermissionDenied)
        #expect(!model.isRecordingVoice)
        #expect(session.beginRecordingCalls == 0)
    }

    @Test("Live transcript merges into existing text while download/typing stays active, and sets dictated")
    func liveTranscriptMergeAndPostStopDefaultOff() async throws {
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

        let model = makeFormModel(
            fields: FeedbackDuckFields(voice: .optional),
            voiceRecorder: recorder
        )

        model.message = "App freezes"
        await model.startVoiceRecording()
        #expect(model.isRecordingVoice)

        let transcriberReady = await waitUntil { recorder.isTranscriberReady }
        #expect(transcriberReady)

        transcriber.emitAssetState(.downloading(0.4))
        let sawDownload = await waitUntil { model.isDownloadingSpeechModel }
        #expect(sawDownload)
        #expect(model.speechDownloadProgress == 0.4)

        // User can keep typing during model download before transcript arrives.
        model.message = "App freezes on launch"

        transcriber.emitAssetState(.ready)
        transcriber.emitTranscript(finalized: "", volatile: "after login")
        let sawFirstMerge = await waitUntil { model.message == "App freezes on launch after login" }
        #expect(sawFirstMerge)

        transcriber.emitTranscript(finalized: "after login.", volatile: "please fix")
        let sawSecondMerge = await waitUntil { model.message == "App freezes on launch after login. please fix" }
        #expect(sawSecondMerge)
        #expect(model.dictated)

        clock.advance(by: 3.0)
        await model.stopVoiceRecording()

        #expect(!model.isRecordingVoice)
        #expect(model.hasVoiceNoteRow)
        #expect(!model.isVoiceNoteAttached)
        #expect(model.voiceNote == nil)
        #expect(model.recordedVoiceNote?.durationMs == 3000)
        #expect(model.recordedVoiceNote?.dictated == true)

        #expect(await model.validateAndPreparePreview())
        let prepared = try #require(model.preparedReport)
        #expect(prepared.voiceNote == nil)
        #expect(prepared.dictated == true)
    }

    @Test("Send allowed with empty message only when voice note is attached")
    func sendEnabledRulesAndPreviewDelete() async throws {
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 201, body: TestSupport.uploadsBody(["audio"])),
            FakeTransport.http(status: 200),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let model = makeFormModel(
            fields: FeedbackDuckFields(voice: .optional),
            transport: transport
        )

        model.recordedVoiceNote = VoiceNote(
            m4aData: Data(repeating: 0xAB, count: 128),
            durationMs: 2500,
            dictated: false
        )
        model.isVoiceNoteAttached = false

        #expect(!model.canPreview)
        #expect(await !(model.validateAndPreparePreview()))
        #expect(model.messageError != nil)

        model.isVoiceNoteAttached = true
        #expect(model.canPreview)
        #expect(await model.validateAndPreparePreview())

        let prepared = try #require(model.preparedReport)
        #expect(prepared.message.isEmpty)
        #expect(prepared.voiceNote != nil)
        #expect(prepared.dictated == nil)

        // Deleting voice note on Preview with empty message returns to Form.
        model.deleteVoiceNote()
        #expect(model.path.isEmpty)
        #expect(model.preparedReport == nil)
        #expect(!model.hasVoiceNoteRow)

        model.recordedVoiceNote = VoiceNote(
            m4aData: Data(repeating: 0xCD, count: 64),
            durationMs: 1800,
            dictated: false
        )
        model.isVoiceNoteAttached = true
        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()

        #expect(model.resultKind == .delivered)
        try VoiceUploadAssertions.uploadedVoiceNote(transport, bytes: 64, filledWith: 0xCD)
    }

    @Test("Denied speech permission falls back to audio-only recording without blocking typing")
    func speechDeniedFallsBackToAudioOnly() async {
        let session = FakeAudioSessionController()
        let transcriber = FakeTranscriber()
        transcriber.permissionResult = false
        let clock = FakeClock()
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in FakeRecordingEngine() },
            writerFactory: { FakeAudioWriter() },
            transcriber: transcriber,
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer(),
            now: { clock.now }
        )
        let model = makeFormModel(fields: FeedbackDuckFields(voice: .optional), voiceRecorder: recorder)

        await model.startVoiceRecording()
        #expect(model.isRecordingVoice)
        #expect(!model.voicePermissionDenied)
        #expect(model.speechAssetState == .unavailable)

        clock.advance(by: 1.5)
        await model.stopVoiceRecording()
        #expect(model.recordedVoiceNote?.durationMs == 1500)
        #expect(model.recordedVoiceNote?.dictated == false)
    }

    @Test("Edit after audio rejection restores attached voice note and shows audio error")
    func editAfterAudioRejectionRestoresVoiceNote() async {
        let rejectBody = #"{"error":"invalid:audio"}"#
        let transport = FakeTransport(responses: [FakeTransport.http(status: 400, body: rejectBody)])
        let model = makeFormModel(fields: FeedbackDuckFields(voice: .optional), transport: transport)
        model.message = "Spoken note"
        model.recordedVoiceNote = VoiceNote(
            m4aData: Data(repeating: 0xEF, count: 96),
            durationMs: 2100,
            dictated: true
        )
        model.isVoiceNoteAttached = true
        model.dictated = true

        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()
        #expect(model.resultKind == .rejected)

        model.editAfterFailure()
        #expect(model.voiceNote != nil)
        #expect(model.isVoiceNoteAttached)
        #expect(model.dictated)
        #expect(model.voiceError == "Remove the voice note and try again.")
        #expect(model.path.isEmpty)
    }

    private func makeFormModel(
        fields: FeedbackDuckFields = .default,
        isPublicRepo: Bool = false,
        publicRepo: FeedbackDuckPublicRepo? = nil,
        transport: FakeTransport = FakeTransport(responses: [FakeTransport.http(status: 201)]),
        voiceRecorder: FeedbackDuckVoiceRecorder? = nil
    ) -> FeedbackDuckFormModel {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        return FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: isPublicRepo,
            publicRepo: publicRepo,
            fields: fields,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            voiceRecorder: voiceRecorder ?? FeedbackDuckVoiceRecorder(
                sessionController: FakeAudioSessionController(),
                engineFactory: { _ in FakeRecordingEngine() },
                writerFactory: { FakeAudioWriter() },
                transcriber: AudioOnlyTranscriber(),
                haptics: FakeHapticPlayer(),
                timer: FakeRecorderTimer()
            ),
            voicePlayer: FeedbackDuckAudioPlayer(
                sessionController: FakeAudioSessionController(),
                engine: FakePlaybackEngine()
            )
        )
    }
}

/// File-scope checks that keep the suite body small.
enum VoiceUploadAssertions {
    /// Uploads, then one PUT of the audio bytes, then a report that names the ID.
    static func uploadedVoiceNote(_ transport: FakeTransport, bytes: Int, filledWith: UInt8) throws {
        let requests = transport.recordedRequests()
        #expect(requests.count == 3)
        #expect(requests[0].url?.path == "/v2/uploads")
        #expect(requests[0].contentType == "application/json")
        let uploadsJSON = try TestSupport.json(requests[0].body)
        let files = try #require(uploadsJSON["files"] as? [[String: Any]])
        #expect(files.count == 1)
        #expect(files.first?["kind"] as? String == "audio")
        #expect(files.first?["type"] as? String == "audio/mp4")
        #expect(files.first?["size"] as? Int == bytes)

        #expect(requests[1].method == "PUT")
        #expect(requests[1].timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        #expect(requests[1].body == Data(repeating: filledWith, count: bytes))

        #expect(requests[2].url?.path == "/v2/feedback")
        let reportJSON = try TestSupport.json(requests[2].body)
        #expect(TestSupport.media(in: reportJSON)?["audio"] == TestSupport.uploadID("audio"))
    }
}
