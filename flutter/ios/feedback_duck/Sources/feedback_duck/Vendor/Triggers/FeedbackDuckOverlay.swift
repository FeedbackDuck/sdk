import ObjectiveC
import Observation
import SwiftUI
import UIKit

/// Passthrough overlay window that hosts the floating bubble without taking key window focus.
@MainActor
final class FeedbackDuckOverlayWindow: UIWindow {
    var isBubbleVisible = false
    var bubbleFrame: CGRect = .zero

    override var canBecomeKey: Bool {
        false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isBubbleVisible, !bubbleFrame.isEmpty, bubbleFrame.contains(point) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

@MainActor
@Observable
final class FeedbackDuckOverlayVisibilityState {
    var isKeyboardVisible = false
}

struct FeedbackDuckOverlayRootView: View {
    let overlayState: FeedbackDuckOverlayVisibilityState
    let onBubbleStateChange: @MainActor (Bool, CGRect) -> Void

    var body: some View {
        let state = FeedbackDuck.state
        let runtime = FeedbackDuck.runtime
        let showBubble = FeedbackDuckState.shouldShowBubble(
            state: state,
            isKeyboardVisible: overlayState.isKeyboardVisible
        )

        Color.clear
            .ignoresSafeArea(.all)
            .allowsHitTesting(false)
            .overlay {
                if let runtime, showBubble {
                    FeedbackBubbleOverlay(
                        theme: runtime.config.theme,
                        bottomInset: runtime.config.bubbleBottomInset,
                        preferences: runtime.preferences,
                        label: runtime.strings.string(for: "feedback.bubble.label"),
                        onTap: {
                            FeedbackDuck.present(trigger: .bubble)
                        },
                        canStartRecording: runtime.canStartVideoFromBubble,
                        recordLabel: runtime.strings.string(for: "feedback.video.record"),
                        onRecord: {
                            runtime.startVideoRecording(source: .bubble)
                        },
                        onBubbleFrameChange: { frame in
                            onBubbleStateChange(true, frame)
                        }
                    )
                    .onDisappear {
                        onBubbleStateChange(false, .zero)
                    }
                }
            }
            .onChange(of: showBubble) { _, visible in
                if !visible {
                    onBubbleStateChange(false, .zero)
                }
            }
    }
}

/// Coordinates the host-less overlay window and host-window shake detection.
@MainActor
final class FeedbackDuckOverlayCoordinator {
    private(set) var isAttached = false
    var targetToken: ObjectIdentifier?
    var overlayWindow: FeedbackDuckOverlayWindow?
    private(set) weak var attachedHostWindow: UIWindow?
    private var attachedHostWindowID: ObjectIdentifier?
    private(set) weak var attachedHostRootController: UIViewController?
    private var attachedHostRootID: ObjectIdentifier?
    private(set) var shakeController: ShakeDetectorViewController?

    let overlayState = FeedbackDuckOverlayVisibilityState()
    private let shakeDebouncer = FeedbackDuckShakeDebouncer()
    private var observers: [NSObjectProtocol] = []

    struct AttachmentTarget {
        let token: ObjectIdentifier
        let hostWindow: UIWindow?
        let hostRootController: UIViewController?
        let makeWindow: @MainActor () -> FeedbackDuckOverlayWindow
    }

    var targetProvider: @MainActor () -> AttachmentTarget? = FeedbackDuckOverlayCoordinator.defaultTarget

    static func defaultTarget() -> AttachmentTarget? {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
        else {
            return nil
        }
        let appWindows = scene.windows.filter { !($0 is FeedbackDuckOverlayWindow) }
        let hostWindow = scene.keyWindow.flatMap { $0 is FeedbackDuckOverlayWindow ? nil : $0 }
            ?? appWindows.first(where: \.isKeyWindow)
            ?? appWindows.first(where: { !$0.isHidden })
        return AttachmentTarget(
            token: ObjectIdentifier(scene),
            hostWindow: hostWindow,
            hostRootController: hostWindow?.rootViewController,
            makeWindow: { FeedbackDuckOverlayWindow(windowScene: scene) }
        )
    }

    func attach() {
        guard !isAttached else { return }
        isAttached = true
        UIWindow.feedbackDuckInstallMotionHook()
        installObservers()
        syncState()
    }

    func detach() {
        guard isAttached || overlayWindow != nil || shakeController != nil else { return }
        isAttached = false
        removeObservers()
        overlayState.isKeyboardVisible = false
        teardownOverlayWindow()
        detachShakeController()
        shakeDebouncer.reset()
        attachedHostWindow = nil
        attachedHostWindowID = nil
    }

    func syncState() {
        guard isAttached else { return }
        if let target = targetProvider() {
            if overlayWindow == nil || targetToken != target.token {
                installOverlayWindow(makeWindow: target.makeWindow, token: target.token)
            }
            let targetWindowID = target.hostWindow.map(ObjectIdentifier.init)
            let targetRootID = target.hostRootController.map(ObjectIdentifier.init)
            let hostChanged = attachedHostWindow !== target.hostWindow
                || attachedHostWindowID != targetWindowID
                || attachedHostRootController !== target.hostRootController
                || attachedHostRootID != targetRootID
            if hostChanged {
                attachedHostWindow = target.hostWindow
                attachedHostWindowID = targetWindowID
                attachShakeController(to: target.hostRootController)
            }
        }
        updateVisibilityAndShake()
    }

    func handleSceneDidActivate(_ scene: UIWindowScene) {
        guard isAttached, scene.activationState == .foregroundActive else { return }
        syncState()
    }

    func handleSceneDidDisconnect(_ scene: UIScene) {
        guard targetToken == ObjectIdentifier(scene) else { return }
        teardownOverlayWindow()
        detachShakeController()
        attachedHostWindow = nil
        attachedHostWindowID = nil
        if isAttached {
            syncState()
        }
    }

    func handleWindowMotionEnded(_ motion: UIEvent.EventSubtype, window: UIWindow) {
        guard isAttached, motion == .motionShake, !(window is FeedbackDuckOverlayWindow) else { return }
        if let hostWindow = attachedHostWindow {
            guard window === hostWindow else { return }
        } else {
            guard window.isKeyWindow else { return }
        }
        let state = FeedbackDuck.state
        guard !overlayState.isKeyboardVisible,
              FeedbackDuckState.shouldDetectShake(runtime: FeedbackDuck.runtime, state: state),
              shakeDebouncer.shouldTrigger()
        else { return }
        FeedbackDuck.present(trigger: .shake)
    }

    private func installOverlayWindow(
        makeWindow: @MainActor () -> FeedbackDuckOverlayWindow,
        token: ObjectIdentifier
    ) {
        teardownOverlayWindow()

        let window = makeWindow()
        // Sit above normal app windows while staying below host UIAlertControllers and system alerts.
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.isOpaque = false

        let rootView = FeedbackDuckOverlayRootView(overlayState: overlayState) { [weak window] visible, frame in
            guard let window else { return }
            window.isBubbleVisible = visible
            window.bubbleFrame = visible ? frame : .zero
        }
        let hostingController = UIHostingController(rootView: rootView)
        hostingController.view.backgroundColor = .clear
        hostingController.view.isOpaque = false
        window.rootViewController = hostingController
        window.isHidden = true

        overlayWindow = window
        targetToken = token
    }

    private func teardownOverlayWindow() {
        if let window = overlayWindow {
            window.isBubbleVisible = false
            window.bubbleFrame = .zero
            window.isHidden = true
            window.rootViewController = nil
        }
        overlayWindow = nil
        targetToken = nil
    }

    private func attachShakeController(to hostRootController: UIViewController?) {
        detachShakeController()
        guard let hostRootController else { return }

        // Keep a fallback responder for hosts with no active first responder without stealing focus.
        let controller = ShakeDetectorViewController(debouncer: shakeDebouncer)
        let hostViewVisible = hostRootController.isViewLoaded && hostRootController.view.window != nil
        hostRootController.addChild(controller)
        if hostViewVisible {
            controller.beginAppearanceTransition(true, animated: false)
        }
        controller.view.frame = .zero
        hostRootController.view.addSubview(controller.view)
        controller.didMove(toParent: hostRootController)
        if hostViewVisible {
            controller.endAppearanceTransition()
        }

        shakeController = controller
        attachedHostRootController = hostRootController
        attachedHostRootID = ObjectIdentifier(hostRootController)
    }

    private func detachShakeController() {
        if let controller = shakeController {
            let wasInWindow = controller.isViewLoaded && controller.view.window != nil
            controller.willMove(toParent: nil)
            if wasInWindow {
                controller.beginAppearanceTransition(false, animated: false)
            }
            controller.view.removeFromSuperview()
            if wasInWindow {
                controller.endAppearanceTransition()
            }
            controller.removeFromParent()
        }
        shakeController = nil
        attachedHostRootController = nil
        attachedHostRootID = nil
    }

    private func updateVisibilityAndShake() {
        let state = FeedbackDuck.state
        let runtime = FeedbackDuck.runtime
        let showBubble = runtime != nil && FeedbackDuckState.shouldShowBubble(
            state: state,
            isKeyboardVisible: overlayState.isKeyboardVisible
        )
        if let window = overlayWindow {
            if !showBubble {
                window.isBubbleVisible = false
                window.bubbleFrame = .zero
            }
            window.isHidden = !showBubble
        }

        let isShakeActive = !overlayState.isKeyboardVisible
            && FeedbackDuckState.shouldDetectShake(runtime: runtime, state: state)
        shakeController?.update(isActive: isShakeActive) {
            guard !FeedbackDuck.overlayCoordinator.overlayState.isKeyboardVisible,
                  FeedbackDuckState.shouldDetectShake(runtime: FeedbackDuck.runtime, state: FeedbackDuck.state)
            else { return }
            FeedbackDuck.present(trigger: .shake)
        }
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let activateName = UIScene.didActivateNotification
        observers.append(
            center.addObserver(forName: activateName, object: nil, queue: .main) { [weak self] note in
                let sceneRef = note.object as? UIWindowScene
                MainActor.assumeIsolated {
                    if let scene = sceneRef {
                        self?.handleSceneDidActivate(scene)
                    } else {
                        self?.syncState()
                    }
                }
            }
        )
        let disconnectName = UIScene.didDisconnectNotification
        observers.append(
            center.addObserver(forName: disconnectName, object: nil, queue: .main) { [weak self] note in
                let sceneRef = note.object as? UIScene
                MainActor.assumeIsolated {
                    guard let scene = sceneRef else { return }
                    self?.handleSceneDidDisconnect(scene)
                }
            }
        )
        addObserver(for: UIWindow.didBecomeKeyNotification) { [weak self] in
            self?.syncState()
        }
        addObserver(for: UIResponder.keyboardWillShowNotification) { [weak self] in
            self?.overlayState.isKeyboardVisible = true
            self?.updateVisibilityAndShake()
        }
        addObserver(for: UIResponder.keyboardWillHideNotification) { [weak self] in
            self?.overlayState.isKeyboardVisible = false
            self?.updateVisibilityAndShake()
        }
    }

    private func addObserver(for name: Notification.Name, handler: @escaping @MainActor () -> Void) {
        let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                handler()
            }
        }
        observers.append(observer)
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }
}

private extension UIWindow {
    private typealias MotionEndedIMP = @convention(c) (
        AnyObject,
        Selector,
        UIEvent.EventSubtype,
        UIEvent?
    ) -> Void

    private static var originalMotionEndedIMP: MotionEndedIMP?

    private static let feedbackDuckMotionHookInstalled: Void = {
        let selector = #selector(UIResponder.motionEnded(_:with:))
        let swizzledSelector = #selector(UIWindow.feedbackDuck_motionEnded(_:with:))
        guard
            let originalMethod = class_getInstanceMethod(UIWindow.self, selector),
            let swizzledMethod = class_getInstanceMethod(UIWindow.self, swizzledSelector)
        else {
            return
        }
        originalMotionEndedIMP = unsafeBitCast(method_getImplementation(originalMethod), to: MotionEndedIMP.self)
        let added = class_addMethod(
            UIWindow.self,
            selector,
            method_getImplementation(swizzledMethod),
            method_getTypeEncoding(swizzledMethod)
        )
        if !added {
            method_exchangeImplementations(originalMethod, swizzledMethod)
        }
    }()

    static func feedbackDuckInstallMotionHook() {
        _ = feedbackDuckMotionHookInstalled
    }

    @objc dynamic func feedbackDuck_motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        Self.originalMotionEndedIMP?(self, #selector(UIResponder.motionEnded(_:with:)), motion, event)
        FeedbackDuck.overlayCoordinator.handleWindowMotionEnded(motion, window: self)
    }
}
