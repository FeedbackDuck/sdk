@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("SDK Customization")
@MainActor
struct CustomizationTests {
    private static let diagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "1.5.1",
        build: "15",
        locale: "en-US"
    )

    @Test("A public repo slug marks the repo public and is available for the link")
    func publicRepoSlug() {
        let config = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo")
        )
        #expect(config.isPublic)
        #expect(config.hasPublicRepoSlug)
        #expect(config.effectiveFields.email == .off)

        let emptySlug = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            publicRepo: FeedbackDuckPublicRepo(slug: "   ")
        )
        #expect(emptySlug.isPublic)
        #expect(!emptySlug.hasPublicRepoSlug)
    }

    @Test("Preview placement defaults to inline and reaches the form model")
    func previewPlacement() throws {
        let config = FeedbackDuckConfig(appId: "demo", appName: "Demo", endpoint: TestSupport.endpoint)
        #expect(config.previewPlacement == .inline)
        #expect(try makeModel().previewPlacement == .inline)
        #expect(try makeModel(previewPlacement: .topBar).previewPlacement == .topBar)
    }

    @Test("Type list keeps order and drops duplicates")
    func typeNormalization() {
        let empty = FeedbackDuckTypeOption.normalized([])
        #expect(empty.map(\.kind) == [.bug, .idea, .other])

        let options = [
            FeedbackDuckTypeOption(kind: .idea, label: "Problem"),
            FeedbackDuckTypeOption(kind: .bug),
            // swiftlint:disable:next trailing_comma
            FeedbackDuckTypeOption(kind: .idea, label: "Duplicate"),
        ]
        let normalized = FeedbackDuckTypeOption.normalized(options)
        #expect(normalized.map(\.kind) == [.idea, .bug])
        #expect(normalized.first?.label == "Problem")

        let single = FeedbackDuckTypeOption.normalized([FeedbackDuckTypeOption(kind: .other)])
        #expect(single.map(\.kind) == [.other])
    }

    @Test("Required fields block Preview until filled")
    func requiredFieldGating() async throws {
        let model = try makeModel(
            fields: FeedbackDuckFields(title: .required, email: .required, screenshot: .optional)
        )
        model.message = "The app stops"
        #expect(!model.canPreview)

        model.title = "Crash"
        #expect(!model.canPreview)

        model.email = "not-an-email"
        #expect(model.canPreview)
        #expect(await !(model.validateAndPreparePreview()))
        #expect(model.emailError != nil)

        model.email = "me@example.com"
        #expect(await model.validateAndPreparePreview())
    }

    @Test("Voice mode defaults to off, supports optional, and is forced off on public repos")
    func voiceFieldMode() throws {
        let defaultConfig = FeedbackDuckConfig(appId: "demo", appName: "Demo", endpoint: TestSupport.endpoint)
        #expect(defaultConfig.fields.voice == .off)
        #expect(defaultConfig.effectiveFields.voice == .off)

        let optionalConfig = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            fields: FeedbackDuckFields(voice: .optional)
        )
        #expect(optionalConfig.effectiveFields.voice == .optional)

        let publicConfig = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo"),
            fields: FeedbackDuckFields(voice: .optional)
        )
        #expect(publicConfig.effectiveFields.voice == .off)

        let publicModel = try makeModel(
            isPublicRepo: true,
            fields: FeedbackDuckFields(voice: .optional)
        )
        #expect(publicModel.fields.voice == .off)
    }

    @Test("Video mode defaults to off, supports optional, and is forced off on public repos")
    func videoFieldMode() {
        let defaultConfig = FeedbackDuckConfig(appId: "demo", appName: "Demo", endpoint: TestSupport.endpoint)
        #expect(defaultConfig.fields.video == .off)
        #expect(defaultConfig.effectiveFields.video == .off)

        let optionalConfig = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            fields: FeedbackDuckFields(video: .optional)
        )
        #expect(optionalConfig.effectiveFields.video == .optional)

        let publicConfig = FeedbackDuckConfig(
            appId: "demo",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            publicRepo: FeedbackDuckPublicRepo(slug: "FeedbackDuck/demo"),
            fields: FeedbackDuckFields(video: .optional)
        )
        #expect(publicConfig.effectiveFields.video == .off)
    }

    @Test("Required screenshot blocks Preview until attached")
    func requiredScreenshotGating() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let model = try makeModel(
            fields: FeedbackDuckFields(screenshot: .required),
            capturedScreenshot: image
        )
        model.message = "Look at this"
        #expect(model.isScreenshotAttached)
        #expect(model.canPreview)

        model.isScreenshotAttached = false
        #expect(!model.canPreview)
    }

    @Test("String lookup order is override, app bundle, SDK bundle")
    func stringLookupOrder() throws {
        let bundle = try makeAppStringBundle()
        let strings = FeedbackDuckStrings(
            appName: "Demo",
            overrides: ["feedback.row.title": "Override title"],
            appBundle: bundle
        )
        #expect(strings.string(for: "feedback.row.title") == "Override title")
        #expect(strings.string(for: "feedback.type.bug") == "Host bug")
        #expect(strings.string(for: "feedback.preview.lead") == "This is everything we receive.")
    }

    @Test("Sound gate covers disabled and nil sources")
    func soundGate() {
        #expect(FeedbackDuckSoundGate.shouldPlay(enabled: true, source: .bundled))
        #expect(!FeedbackDuckSoundGate.shouldPlay(enabled: false, source: .bundled))
        #expect(!FeedbackDuckSoundGate.shouldPlay(enabled: true, source: nil))
        #expect(FeedbackDuckSoundGate.shouldPlay(
            enabled: true,
            source: .file(URL(fileURLWithPath: "/tmp/quack.caf"))
        ))
    }

    @Test("Bundled quack files exist")
    func bundledSounds() {
        #expect(Bundle.module.url(forResource: "quack-open", withExtension: "caf") != nil)
        #expect(Bundle.module.url(forResource: "quack-sent", withExtension: "caf") != nil)
    }

    private func makeModel(
        isPublicRepo: Bool = false,
        fields: FeedbackDuckFields = .default,
        capturedScreenshot: UIImage? = nil,
        previewPlacement: FeedbackDuckPreviewPlacement = .inline
    ) throws -> FeedbackDuckFormModel {
        let store = FeedbackDuckDraftStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("feedback-duck-test-\(UUID().uuidString).json")
        )
        let client = FeedbackDuckClient(
            transport: FakeTransport(responses: [FakeTransport.http(status: 201)]),
            endpoint: TestSupport.endpoint
        )
        return FeedbackDuckFormModel(
            appId: "demo",
            isPublicRepo: isPublicRepo,
            previewPlacement: previewPlacement,
            fields: fields,
            capturedScreenshot: capturedScreenshot,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.diagnostics,
            store: store,
            client: client
        )
    }

    private func makeAppStringBundle() throws -> Bundle {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeedbackDuckHost-\(UUID().uuidString).bundle")
        let english = root.appendingPathComponent("en.lproj")
        try FileManager.default.createDirectory(at: english, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>CFBundleIdentifier</key><string>com.example.hoststrings</string>
          <key>CFBundleName</key><string>HostStrings</string>
          <key>CFBundlePackageType</key><string>BNDL</string>
          <key>CFBundleDevelopmentRegion</key><string>en</string>
        </dict>
        </plist>
        """
        try plist.write(to: root.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        let strings = """
        "feedback.row.title" = "Host title";
        "feedback.type.bug" = "Host bug";
        """
        try strings.write(
            to: english.appendingPathComponent("Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        return try #require(Bundle(path: root.path))
    }
}
