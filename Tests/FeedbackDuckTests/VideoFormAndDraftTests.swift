@testable import FeedbackDuck
import Foundation
import Testing

// MARK: - Form model

@Suite("Screen Video Form", .serialized)
@MainActor
struct VideoFormModelTests {
    @Test("Record button follows video mode, repo visibility, and availability")
    func recordButtonVisibility() {
        #expect(Self.model(fields: FeedbackDuckFields(video: .optional)).canShowRecordButton)
        #expect(!Self.model(fields: .default).canShowRecordButton)

        let session = FakeVideoSession()
        session.isAvailable = false
        #expect(!Self.model(fields: FeedbackDuckFields(video: .optional), session: session).canShowRecordButton)

        #expect(
            !Self.model(
                fields: FeedbackDuckFields(video: .optional),
                isPublicRepo: true,
                publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo")
            ).canShowRecordButton
        )
    }

    @Test("Consent decline and capture failures show one inline notice")
    func noticeOutcomes() {
        let model = Self.model(fields: FeedbackDuckFields(video: .optional))
        model.applyVideoOutcome(.declined)
        #expect(model.videoError == "Screen recording was not allowed. You can try again.")
        model.applyVideoOutcome(.droppedTooShort)
        #expect(model.videoError == "The video was too short. Record at least 1 second.")
        model.applyVideoOutcome(.tooLarge)
        #expect(model.videoError == "The video is still too large. Try a shorter recording.")
    }

    @Test("A video alone unlocks Preview and travels to the report")
    func emptyMessageWithVideo() async throws {
        let clip = try VideoTests.makeClip(durationMs: 24000)
        let model = Self.model(fields: FeedbackDuckFields(video: .optional))
        model.applyVideoOutcome(.ready(clip))

        #expect(model.hasVideoRow)
        #expect(model.canPreview)
        #expect(await model.validateAndPreparePreview())
        #expect(model.preparedReport?.videoClip == clip)
        #expect(model.preparedReport?.message.isEmpty == true)
    }

    @Test("A public repo drops the clip and still requires a message")
    func publicRepoDropsVideo() async throws {
        let clip = try VideoTests.makeClip()
        let model = Self.model(
            fields: FeedbackDuckFields(video: .optional),
            isPublicRepo: true,
            publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo")
        )
        model.recordedVideoClip = clip
        #expect(!model.hasVideoRow)
        #expect(!model.canPreview)
        #expect(await !(model.validateAndPreparePreview()))
        #expect(model.messageError != nil)

        model.message = "Public note"
        #expect(await model.validateAndPreparePreview())
        #expect(model.preparedReport?.videoClip == nil)
    }

    @Test("Deleting the clip on Preview returns to the form and removes the temp file")
    func deleteClipOnPreview() async throws {
        let clip = try VideoTests.makeClip()
        let url = clip.fileURL
        let model = Self.model(fields: FeedbackDuckFields(video: .optional))
        model.applyVideoOutcome(.ready(clip))
        #expect(await model.validateAndPreparePreview())
        #expect(!model.path.isEmpty)

        model.deleteVideoClip()
        #expect(model.recordedVideoClip == nil)
        #expect(!model.hasVideoRow)
        #expect(model.preparedReport == nil)
        #expect(model.path.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("The trim offer replaces the clip with the last 20 s result")
    func trimOffer() async throws {
        let over = try VideoTests.makeClip(sizeBytes: 5_000_000)
        let trimmed = try VideoTests.makeClip(sizeBytes: 2_000_000)
        let session = FakeVideoSession()
        session.trimOutcome = .ready(trimmed)
        let model = Self.model(fields: FeedbackDuckFields(video: .optional), session: session)
        model.applyVideoOutcome(.needsTrim(over))
        #expect(model.videoNeedsTrim)

        await model.trimVideoClip()
        #expect(session.trimCalls == [over])
        #expect(model.recordedVideoClip == trimmed)
        #expect(!model.videoNeedsTrim)
        #expect(!FileManager.default.fileExists(atPath: over.fileURL.path))
    }

    @Test("Sending uploads the clip with the 120 s timeout and names the video ID")
    func sendUploadsVideo() async throws {
        let clip = try VideoTests.makeClip(durationMs: 4000, sizeBytes: 256)
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["video"]))],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 200)
        )
        let model = Self.model(fields: FeedbackDuckFields(video: .optional), transport: transport)
        model.applyVideoOutcome(.ready(clip))
        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()

        #expect(model.resultKind == .delivered)
        let requests = transport.requests
        // `#require` stops here, so a short list fails the test and does not crash the run.
        try #require(requests.count == 3)
        let uploadsJSON = try TestSupport.json(requests[0].body)
        let files = try #require(uploadsJSON["files"] as? [[String: Any]])
        #expect(files.first?["kind"] as? String == "video")
        #expect(files.first?["type"] as? String == "video/mp4")

        #expect(requests[1].method == "PUT")
        #expect(requests[1].timeoutInterval == FeedbackDuckContract.videoUploadTimeout)
        #expect(requests[1].body?.count == 256)

        let reportJSON = try TestSupport.json(requests[2].body)
        #expect(TestSupport.media(in: reportJSON)?["video"] == TestSupport.uploadID("video"))
    }

    @Test("Draft label uses the media name, and a voice note wins over a video")
    func draftLabels() throws {
        let video = try VideoTests.makeClip(durationMs: 24000)
        let voice = VoiceNote(m4aData: Data([0x01]), durationMs: 2000, dictated: false)
        let diagnostics = UploadFixtures.diagnostics

        let videoOnly = FeedbackReport(
            appId: "demo-ios",
            reportId: "video-only",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "",
            email: nil,
            videoClip: video,
            diagnostics: diagnostics
        )
        #expect(videoOnly.draftLabel == "Screen video (0:24)")

        let both = FeedbackReport(
            appId: "demo-ios",
            reportId: "both-media",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "",
            email: nil,
            voiceNote: voice,
            videoClip: video,
            diagnostics: diagnostics
        )
        #expect(both.draftLabel == "Voice note (0:02)")

        let titled = FeedbackReport(
            appId: "demo-ios",
            reportId: "titled",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: "Checkout crashes",
            message: "",
            email: nil,
            videoClip: video,
            diagnostics: diagnostics
        )
        #expect(titled.draftLabel == "Checkout crashes")
    }

    private static func model(
        fields: FeedbackDuckFields = .default,
        isPublicRepo: Bool = false,
        publicRepo: FeedbackDuckPublicRepo? = nil,
        transport: ScriptedTransport = ScriptedTransport(reports: [.http(status: 201)]),
        session: FakeVideoSession = FakeVideoSession()
    ) -> FeedbackDuckFormModel {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        return FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: isPublicRepo,
            publicRepo: publicRepo,
            fields: fields,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: UploadFixtures.diagnostics,
            store: store,
            client: client,
            videoSession: session
        )
    }
}

// MARK: - Drafts

@Suite("Screen Video Drafts", .serialized)
struct VideoDraftStoreTests {
    @Test("Schema 4 round trip keeps the video sidecar path, duration, and size")
    func roundTrip() async throws {
        let memory = FeedbackDuckMemoryStore()
        let clips = FakeDraftClips()
        let clip = try VideoTests.makeClip(durationMs: 12000, sizeBytes: 1_200_000)
        let report = try VideoTests.report(clip: clip)
        let store = FeedbackDuckDraftStore(files: memory, clips: clips)

        try await store.saveDraft(report)
        let raw = try #require(try memory.read())
        let json = try #require(
            try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        )
        #expect(json["schemaVersion"] as? Int == 4)
        let storedClip = try #require(json["draftVideoClip"] as? [String: Any])
        #expect(storedClip["durationMs"] as? Int == 12000)
        #expect(storedClip["sizeBytes"] as? Int == 1_200_000)
        #expect(clips.names.count == 1)

        let reopened = FeedbackDuckDraftStore(files: memory, clips: clips)
        let loaded = try #require(await reopened.pendingDraft())
        #expect(loaded.videoClip?.durationMs == 12000)
        #expect(loaded.videoClip?.sizeBytes == 1_200_000)
        #expect(loaded.videoClip?.hasAudio == false)
        #expect(loaded.videoClip?.fileURL.lastPathComponent == clips.names.first)
        #expect(loaded.videoClip?.fileURL.path.hasPrefix(clips.directory.path) == true)
    }

    @Test("Schema 4 round trip preserves videoClip hasAudio flag across restarts")
    func roundTripPreservesHasAudio() async throws {
        let memory = FeedbackDuckMemoryStore()
        let clips = FakeDraftClips()
        let clip = try VideoTests.makeClip(durationMs: 9000, sizeBytes: 500_000, hasAudio: true)
        let report = try VideoTests.report(clip: clip)
        let store = FeedbackDuckDraftStore(files: memory, clips: clips)

        try await store.saveDraft(report)
        let reopened = FeedbackDuckDraftStore(files: memory, clips: clips)
        let loaded = try #require(await reopened.pendingDraft())
        #expect(loaded.videoClip?.hasAudio == true)
    }

    @Test("A schema 3 draft still loads and upgrades to 4 on the next save")
    func migrationFromThree() async throws {
        let legacyJSON = """
        {"schemaVersion":3,"installId":"AAAAAAAAAAAAAAAAAAAAAA","draftWasRetryable":false,\
        "draft":{"v":1,"appId":"test-app","reportId":"33333333-3333-4333-8333-333333333333",\
        "installId":"AAAAAAAAAAAAAAAAAAAAAA","type":"bug","message":"Saved in v3",\
        "diagnostics":{"platform":"ios","osVersion":"27.2.0","appVersion":"1.0.0","build":"1","locale":"en-US"}}}
        """
        let memory = FeedbackDuckMemoryStore(initial: Data(legacyJSON.utf8))
        let clips = FakeDraftClips()
        let store = FeedbackDuckDraftStore(files: memory, clips: clips)

        let loaded = try #require(await store.pendingDraft())
        #expect(loaded.message == "Saved in v3")
        #expect(loaded.videoClip == nil)

        try await store.saveDraft(loaded)
        let raw = try #require(try memory.read())
        let json = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 4)
    }

    @Test("A missing sidecar file drops the clip silently")
    func missingSidecar() async throws {
        let memory = FeedbackDuckMemoryStore()
        let clips = FakeDraftClips()
        let store = FeedbackDuckDraftStore(files: memory, clips: clips)
        try await store.saveDraft(VideoTests.report(clip: VideoTests.makeClip()))

        for name in clips.names {
            clips.remove(name)
        }
        let reopened = FeedbackDuckDraftStore(files: memory, clips: clips)
        let loaded = try #require(await reopened.pendingDraft())
        #expect(loaded.videoClip == nil)
        #expect(loaded.message == "Video report")
    }

    @Test("Send success, discard, and clip delete each remove the sidecar")
    func sidecarDeletion() async throws {
        let memory = FeedbackDuckMemoryStore()
        let clips = FakeDraftClips()
        let store = FeedbackDuckDraftStore(files: memory, clips: clips)
        let report = try VideoTests.report(clip: VideoTests.makeClip())

        try await store.saveDraft(report)
        #expect(clips.names.count == 1)
        try await store.clearDraft(reportId: report.reportId)
        #expect(clips.names.isEmpty)

        let second = try VideoTests.report(clip: VideoTests.makeClip(), reportId: "second")
        try await store.saveDraft(second)
        #expect(clips.names.count == 1)
        try await store.discardDraft()
        #expect(clips.names.isEmpty)

        let third = try VideoTests.report(clip: VideoTests.makeClip(), reportId: "third")
        try await store.saveDraft(third)
        #expect(clips.names.count == 1)
        try await store.removeDraftVideoClip()
        #expect(clips.names.isEmpty)
        #expect(await store.pendingDraft()?.videoClip == nil)
    }
}
