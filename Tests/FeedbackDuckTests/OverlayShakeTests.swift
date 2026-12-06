@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@MainActor
enum OverlayAttachTestSupport {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    static func makeSuiteDefaults(_ name: String) -> UserDefaults {
        let suite = "com.eslamx.feedbackduck.tests.overlay.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    static func makeHostWindow() -> (UIWindow, UIViewController) {
        let hostWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hostRootVC = UIViewController()
        hostWindow.rootViewController = hostRootVC
        hostWindow.makeKeyAndVisible()
        return (hostWindow, hostRootVC)
    }

    static func makeTarget(
        hostWindow: UIWindow,
        hostRootVC: UIViewController?
    ) -> FeedbackDuckOverlayCoordinator.AttachmentTarget {
        FeedbackDuckOverlayCoordinator.AttachmentTarget(
            token: ObjectIdentifier(hostWindow),
            hostWindow: hostWindow,
            hostRootController: hostRootVC,
            makeWindow: { FeedbackDuckOverlayWindow(frame: hostWindow.bounds) }
        )
    }

    static func configureTestRuntime(
        name: String,
        endpoint: URL = TestSupport.endpoint,
        bubble: FeedbackDuckTrigger = .on,
        shake: FeedbackDuckTrigger = .on,
        presenter: (any FeedbackDuckPresenting)? = nil
    ) {
        FeedbackDuck.configure(
            FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: endpoint,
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
}

@MainActor
final class OverlayMockPresenter: FeedbackDuckPresenting {
    private(set) var presentCount = 0
    private var onPresented: (@MainActor () -> Void)?
    private var onDismissed: (@MainActor () -> Void)?

    func present(
        rootView _: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool {
        presentCount += 1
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

@Suite("Host-less Overlay Shake & Reattach", .serialized)
@MainActor
struct OverlayShakeTests {
    @Test("Host window motionEnded presents once when separate custom UIResponder view is first responder")
    func windowShakeWithCustomFirstResponderPresentsOnce() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        let customResponder = CustomFirstResponderView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        hostRootVC.view.addSubview(customResponder)
        defer {
            customResponder.resignFirstResponder()
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        FeedbackDuck.overlayCoordinator.targetProvider = {
            OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }
        let mockPresenter = OverlayMockPresenter()
        OverlayAttachTestSupport.configureTestRuntime(
            name: "window-shake",
            bubble: .on,
            shake: .on,
            presenter: mockPresenter
        )

        FeedbackDuck.attachOverlay()
        let shakeVC = try #require(FeedbackDuck.overlayCoordinator.shakeController)
        #expect(customResponder.becomeFirstResponder())
        #expect(customResponder.isFirstResponder)
        #expect(!shakeVC.isFirstResponder)

        // Shake delivered to hostWindow (and debounced duplicate) presents once without stealing focus.
        hostWindow.motionEnded(.motionShake, with: nil)
        hostWindow.motionEnded(.motionShake, with: nil)
        #expect(mockPresenter.presentCount == 1)
        #expect(customResponder.isFirstResponder)
        #expect(!shakeVC.isFirstResponder)
    }

    @Test("Window shake is blocked while keyboard is visible and after invalid endpoint")
    func windowShakeBlockedByKeyboardAndInvalidConfig() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }
        FeedbackDuck.overlayCoordinator.targetProvider = {
            OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostRootVC)
        }
        let mockPresenter = OverlayMockPresenter()
        OverlayAttachTestSupport.configureTestRuntime(name: "window-shake-gate", presenter: mockPresenter)

        FeedbackDuck.attachOverlay()
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        hostWindow.motionEnded(.motionShake, with: nil)
        #expect(mockPresenter.presentCount == 0)

        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        let invalidEndpoint = try #require(URL(string: "http://example.com"))
        OverlayAttachTestSupport.configureTestRuntime(
            name: "window-shake-invalid",
            endpoint: invalidEndpoint,
            presenter: mockPresenter
        )
        hostWindow.motionEnded(.motionShake, with: nil)
        #expect(mockPresenter.presentCount == 0)
    }

    @Test("syncState reattaches shake path on root controller change without retaining old root")
    func syncStateReattachesOnRootControllerChange() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer {
            FeedbackDuck.detachOverlay()
            FeedbackDuck.overlayCoordinator.targetProvider = FeedbackDuckOverlayCoordinator.defaultTarget
            GlobalRuntimeTestLock.release()
        }

        let hostWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        weak var weakFirstRoot: UIViewController?
        do {
            let firstRoot = UIViewController()
            weakFirstRoot = firstRoot
            hostWindow.rootViewController = firstRoot
            hostWindow.makeKeyAndVisible()

            FeedbackDuck.overlayCoordinator.targetProvider = {
                OverlayAttachTestSupport.makeTarget(hostWindow: hostWindow, hostRootVC: hostWindow.rootViewController)
            }
            OverlayAttachTestSupport.configureTestRuntime(name: "root-swap")
            FeedbackDuck.attachOverlay()
            #expect(FeedbackDuck.overlayCoordinator.shakeController?.parent === firstRoot)
        }

        let secondRoot = UIViewController()
        hostWindow.rootViewController = secondRoot
        NotificationCenter.default.post(name: UIWindow.didBecomeKeyNotification, object: hostWindow)
        try await Task.sleep(for: .milliseconds(50))

        #expect(FeedbackDuck.overlayCoordinator.shakeController?.parent === secondRoot)
        #expect(weakFirstRoot == nil)
    }

    @Test("Shake controller does not steal focus from an active host responder")
    func shakeRespectsHostFirstResponder() {
        let (hostWindow, hostRootVC) = OverlayAttachTestSupport.makeHostWindow()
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

private final class CustomFirstResponderView: UIView {
    override var canBecomeFirstResponder: Bool {
        true
    }
}
