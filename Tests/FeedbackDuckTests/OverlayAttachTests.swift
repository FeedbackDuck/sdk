@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Host-less Overlay Attach", .serialized)
@MainActor
struct OverlayAttachTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    private static func makeSuiteDefaults(_ name: String) -> UserDefaults {
        let suite = "com.eslamx.feedbackduck.tests.overlay.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private static func makeHostWindow() -> (UIWindow, UIViewController) {
        let hostWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hostRootVC = UIViewController()
        hostWindow.rootViewController = hostRootVC
        hostWindow.makeKeyAndVisible()
        return (hostWindow, hostRootVC)
    }

    private static func makeTarget(
        hostWindow: UIWindow,
        hostRootVC: UIViewController
    ) -> FeedbackDuckOverlayCoordinator.AttachmentTarget {
        FeedbackDuckOverlayCoordinator.AttachmentTarget(
            token: ObjectIdentifier(hostWindow),
            hostRootController: hostRootVC,
            makeWindow: { FeedbackDuckOverlayWindow(frame: hostWindow.bounds) }
        )
    }

    private static func configureTestRuntime(
        name: String,
        bubble: FeedbackDuckTrigger = .on,
        shake: FeedbackDuckTrigger = .on,
        presenter: (any FeedbackDuckPresenting)? = nil
    ) {
        FeedbackDuck.configure(
            FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: TestSupport.endpoint,
                bubble: bubble,
                shake: shake,
                fields: FeedbackDuckFields(screenshot: .off)
            ),
            store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
            transport: FakeTransport(responses: []),
            defaults: makeSuiteDefaults(name),
            diagnostics: fixedDiagnostics,
            betaCheck: { false },
            presenter: presenter
        )
    }

    @Test("Overlay window never becomes key and passes through touches outside bubble")
    func overlayWindowKeyAndHitTest() {
        let window = FeedbackDuckOverlayWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let rootVC = UIViewController()
        rootVC.view.frame = window.bounds
        rootVC.view.addSubview(UIView(frame: window.bounds))
        window.rootViewController = rootVC
        window.isHidden = false
        defer { window.isHidden = true }

        #expect(!window.canBecomeKey)

        window.bubbleFrame = CGRect(x: 326, y: 400, width: 52, height: 52)
        window.isBubbleVisible = false
        #expect(window.hitTest(CGPoint(x: 350, y: 425), with: nil) == nil)

        window.isBubbleVisible = true
        #expect(window.hitTest(CGPoint(x: 100, y: 200), with: nil) == nil)
        #expect(window.hitTest(CGPoint(x: 350, y: 425), with: nil) != nil)

        window.bubbleFrame = .zero
        #expect(window.hitTest(CGPoint(x: 350, y: 425), with: nil) == nil)
    }

    @Test("Attach is idempotent, handles early attach and late target activation, and detaches cleanly")
    func attachIdempotencyEarlyAttachAndDetach() async {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }

        let (hostWindow, hostRootVC) = Self.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        var activeTarget: FeedbackDuckOverlayCoordinator.AttachmentTarget?
        let coordinator = FeedbackDuckOverlayCoordinator()
        coordinator.targetProvider = { activeTarget }

        coordinator.attach()
        coordinator.attach()
        #expect(coordinator.isAttached)
        #expect(coordinator.overlayWindow == nil)

        Self.configureTestRuntime(name: "attach-early")
        activeTarget = Self.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        coordinator.syncState()

        let firstWindow = coordinator.overlayWindow
        let firstShake = coordinator.shakeController
        #expect(firstWindow != nil)
        #expect(firstShake != nil)
        #expect(firstWindow?.windowLevel == .alert - 1)
        #expect(firstWindow?.canBecomeKey == false)
        #expect(firstWindow?.isHidden == false)
        #expect(firstShake?.parent === hostRootVC)

        coordinator.attach()
        #expect(coordinator.overlayWindow === firstWindow)
        #expect(coordinator.shakeController === firstShake)

        coordinator.detach()
        coordinator.detach()
        #expect(!coordinator.isAttached)
        #expect(coordinator.overlayWindow == nil)
        #expect(coordinator.shakeController == nil)
        #expect(firstShake?.parent == nil)
    }

    @Test("Public attachOverlay respects bubble, shake, capture, and presentation gating")
    func gatingBubbleShakeCaptureAndPresentation() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = Self.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            Self.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }

        let mockPresenter = OverlayMockPresenter()
        Self.configureTestRuntime(name: "gating", presenter: mockPresenter)

        FeedbackDuck.attachOverlay()
        let overlayWindow = try #require(FeedbackDuck.overlayCoordinator.overlayWindow)
        let shakeVC = try #require(FeedbackDuck.overlayCoordinator.shakeController)
        #expect(!overlayWindow.isHidden)
        #expect(shakeVC.isActive)

        FeedbackDuck.setBubbleEnabled(false)
        #expect(overlayWindow.isHidden)
        FeedbackDuck.setBubbleEnabled(true)
        #expect(!overlayWindow.isHidden)

        FeedbackDuck.setShakeEnabled(false)
        #expect(!shakeVC.isActive)
        #expect(!overlayWindow.isShakeActive)
        FeedbackDuck.setShakeEnabled(true)
        #expect(shakeVC.isActive)

        FeedbackDuck.state.isCapturingScreenshot = true
        FeedbackDuck.syncOverlayState()
        #expect(overlayWindow.isHidden)
        FeedbackDuck.state.isCapturingScreenshot = false
        FeedbackDuck.syncOverlayState()
        #expect(!overlayWindow.isHidden)

        FeedbackDuck.present()
        mockPresenter.completePresentation()
        #expect(overlayWindow.isHidden)
        #expect(!shakeVC.isActive)
        FeedbackDuck.runtime?.dismiss()
        #expect(!overlayWindow.isHidden)
        #expect(shakeVC.isActive)
    }

    @Test("Public attachOverlay hides on keyboard and obeys trigger off")
    func keyboardAndTriggerOffGating() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = Self.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            Self.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }
        Self.configureTestRuntime(name: "off-gating")

        FeedbackDuck.attachOverlay()
        let overlayWindow = try #require(FeedbackDuck.overlayCoordinator.overlayWindow)
        let shakeVC = try #require(FeedbackDuck.overlayCoordinator.shakeController)

        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(overlayWindow.isHidden)
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!overlayWindow.isHidden)

        Self.configureTestRuntime(name: "off-gating-2", bubble: .off, shake: .off)
        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(true)
        #expect(overlayWindow.isHidden)
        #expect(!shakeVC.isActive)
    }

    @Test("Shake controller does not steal focus from an active host responder")
    func shakeRespectsHostFirstResponder() {
        let (hostWindow, hostRootVC) = Self.makeHostWindow()
        let textField = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        hostRootVC.view.addSubview(textField)
        defer {
            textField.resignFirstResponder()
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        let shakeVC = ShakeDetectorViewController()
        shakeVC.isActive = true
        hostRootVC.addChild(shakeVC)
        hostRootVC.view.addSubview(shakeVC.view)
        shakeVC.didMove(toParent: hostRootVC)
        shakeVC.resignFirstResponder()

        shakeVC.becomeFirstResponderIfEligible(currentFirstResponder: { textField })
        #expect(!shakeVC.isFirstResponder)

        var shakeCount = 0
        shakeVC.onShake = { shakeCount += 1 }
        shakeVC.motionEnded(.motionShake, with: nil)
        #expect(shakeCount == 1)
        shakeVC.motionEnded(.motionShake, with: nil)
        #expect(shakeCount == 1)
    }
}

@MainActor
private final class OverlayMockPresenter: FeedbackDuckPresenting {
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
