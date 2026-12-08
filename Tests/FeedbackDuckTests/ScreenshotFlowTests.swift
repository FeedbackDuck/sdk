import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Screenshot Form & Runtime Flow", .serialized)
@MainActor
struct ScreenshotFlowTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Form model drops capture on close")
    func formModelDropsCaptureOnClose() throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let capture = try ScreenshotFlowAssertions.capture(width: 300, height: 600)

        var clearCalls = 0
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: capture,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            onClearCapturedScreenshot: { clearCalls += 1 }
        )
        #expect(model.hasScreenshotRow)
        #expect(!model.isScreenshotAttached)

        model.isScreenshotAttached = true
        model.close()

        #expect(model.capturedScreenshot == nil)
        #expect(!model.hasScreenshotRow)
        #expect(!model.isScreenshotAttached)
        #expect(clearCalls == 1)
    }

    @Test("Form model drops capture after send result and supports rejected screenshot edit")
    func formModelDropsCaptureAfterSendAndEditsRejectedShot() async throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 201, body: TestSupport.uploadsBody(["screenshot"])),
            FakeTransport.http(status: 200),
            FakeTransport.http(status: 400, body: #"{"error":"invalid:screenshot"}"#),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        let capture = try ScreenshotFlowAssertions.capture(width: 300, height: 600)

        var clearCalls = 0
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: capture,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            onClearCapturedScreenshot: { clearCalls += 1 }
        )
        model.message = "Look at this screen"
        model.isScreenshotAttached = true
        #expect(await model.validateAndPreparePreview())
        #expect(model.preparedReport?.screenshotData != nil)

        await model.sendPreparedReport()
        #expect(model.resultKind == .rejected)
        #expect(model.capturedScreenshot == nil)
        #expect(clearCalls == 1)

        await model.handleResultSecondary()
        #expect(model.resultKind == nil)
        #expect(model.screenshotError == "Remove the screenshot and try again.")
        #expect(model.hasScreenshotRow)
        #expect(model.isScreenshotAttached)

        model.isScreenshotAttached = false
        #expect(model.screenshotError == nil)
        #expect(await model.validateAndPreparePreview())
        #expect(model.preparedReport?.screenshotData == nil)

        await model.sendPreparedReport()
        #expect(model.resultKind == .delivered)
    }

    @Test("Retry and Send now keep and resend the stored screenshot")
    func retryAndSendNowKeepScreenshot() async throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 201, body: TestSupport.uploadsBody(["screenshot"])),
            FakeTransport.http(status: 200),
            FakeTransport.http(status: 500),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        let capture = try ScreenshotFlowAssertions.capture(width: 200, height: 400)

        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: true,
            capturedScreenshot: capture,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        model.message = "Network blip"
        model.isScreenshotAttached = true
        #expect(await model.validateAndPreparePreview())
        let expectedScreenshot = try #require(model.preparedReport?.screenshotData)

        await model.sendPreparedReport()
        #expect(model.resultKind == .retry)

        let savedDraft = try #require(await store.pendingDraft())
        #expect(savedDraft.screenshotData == expectedScreenshot)

        await model.handleResultSecondary()
        #expect(model.resultKind == .delivered)

        try ScreenshotFlowAssertions.uploadedOnceThenReportedTwice(
            transport,
            screenshot: expectedScreenshot
        )
    }

    @Test("Public repo and screenshots=false hide the screenshot row")
    func disabledFlagsSuppressScreenshots() throws {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let cgImage = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 100, height: 200, red: 10, green: 20, blue: 30)
        )
        let capture = UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)

        let publicModel = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: true,
            screenshotsEnabled: true,
            capturedScreenshot: capture,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        #expect(!publicModel.hasScreenshotRow)
        #expect(publicModel.capturedScreenshot == nil)

        let disabledModel = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            screenshotsEnabled: false,
            capturedScreenshot: capture,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )
        #expect(!disabledModel.hasScreenshotRow)
        #expect(disabledModel.capturedScreenshot == nil)
    }

    @Test("Runtime capture hides bubble, keeps 700ms capture, and scales UIWindow capture")
    func runtimeCaptureKeeps700msAfterBubbleHide() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.capture-keep.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(
                width: 300,
                height: 600,
                red: 100,
                green: 150,
                blue: 200
            )
        )
        let withinBudgetCapturer = FakeScreenshotCapturer(delay: .milliseconds(700), image: image)
        let withinBudgetPresenter = CapturingMockPresenter()
        let config = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .on,
            shake: .off
        )

        FeedbackDuck.configure(
            config,
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: withinBudgetPresenter,
            screenshotCapturer: withinBudgetCapturer
        )

        FeedbackDuck.present()
        #expect(FeedbackDuck.state.isCapturingScreenshot)
        let didPresentWithinBudget = await withinBudgetPresenter.waitUntilPresented(timeout: .milliseconds(2000))
        #expect(didPresentWithinBudget)
        #expect(withinBudgetPresenter.presentCount == 1)
        #expect(!FeedbackDuck.state.isCapturingScreenshot)
        #expect(FeedbackDuck.runtime?.capturedScreenshot != nil)
        FeedbackDuck.runtime?.dismiss()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIViewController()
        host.view.backgroundColor = .systemBlue
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let windowCG = try #require(UIKitScreenshotCapturer.capture(window: window))
        #expect(max(windowCG.width, windowCG.height) <= Int(FeedbackDuckScreenshotEncoder.maxLongSidePx))
        #expect(min(windowCG.width, windowCG.height) > 0)
    }

    @Test("Runtime capture hides bubble and drops image past 3000ms budget")
    func runtimeCaptureDropsPast3000msAfterBubbleHide() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.capture-drop.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let slowImage = ScreenshotEncoderTests.makeSolidCGImage(
            width: 300,
            height: 600,
            red: 100,
            green: 150,
            blue: 200
        )
        let slowCapturer = FakeScreenshotCapturer(delay: .milliseconds(3100), image: slowImage)
        let slowPresenter = CapturingMockPresenter()
        let config = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .on,
            shake: .off
        )

        FeedbackDuck.configure(
            config,
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: slowPresenter,
            screenshotCapturer: slowCapturer
        )

        let start = ContinuousClock.now
        FeedbackDuck.present()
        #expect(FeedbackDuck.state.isCapturingScreenshot)
        let didPresentSlow = await slowPresenter.waitUntilPresented(timeout: .milliseconds(8000))

        #expect(didPresentSlow)
        // Loose bound: only catches a hang. CI runners add scheduling delay, and the
        // dropped image below is what proves the 3000 ms budget cut the capture.
        #expect(ContinuousClock.now - start < .milliseconds(6000))
        #expect(slowPresenter.presentCount == 1)
        #expect(!FeedbackDuck.state.isCapturingScreenshot)
        #expect(FeedbackDuck.runtime?.capturedScreenshot == nil)
        FeedbackDuck.runtime?.dismiss()
    }
}

@MainActor
private final class FakeScreenshotCapturer: FeedbackDuckScreenshotCapturing {
    let frameWaitDuration: Duration = .milliseconds(5)
    let captureBudgetDuration: Duration = UIKitScreenshotCapturer.defaultCaptureBudgetDuration
    private let delay: Duration
    private let image: CGImage?

    init(delay: Duration, image: CGImage?) {
        self.delay = delay
        self.image = image
    }

    func captureKeyWindowNow() -> CGImage? {
        image
    }

    func captureKeyWindowAsync() async -> CGImage? {
        try? await Task.sleep(for: delay)
        return image
    }
}

@MainActor
private final class CapturingMockPresenter: FeedbackDuckPresenting {
    private(set) var presentCount = 0
    private var onPresented: (@MainActor () -> Void)?
    private var onDismissed: (@MainActor () -> Void)?
    private var waitContinuation: CheckedContinuation<Bool, Never>?

    func present(
        rootView _: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool {
        presentCount += 1
        self.onPresented = onPresented
        self.onDismissed = onDismissed
        onPresented()
        waitContinuation?.resume(returning: true)
        waitContinuation = nil
        return true
    }

    func waitUntilPresented(timeout: Duration) async -> Bool {
        if presentCount > 0 {
            return true
        }
        return await withCheckedContinuation { continuation in
            waitContinuation = continuation
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                guard let pending = self.waitContinuation else { return }
                self.waitContinuation = nil
                pending.resume(returning: false)
            }
        }
    }

    func dismiss(completion: @escaping @MainActor () -> Void) {
        onDismissed?()
        completion()
    }
}

/// File-scope checks that keep the suite body small.
enum ScreenshotFlowAssertions {
    /// A solid white capture at the given size.
    static func capture(width: Int, height: Int) throws -> UIImage {
        let cgImage = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: width, height: height, red: 255, green: 255, blue: 255)
        )
        return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
    }

    /// One uploads call and two report posts that reuse the cached media ID.
    static func uploadedOnceThenReportedTwice(
        _ transport: FakeTransport,
        screenshot: Data
    ) throws {
        let requests = transport.recordedRequests()
        #expect(requests.count == 4)
        #expect(requests[0].url?.path == "/v2/uploads")
        #expect(requests[1].body == screenshot)
        let first = try TestSupport.json(requests[2].body)
        let second = try TestSupport.json(requests[3].body)
        let expected = TestSupport.uploadID("screenshot")
        #expect(TestSupport.media(in: first)?["screenshot"] == expected)
        #expect(TestSupport.media(in: second)?["screenshot"] == expected)
    }
}
