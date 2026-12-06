import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Screenshot Editor, Edit-After-Failure & Preview JSON", .serialized)
@MainActor
struct ScreenshotEditorAndPreviewTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Failed editor Done keeps marks, sets screenshot_invalid error, and returns false (9.11.1)")
    func editorDoneFailureKeepsMarksAndSetsError() async throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let cgImage = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 255, green: 255, blue: 255)
        )
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: UIImage(cgImage: cgImage, scale: 1.0, orientation: .up),
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        let originalMark = ScreenshotMark.box(rect: CGRect(x: 10, y: 10, width: 40, height: 40))
        model.screenshotMarks = [originalMark]
        let newMarks: [ScreenshotMark] = [
            originalMark,
            // swiftlint:disable:next trailing_comma
            .hide(rect: CGRect(x: 20, y: 80, width: 60, height: 30)),
        ]

        let saved = await model.commitEditorMarks(newMarks) { _, _ in nil }
        #expect(!saved)
        #expect(model.editorError == "Remove the screenshot and try again.")
        #expect(model.screenshotMarks == [originalMark])
        #expect(model.attachedScreenshotData == nil)
        #expect(!model.isEncodingScreenshot)
    }

    @Test("Successful editor Done turns switch ON and updates marks (9.11.10)")
    func editorDoneSuccessTurnsSwitchOn() async throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let cgImage = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 255, green: 255, blue: 255)
        )
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: UIImage(cgImage: cgImage, scale: 1.0, orientation: .up),
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        model.isScreenshotAttached = false
        let marks: [ScreenshotMark] = [.hide(rect: CGRect(x: 20, y: 40, width: 50, height: 50))]

        let saved = await model.commitEditorMarks(marks)
        #expect(saved)
        #expect(model.isScreenshotAttached)
        #expect(model.screenshotMarks == marks)
        #expect(model.attachedScreenshotData != nil)
        #expect(model.editorError == nil)
        #expect(model.screenshotError == nil)
    }

    @Test("Edit after failed send keeps sent JPEG editable and excludes base64 from preview")
    func editAfterFailedSendAndPreviewExcludesBase64() async throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let transport = FakeTransport(responses: [
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 400, body: #"{"error":"invalid:message"}"#),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        let cgImage = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 240, height: 480, red: 220, green: 230, blue: 240)
        )
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: UIImage(cgImage: cgImage, scale: 1.0, orientation: .up),
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        model.message = "Broken layout"
        model.screenshotMarks = [.box(rect: CGRect(x: 20, y: 20, width: 60, height: 60))]
        model.isScreenshotAttached = true

        #expect(await model.validateAndPreparePreview())
        let sentData = try #require(model.preparedReport?.screenshotData)
        let sentBase64 = sentData.base64EncodedString()
        let preview = try #require(model.previewData)
        #expect(!preview.exactJSON.contains("screenshot"))
        #expect(!preview.exactJSON.contains(sentBase64))
        #expect(preview.rows.allSatisfy { !$0.value.contains(sentBase64) })

        await model.sendPreparedReport()
        #expect(model.resultKind == .rejected)

        await model.handleResultSecondary()
        #expect(model.hasScreenshotRow)
        #expect(model.isScreenshotAttached)
        #expect(model.screenshotMarks.isEmpty)
        #expect(model.attachedScreenshotData == sentData)

        model.openEditor()
        #expect(model.path == [.editor])
        let editableCG = try #require(model.editableImage?.cgImage)
        #expect(editableCG.width == 240)
        #expect(editableCG.height == 480)
    }
}
