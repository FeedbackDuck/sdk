@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Draft Store & Diagnostics")
struct DraftStoreTests {
    private static let sampleDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2.0",
        appVersion: "1.0.0",
        build: "1",
        locale: "en-US"
    )

    private static func makeReport(
        reportId: String = "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f",
        installId: String = "AAAAAAAAAAAAAAAAAAAAAA",
        message: String = "It froze on launch"
    ) -> FeedbackReport {
        FeedbackReport(
            appId: "test-app",
            reportId: reportId,
            installId: installId,
            type: .bug,
            title: "Crash",
            message: message,
            email: "user@example.com",
            diagnostics: sampleDiagnostics
        )
    }

    @Test("Draft clears only when reportId matches")
    func clearOnlyOnMatchingReportId() async throws {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)
        let first = Self.makeReport(reportId: "11111111-1111-4111-8111-111111111111")

        try await store.saveDraft(first)
        try await store.clearDraft(reportId: "22222222-2222-4222-8222-222222222222")
        #expect(await store.pendingDraft() == first)

        try await store.clearDraft(reportId: first.reportId)
        #expect(await store.pendingDraft() == nil)
    }

    @Test("InstallId is 22 base64url chars and survives write failure in memory")
    func installIdGenerationAndWriteFailure() async {
        struct WriteFailure: Error {}
        let memory = FeedbackDuckMemoryStore(writeError: WriteFailure())
        let store = FeedbackDuckDraftStore(files: memory)

        let first = await store.installId()
        let second = await store.installId()

        #expect(first == second)
        #expect(first.count == 22)
        #expect(FeedbackDuckDraftStore.isInstallIDValid(first))
    }

    @Test("Corrupt data quarantines and recovers cleanly")
    func corruptFileQuarantine() async throws {
        let memory = FeedbackDuckMemoryStore(initial: Data("not json".utf8))
        let store = FeedbackDuckDraftStore(files: memory)

        #expect(await store.pendingDraft() == nil)
        #expect(memory.quarantineCount() == 1)
        #expect(await !(store.hasUnreadableFile()))

        let report = Self.makeReport()
        try await store.saveDraft(report)
        #expect(await store.pendingDraft() == report)
    }

    @Test("Read error is not cached and prevents overwriting file")
    func readErrorPreventsOverwrite() async {
        struct ReadFailure: Error {}
        let memory = FeedbackDuckMemoryStore(readError: ReadFailure())
        let store = FeedbackDuckDraftStore(files: memory)

        #expect(await store.hasUnreadableFile())
        await #expect(throws: FeedbackDuckStoreError.unreadableFile) {
            try await store.saveDraft(Self.makeReport())
        }
    }

    @Test("Auto-retry flag is true only after retryable result")
    func autoRetryFlag() async throws {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)

        try await store.saveDraft(Self.makeReport())
        #expect(await !(store.shouldAutoRetryOnLaunch()))

        try await store.recordResult(.retry(retryAfter: 60), reportId: Self.makeReport().reportId)
        #expect(await store.shouldAutoRetryOnLaunch())

        try await store.recordResult(.rejected(field: "message"), reportId: Self.makeReport().reportId)
        #expect(await !(store.shouldAutoRetryOnLaunch()))
    }

    @Test("Result applies only when stored draft reportId matches")
    func recordResultMatchesReportId() async throws {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)
        let first = Self.makeReport(reportId: "11111111-1111-4111-8111-111111111111")

        try await store.saveDraft(first)
        try await store.recordResult(.retry(retryAfter: 30), reportId: "22222222-2222-4222-8222-222222222222")
        #expect(await !(store.shouldAutoRetryOnLaunch()))

        try await store.recordResult(.retry(retryAfter: 30), reportId: first.reportId)
        #expect(await store.shouldAutoRetryOnLaunch())
    }

    @Test("Newer schemaVersion refuses writes and does not quarantine")
    func newerSchemaVersionIsUnreadableAndNotQuarantined() async throws {
        let newerJSON = Data(#"{"schemaVersion":99,"installId":"AAAAAAAAAAAAAAAAAAAAAA","futureField":true}"#.utf8)
        let memory = FeedbackDuckMemoryStore(initial: newerJSON)
        let store = FeedbackDuckDraftStore(files: memory)

        #expect(await store.hasUnreadableFile())
        #expect(memory.quarantineCount() == 0)
        #expect(try memory.read() == newerJSON)

        let report = Self.makeReport()
        await #expect(throws: FeedbackDuckStoreError.unreadableFile) {
            try await store.saveDraft(report)
        }
        await #expect(throws: FeedbackDuckStoreError.unreadableFile) {
            try await store.recordResult(.retry(retryAfter: 10), reportId: report.reportId)
        }
        await #expect(throws: FeedbackDuckStoreError.unreadableFile) {
            try await store.clearDraft(reportId: report.reportId)
        }
        await #expect(throws: FeedbackDuckStoreError.unreadableFile) {
            try await store.discardDraft()
        }
        #expect(memory.quarantineCount() == 0)
        #expect(try memory.read() == newerJSON)
    }

    @Test("Draft store reads legacy v1 and v2 files")
    func draftV1AndV2Migration() async throws {
        let v1JSON = """
        {"schemaVersion":1,"installId":"AAAAAAAAAAAAAAAAAAAAAA","draftWasRetryable":true,\
        "draft":{"v":1,"appId":"test-app","reportId":"11111111-1111-4111-8111-111111111111",\
        "installId":"AAAAAAAAAAAAAAAAAAAAAA","type":"bug","message":"Saved in v1",\
        "diagnostics":{"platform":"ios","osVersion":"27.2.0","appVersion":"1.0.0","build":"1","locale":"en-US"}}}
        """
        let v1Store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore(initial: Data(v1JSON.utf8)))
        let loadedV1 = try #require(await v1Store.pendingDraft())
        #expect(loadedV1.message == "Saved in v1")
        #expect(loadedV1.screenshotData == nil)
        #expect(loadedV1.voiceNote == nil)
        #expect(await v1Store.shouldAutoRetryOnLaunch())

        let legacyShot = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let v2JSON = """
        {"schemaVersion":2,"installId":"AAAAAAAAAAAAAAAAAAAAAA","draftWasRetryable":true,\
        "draft":{"v":1,"appId":"test-app","reportId":"22222222-2222-4222-8222-222222222222",\
        "installId":"AAAAAAAAAAAAAAAAAAAAAA","type":"bug","message":"Saved in v2",\
        "screenshot":"\(legacyShot.base64EncodedString())",\
        "diagnostics":{"platform":"ios","osVersion":"27.2.0","appVersion":"1.0.0","build":"1","locale":"en-US"}}}
        """
        let v2Store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore(initial: Data(v2JSON.utf8)))
        let loadedV2 = try #require(await v2Store.pendingDraft())
        #expect(loadedV2.message == "Saved in v2")
        #expect(loadedV2.screenshotData == legacyShot)
        #expect(loadedV2.voiceNote == nil)
    }

    @Test("Draft store writes v4 drafts with screenshot and voice note")
    func draftV4AttachmentsPersistence() async throws {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)
        let screenshot = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let voice = VoiceNote(m4aData: Data([0x00, 0x00, 0x00, 0x18]), durationMs: 4200, dictated: true)
        let v3Report = FeedbackReport(
            appId: "test-app",
            reportId: "33333333-3333-4333-8333-333333333333",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: "With attachments",
            message: "",
            email: nil,
            dictated: true,
            screenshotData: screenshot,
            voiceNote: voice,
            diagnostics: Self.sampleDiagnostics
        )
        try await store.saveDraft(v3Report)
        try await store.recordResult(.retry(retryAfter: 30), reportId: v3Report.reportId)

        let persistedData = try #require(try memory.read())
        let persistedJSON = try #require(
            try JSONSerialization.jsonObject(with: persistedData) as? [String: Any]
        )
        #expect(persistedJSON["schemaVersion"] as? Int == 4)

        let reopenedStore = FeedbackDuckDraftStore(files: memory)
        let loadedV3 = try #require(await reopenedStore.pendingDraft())
        #expect(loadedV3 == v3Report)
        #expect(loadedV3.screenshotData == screenshot)
        #expect(loadedV3.voiceNote == voice)
        #expect(loadedV3.dictated == true)
        #expect(await reopenedStore.shouldAutoRetryOnLaunch())

        try await reopenedStore.clearDraft(reportId: v3Report.reportId)
        #expect(await reopenedStore.pendingDraft() == nil)
    }

    @Test("Diagnostics builder clamps fields and falls back to unknown")
    func diagnosticsBuilder() {
        let diagnostics = FeedbackDuckDiagnosticsBuilder.make(
            bundle: Bundle(for: BundleMarker.self),
            locale: Locale(identifier: "ar_EG")
        )
        #expect(diagnostics.platform == "ios")
        #expect(!diagnostics.osVersion.isEmpty)
        #expect(diagnostics.appVersion == "unknown")
        #expect(diagnostics.build == "unknown")
        #expect(FeedbackDuckText.length(of: diagnostics.locale) <= FeedbackDuckContract.maximumLocaleLength)
        #expect(FeedbackDuckDiagnosticsBuilder.clamp("   ", to: 10) == "unknown")
    }
}

private final class BundleMarker {}
