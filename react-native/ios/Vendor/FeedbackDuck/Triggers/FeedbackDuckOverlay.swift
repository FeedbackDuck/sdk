import Observation
import SwiftUI
import UIKit

/// Passthrough overlay window that hosts the floating bubble without taking key window focus.
@MainActor
final class FeedbackDuckOverlayWindow: UIWindow {
    var isBubbleVisible = false
    var bubbleFrame: CGRect = .zero
    var isShakeActive = false
    var shakeDebouncer: FeedbackDuckShakeDebouncer?
    var onShake: (@MainActor () -> Void)?

    override var canBecomeKey: Bool {
        false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isBubbleVisible, !bubbleFrame.isEmpty, bubbleFrame.contains(point) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        guard isShakeActive, motion == .motionShake else { return }
        if let shakeDebouncer, !shakeDebouncer.shouldTrigger() {
            return
        }
        onShake?()
    }
}

@MainActor
@Observable
final class FeedbackDuckOverlayVisibilityState {
    var isKeyboardVisible = false
}

private struct FeedbackDuckOverlayRootView: View {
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

/// Coordinates the host-less overlay window and swizzle-free app-window shake detector.
@MainActor
final class FeedbackDuckOverlayCoordinator {
    private(set) var isAttached = false
    var targetToken: ObjectIdentifier?
    var overlayWindow: FeedbackDuckOverlayWindow?
    private(set) weak var attachedHostRootController: UIViewController?
    private(set) var shakeController: ShakeDetectorViewController?

    let overlayState = FeedbackDuckOverlayVisibilityState()
    private let shakeDebouncer = FeedbackDuckShakeDebouncer()
    private var observers: [NSObjectProtocol] = []

    struct AttachmentTarget {
        let token: ObjectIdentifier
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
            hostRootController: hostWindow?.rootViewController,
            makeWindow: { FeedbackDuckOverlayWindow(windowScene: scene) }
        )
    }

    func attach() {
        guard !isAttached else { return }
        isAttached = true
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
    }

    func syncState() {
        guard isAttached else { return }
        if let target = targetProvider() {
            if overlayWindow == nil || targetToken != target.token {
                installOverlayWindow(makeWindow: target.makeWindow, token: target.token)
            }
            if attachedHostRootController !== target.hostRootController {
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
        if isAttached {
            syncState()
        }
    }

    private func installOverlayWindow(
        makeWindow: @MainActor () -> FeedbackDuckOverlayWindow,
        token: ObjectIdentifier
    ) {
        teardownOverlayWindow()

        let window = makeWindow()
        window.windowLevel = .alert - 1
        window.backgroundColor = .clear
        window.isOpaque = false
        window.shakeDebouncer = shakeDebouncer
        window.onShake = {
            guard FeedbackDuck.state.shakeEnabled, !FeedbackDuck.state.isPresented else { return }
            FeedbackDuck.present(trigger: .shake)
        }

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

        // Reuse the swizzle-free responder-chain detector on the app key window so
        // we never steal keyboard focus or make the overlay window key.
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

        let isShakeActive = FeedbackDuckState.shouldDetectShake(runtime: runtime, state: state)
        overlayWindow?.isShakeActive = isShakeActive
        shakeController?.update(isActive: isShakeActive) {
            guard FeedbackDuck.state.shakeEnabled, !FeedbackDuck.state.isPresented else { return }
            FeedbackDuck.present(trigger: .shake)
        }
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let activateName = UIWindowScene.didActivateNotification
        observers.append(
            center.addObserver(forName: activateName, object: nil, queue: .main) { [weak self] notification in
                let sceneRef = notification.object as? UIWindowScene
                MainActor.assumeIsolated {
                    guard let scene = sceneRef else { return }
                    self?.handleSceneDidActivate(scene)
                }
            }
        )
        let disconnectName = UIScene.didDisconnectNotification
        observers.append(
            center.addObserver(forName: disconnectName, object: nil, queue: .main) { [weak self] notification in
                let sceneRef = notification.object as? UIScene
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
