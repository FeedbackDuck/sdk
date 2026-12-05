@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Customization Review Fixes", .serialized)
@MainActor
struct CustomizationReviewTests {
    private static let diagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "1.5.1",
        build: "15",
        locale: "en-US"
    )

    @Test("Delivered issue link shows only for exact https github.com URLs")
    func trustedIssueURL() {
        let trusted = [
            "https://github.com/FeedbackDuck/demo/issues/1",
            "HTTPS://GitHub.com/FeedbackDuck/demo/issues/1",
            // swiftlint:disable:next trailing_comma
            "https://github.com",
        ]
        for value in trusted {
            let url = URL(string: value)
            #expect(url.map(FeedbackDuckIssueLink.isTrustedGitHubURL) == true, "expected trusted: \(value)")
        }

        let rejected = [
            "http://github.com/FeedbackDuck/demo/issues/1",
            "https://gitlab.com/FeedbackDuck/demo/issues/1",
            "https://github.com.evil.test/FeedbackDuck/demo/issues/1",
            "github://FeedbackDuck/demo/issues/1",
            "javascript:alert(1)",
            // swiftlint:disable:next trailing_comma
            "not a url",
        ]
        for value in rejected {
            let url = URL(string: value)
            #expect(url.map(FeedbackDuckIssueLink.isTrustedGitHubURL) != true, "expected rejected: \(value)")
        }
    }

    @Test("A delivered result hides an untrusted issue URL")
    func deliveredLinkGate() {
        let model = makeModel()
        model.activeResult = .delivered(reportId: "r1", issueURL: "https://github.com.evil.test/o/r/issues/1")
        #expect(model.deliveredIssueURL == nil)

        model.activeResult = .delivered(reportId: "r1", issueURL: "http://github.com/o/r/issues/1")
        #expect(model.deliveredIssueURL == nil)

        model.activeResult = .delivered(reportId: "r1", issueURL: "https://github.com/o/r/issues/1")
        #expect(model.deliveredIssueURL?.absoluteString == "https://github.com/o/r/issues/1")
    }

    @Test("Only an owner/name slug with safe characters builds a link")
    func slugValidation() {
        #expect(FeedbackDuckIssueLink.isValidSlug("FeedbackDuck/demo"))
        #expect(FeedbackDuckIssueLink.isValidSlug("a.b/c_d-1"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("demo"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/b/c"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("./demo"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("../demo"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/.."))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/."))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a b/c"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/b c"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("/b"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a//b"))
        #expect(!FeedbackDuckIssueLink.isValidSlug("a/b?x=1"))

        #expect(makeIssueURL(slug: "a/b") != nil)
        #expect(makeIssueURL(slug: "../demo") == nil)
        #expect(makeIssueURL(slug: "demo") == nil)
    }

    @Test("Open quack plays once per bubble or shake open and never for present()")
    func openSoundTriggers() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.open-sound.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let presenter = ReviewPresenter()
        let sounds = RecordingSoundPlayer()
        FeedbackDuck.configure(
            FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: TestSupport.endpoint,
                bubble: .off,
                shake: .off
            ),
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.diagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: NoopCapturer(),
            soundPlayer: sounds
        )
        let runtime = try #require(FeedbackDuck.runtime)

        runtime.present(trigger: .bubble)
        presenter.completePresentation()
        #expect(sounds.openCount == 1)
        runtime.dismiss()

        runtime.present(trigger: .shake)
        presenter.completePresentation()
        #expect(sounds.openCount == 2)
        runtime.dismiss()

        runtime.present(trigger: .programmatic)
        presenter.completePresentation()
        #expect(sounds.openCount == 2)
        runtime.dismiss()

        presenter.shouldFail = true
        runtime.present(trigger: .bubble)
        #expect(presenter.presentCount == 4)
        #expect(sounds.openCount == 2)
    }

    private func makeIssueURL(slug: String) -> String? {
        FeedbackDuckIssueLink.url(
            for: FeedbackDuckIssueContext(
                slug: slug,
                typeLabel: "Bug",
                title: "Crash",
                message: "It stops",
                fieldLabel: "Field",
                valueLabel: "Value",
                osLabel: "OS",
                osValue: "iOS",
                appVersionLabel: "App",
                appVersionValue: "1.0 (1)",
                languageLabel: "Language",
                languageValue: "en-US"
            )
        )
    }

    private func makeModel() -> FeedbackDuckFormModel {
        FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.diagnostics,
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            client: FeedbackDuckClient(
                transport: FakeTransport(responses: []),
                endpoint: TestSupport.endpoint
            )
        )
    }
}

@MainActor
private final class ReviewPresenter: FeedbackDuckPresenting {
    var shouldFail = false
    private(set) var presentCount = 0
    private var onPresented: (@MainActor () -> Void)?

    func present(
        rootView _: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed _: @escaping @MainActor () -> Void
    ) -> Bool {
        presentCount += 1
        guard !shouldFail else { return false }
        self.onPresented = onPresented
        return true
    }

    func completePresentation() {
        onPresented?()
    }

    func dismiss(completion: @escaping @MainActor () -> Void) {
        completion()
    }
}

@MainActor
private final class RecordingSoundPlayer: FeedbackDuckSoundPlaying {
    private(set) var openCount = 0

    func playOpen(_: FeedbackDuckSounds) {
        openCount += 1
    }

    func playSent(_: FeedbackDuckSounds) {}
}

@MainActor
private final class NoopCapturer: FeedbackDuckScreenshotCapturing {
    let frameWaitDuration: Duration = .zero
    let captureBudgetDuration: Duration = UIKitScreenshotCapturer.defaultCaptureBudgetDuration

    func captureKeyWindowNow() -> CGImage? {
        nil
    }

    func captureKeyWindowAsync() async -> CGImage? {
        nil
    }
}
