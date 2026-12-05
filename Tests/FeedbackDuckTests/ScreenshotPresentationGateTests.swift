import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Screenshot Presentation Gate & Capture Budget", .serialized)
@MainActor
struct ScreenshotPresentationGateTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Sync capture ignores second trigger during presentation animation and resets on failure")
    func syncPresentationGate() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.sync-gate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 50, green: 100, blue: 150)
        )
        let capturer = BudgetTestCapturer(delay: .zero, image: image)
        let presenter = DeferredGatePresenter()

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
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: capturer
        )
        FeedbackDuck.present()
        FeedbackDuck.present()
        #expect(capturer.syncCaptureCount == 1)
        #expect(presenter.presentCount == 1)
        #expect(!FeedbackDuck.state.isPresented)

        presenter.completePresentation()
        #expect(FeedbackDuck.state.isPresented)
        FeedbackDuck.runtime?.dismiss()
        #expect(!FeedbackDuck.state.isPresented)

        presenter.shouldFail = true
        FeedbackDuck.present()
        #expect(presenter.presentCount == 2)
        #expect(FeedbackDuck.runtime?.capturedScreenshot == nil)

        presenter.shouldFail = false
        FeedbackDuck.present()
        #expect(presenter.presentCount == 3)
        presenter.completePresentation()
        FeedbackDuck.runtime?.dismiss()
    }

    @Test("Async capture ignores second trigger while capturing and during animation")
    func asyncPresentationGate() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.async-gate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 50, green: 100, blue: 150)
        )
        let capturer = BudgetTestCapturer(delay: .milliseconds(40), image: image)
        let presenter = DeferredGatePresenter()

        FeedbackDuck.configure(
            FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: TestSupport.endpoint,
                bubble: .on,
                shake: .off
            ),
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: capturer
        )
        FeedbackDuck.present()
        FeedbackDuck.present()
        let didStartPresent = await presenter.waitForPresentCount(1, timeout: .milliseconds(1000))
        #expect(didStartPresent)
        FeedbackDuck.present()
        #expect(capturer.asyncCaptureCount == 1)
        #expect(presenter.presentCount == 1)
        presenter.completePresentation()
        #expect(FeedbackDuck.state.isPresented)
        FeedbackDuck.runtime?.dismiss()
    }

    @Test("Capture budget defaults to 3000ms and blocking capture at 700ms is kept")
    func blockingCaptureWithinBudgetIsKept() async throws {
        #expect(UIKitScreenshotCapturer.defaultCaptureBudgetDuration == .milliseconds(3000))
        #expect(UIKitScreenshotCapturer().captureBudgetDuration == .milliseconds(3000))

        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.clock-budget-keep.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 50, green: 100, blue: 150)
        )
        let presenter = DeferredGatePresenter()
        let withinBudgetCapturer = BudgetTestCapturer(delay: .zero, blockingMicros: 700_000, image: image)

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
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: withinBudgetCapturer
        )

        FeedbackDuck.present()
        #expect(presenter.presentCount == 1)
        #expect(FeedbackDuck.runtime?.capturedScreenshot != nil)
        presenter.completePresentation()
        FeedbackDuck.runtime?.dismiss()
    }

    @Test("Blocking capture over 3000ms (3100ms) measured by ContinuousClock drops image")
    func blockingCaptureOverBudgetDropsImage() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.clock-budget-drop.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 50, green: 100, blue: 150)
        )
        let presenter = DeferredGatePresenter()
        let overBudgetCapturer = BudgetTestCapturer(delay: .zero, blockingMicros: 3_100_000, image: image)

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
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: overBudgetCapturer
        )

        FeedbackDuck.present()
        #expect(presenter.presentCount == 1)
        #expect(FeedbackDuck.runtime?.capturedScreenshot == nil)
        presenter.completePresentation()
        FeedbackDuck.runtime?.dismiss()
    }

    @Test("Cancelled stale capture task does not clear newer presentation flag")
    func staleCancelledCaptureDoesNotClearNewerPresentation() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let suite = "com.eslamx.feedbackduck.tests.stale-capture.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let image = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 200, height: 400, red: 50, green: 100, blue: 150)
        )
        let capturer = SuspendedAsyncCapturer(image: image)
        let presenter = DeferredGatePresenter()

        FeedbackDuck.configure(
            FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: TestSupport.endpoint,
                bubble: .on,
                shake: .off
            ),
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter,
            screenshotCapturer: capturer
        )

        // Start first presentation; wait until async capture #1 is suspended.
        FeedbackDuck.present()
        let startedFirst = await capturer.waitForCallCount(1, timeout: .milliseconds(1000))
        #expect(startedFirst)
        #expect(FeedbackDuck.state.isCapturingScreenshot)

        // Cancel first presentation via dismiss, then immediately start a second presentation.
        FeedbackDuck.runtime?.dismiss()
        FeedbackDuck.present()
        #expect(FeedbackDuck.state.isCapturingScreenshot)

        // Complete the suspended capture #1; the stale cancelled task must not clear the #2 flags.
        capturer.resumeCall(at: 0, with: image)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))

        #expect(FeedbackDuck.state.isCapturingScreenshot)
        FeedbackDuck.present()
        #expect(presenter.presentCount == 0)

        let startedSecond = await capturer.waitForCallCount(2, timeout: .milliseconds(1000))
        #expect(startedSecond)
        capturer.resumeCall(at: 1, with: image)
        let didPresent = await presenter.waitForPresentCount(1, timeout: .milliseconds(1000))
        #expect(didPresent)
        #expect(!FeedbackDuck.state.isCapturingScreenshot)
        presenter.completePresentation()
        #expect(FeedbackDuck.state.isPresented)
        FeedbackDuck.runtime?.dismiss()
    }
}

@MainActor
private final class SuspendedAsyncCapturer: FeedbackDuckScreenshotCapturing {
    let frameWaitDuration: Duration = .zero
    let captureBudgetDuration: Duration = UIKitScreenshotCapturer.defaultCaptureBudgetDuration
    private let image: CGImage?
    private var continuations: [CheckedContinuation<CGImage?, Never>] = []
    private var waitTarget = 0
    private var waitContinuation: CheckedContinuation<Bool, Never>?

    init(image: CGImage?) {
        self.image = image
    }

    func captureKeyWindowNow() -> CGImage? {
        image
    }

    func captureKeyWindowAsync() async -> CGImage? {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            if continuations.count >= waitTarget {
                waitContinuation?.resume(returning: true)
                waitContinuation = nil
            }
        }
    }

    func resumeCall(at index: Int, with result: CGImage?) {
        guard index < continuations.count else { return }
        continuations[index].resume(returning: result)
    }

    func waitForCallCount(_ count: Int, timeout: Duration) async -> Bool {
        if continuations.count >= count {
            return true
        }
        waitTarget = count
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
}

@MainActor
private final class BudgetTestCapturer: FeedbackDuckScreenshotCapturing {
    let frameWaitDuration: Duration = .milliseconds(5)
    let captureBudgetDuration: Duration = UIKitScreenshotCapturer.defaultCaptureBudgetDuration
    private let delay: Duration
    private let blockingMicros: UInt32
    private let image: CGImage?
    private(set) var syncCaptureCount = 0
    private(set) var asyncCaptureCount = 0

    init(delay: Duration, blockingMicros: UInt32 = 0, image: CGImage?) {
        self.delay = delay
        self.blockingMicros = blockingMicros
        self.image = image
    }

    func captureKeyWindowNow() -> CGImage? {
        syncCaptureCount += 1
        if blockingMicros > 0 {
            usleep(blockingMicros)
        }
        return image
    }

    func captureKeyWindowAsync() async -> CGImage? {
        asyncCaptureCount += 1
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        if blockingMicros > 0 {
            usleep(blockingMicros)
        }
        return image
    }
}

@MainActor
private final class DeferredGatePresenter: FeedbackDuckPresenting {
    var shouldFail = false
    private(set) var presentCount = 0
    private var onPresented: (@MainActor () -> Void)?
    private var onDismissed: (@MainActor () -> Void)?
    private var waitTarget = 0
    private var waitContinuation: CheckedContinuation<Bool, Never>?

    func present(
        rootView _: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool {
        presentCount += 1
        if presentCount >= waitTarget {
            waitContinuation?.resume(returning: true)
            waitContinuation = nil
        }
        guard !shouldFail else { return false }
        self.onPresented = onPresented
        self.onDismissed = onDismissed
        return true
    }

    func completePresentation() {
        onPresented?()
    }

    func waitForPresentCount(_ count: Int, timeout: Duration) async -> Bool {
        if presentCount >= count {
            return true
        }
        waitTarget = count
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
