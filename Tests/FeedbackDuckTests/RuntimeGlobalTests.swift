@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@MainActor
enum GlobalRuntimeTestLock {
    private static var isLocked = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func acquire() async {
        if !isLocked {
            isLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    static func release() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            isLocked = false
        }
    }
}

@Suite("Runtime & Global State", .serialized)
@MainActor
struct RuntimeGlobalTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    private static func makeSuiteDefaults(_ name: String) -> UserDefaults {
        let suite = "com.eslamx.feedbackduck.tests.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Configure auto-retries retryable draft once and respects trigger persistence")
    func configureAutoRetryAndTriggers() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let defaults = Self.makeSuiteDefaults("configure")
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let pending = FeedbackReport(
            appId: "demo-ios",
            reportId: "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "Saved earlier",
            email: nil,
            diagnostics: Self.fixedDiagnostics
        )
        try await store.saveDraft(pending)
        try await store.recordResult(.retry(retryAfter: 60), reportId: pending.reportId)

        let transport = FakeTransport(responses: [FakeTransport.http(status: 201, body: "{}")])

        let config = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .beta,
            shake: .off
        )

        FeedbackDuck.configure(
            config,
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { true }
        )

        try await Task.sleep(for: .milliseconds(100))

        #expect(transport.recordedRequests().count == 1)
        #expect(await store.pendingDraft() == nil)
        #expect(!FeedbackDuck.state.hasWaitingDraft)
        #expect(FeedbackDuck.state.bubbleEnabled)
        #expect(!FeedbackDuck.state.shakeEnabled)

        FeedbackDuck.setShakeEnabled(true)
        #expect(!FeedbackDuck.state.shakeEnabled)

        FeedbackDuck.setBubbleEnabled(false)
        #expect(!FeedbackDuck.state.bubbleEnabled)
        #expect(defaults.object(forKey: "feedbackDuck.bubbleEnabled") as? Bool == false)
    }

    @Test("In-flight guard blocks duplicate sends and reopened form shows sending state")
    func inFlightGuardAndReopenedFormState() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let gate = AsyncGate()
        let transport = SuspendingTransport(gate: gate, response: FakeTransport.http(status: 201, body: "{}"))
        let defaults = Self.makeSuiteDefaults("inflight")
        let config = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .off,
            shake: .off
        )

        FeedbackDuck.configure(
            config,
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )

        let runtime = try #require(FeedbackDuck.runtime)
        let firstModel = FeedbackDuckFormModel(runtime: runtime)
        firstModel.message = "Slow network test"
        #expect(await firstModel.validateAndPreparePreview())
        let reportId = try #require(firstModel.preparedReport?.reportId)

        let firstTask = Task { await firstModel.sendPreparedReport() }
        await gate.waitUntilEntered()

        #expect(firstModel.isSendingPrepared)
        #expect(runtime.sendManager.isInFlight(reportId))

        await firstModel.sendPreparedReport()
        #expect(transport.callCount() == 1)

        let reopenedModel = FeedbackDuckFormModel(runtime: runtime)
        await reopenedModel.loadWaitingDraft()
        #expect(reopenedModel.waitingDraft?.reportId == reportId)
        #expect(reopenedModel.isSendingWaitingDraft)
        #expect(reopenedModel.isSending)

        await reopenedModel.sendWaitingDraft()
        #expect(transport.callCount() == 1)

        await gate.release()
        await firstTask.value

        #expect(!runtime.sendManager.isInFlight(reportId))
        #expect(!firstModel.isSending)
        #expect(await store.pendingDraft() == nil)
        #expect(!FeedbackDuck.state.hasWaitingDraft)
    }

    @Test("Presentation state tracks completion/dismissal and walks top-most VC")
    func presentationLifecycleAndTopMostVC() async {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let defaults = Self.makeSuiteDefaults("present")
        let config = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .off,
            shake: .off
        )
        FeedbackDuck.configure(
            config,
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        FeedbackDuck.present()
        #expect(!FeedbackDuck.state.isPresented)

        let mockPresenter = MockPresenter()
        FeedbackDuck.configure(
            config,
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false },
            presenter: mockPresenter
        )
        FeedbackDuck.present()
        #expect(!FeedbackDuck.state.isPresented)
        mockPresenter.completePresentation()
        #expect(FeedbackDuck.state.isPresented)
        FeedbackDuck.runtime?.dismiss()
        #expect(!FeedbackDuck.state.isPresented)

        let leaf = UIViewController()
        let nav = UINavigationController(rootViewController: leaf)
        let tab = UITabBarController()
        tab.viewControllers = [nav]
        #expect(UIKitFeedbackDuckPresenter.topMostViewController(from: tab) === leaf)
    }
}

private final class MockPresenter: FeedbackDuckPresenting {
    private var onPresented: (@MainActor () -> Void)?
    private var onDismissed: (@MainActor () -> Void)?

    func present(
        rootView _: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool {
        self.onPresented = onPresented
        self.onDismissed = onDismissed
        return true
    }

    func completePresentation() {
        onPresented?()
    }

    func dismiss(completion: @escaping @MainActor () -> Void) {
        onDismissed?()
        completion()
    }
}

private actor AsyncGate {
    private var entered = false
    private var enterContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enterContinuation?.resume()
        enterContinuation = nil
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
        }
    }

    func waitUntilEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            enterContinuation = continuation
        }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private final class SuspendingTransport: FeedbackDuckTransport, @unchecked Sendable {
    private let gate: AsyncGate
    private let response: Result<(Data, HTTPURLResponse), any Error>
    private let lock = NSLock()
    private var calls = 0

    init(gate: AsyncGate, response: Result<(Data, HTTPURLResponse), any Error>) {
        self.gate = gate
        self.response = response
    }

    func data(for _: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { calls += 1 }
        await gate.enterAndWait()
        return try response.get()
    }

    func callCount() -> Int {
        lock.withLock { calls }
    }
}
