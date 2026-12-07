import SwiftUI
import UIKit

@MainActor
protocol FeedbackDuckPresenting: AnyObject {
    func present(
        rootView: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool
    func dismiss(completion: @escaping @MainActor () -> Void)
}

/// Presents Feedback Duck as a full-screen `UIHostingController` from the top-most view controller.
@MainActor
final class UIKitFeedbackDuckPresenter: NSObject, FeedbackDuckPresenting, UIAdaptivePresentationControllerDelegate {
    private weak var presentedController: FeedbackDuckHostingController?
    private var isPresenting = false
    private var onDismissed: (@MainActor () -> Void)?

    func present(
        rootView: FeedbackDuckRootView,
        onPresented: @escaping @MainActor () -> Void,
        onDismissed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard let presenter = eligiblePresenter() else { return false }

        self.onDismissed = onDismissed
        let controller = FeedbackDuckHostingController(rootView: rootView) { [weak self] in
            self?.handleDismissal()
        }
        controller.modalPresentationStyle = .fullScreen
        controller.presentationController?.delegate = self
        presentedController = controller
        isPresenting = true

        // UIKit can drop a presentation without calling the completion (for example while
        // another transition runs). Recover so the SDK never stays blocked until relaunch.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.presentationWatchdog) { [weak self, weak controller] in
            MainActor.assumeIsolated {
                guard let self, self.isPresenting, self.presentedController === controller else { return }
                if controller?.presentingViewController == nil {
                    self.handleDismissal()
                }
            }
        }

        presenter.present(controller, animated: true) { [weak self, weak controller] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPresenting = false
                let isActive = controller != nil
                    && self.presentedController === controller
                    && controller?.isBeingDismissed == false
                    && controller?.presentingViewController != nil
                if isActive {
                    onPresented()
                } else {
                    self.handleDismissal()
                }
            }
        }
        return true
    }

    func dismiss(completion: @escaping @MainActor () -> Void) {
        guard let controller = presentedController else {
            handleDismissal()
            completion()
            return
        }
        if controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true) { [weak self] in
                MainActor.assumeIsolated {
                    self?.handleDismissal()
                    completion()
                }
            }
        } else {
            handleDismissal()
            completion()
        }
    }

    nonisolated func presentationControllerDidDismiss(_: UIPresentationController) {
        Task { @MainActor [weak self] in
            self?.handleDismissal()
        }
    }

    private static let presentationWatchdog: TimeInterval = 2

    private func eligiblePresenter() -> UIViewController? {
        // A controller that is no longer on screen and not in transition is stale. Drop it.
        if let stale = presentedController, !isPresenting, stale.presentingViewController == nil {
            handleDismissal()
        }
        if presentedController != nil || isPresenting {
            return nil
        }
        guard let presenter = Self.topMostViewController() else {
            return nil
        }
        let isBusy = presenter.presentedViewController != nil
            || presenter.isBeingDismissed
            || presenter.isBeingPresented
            || presenter.view.window == nil
        return isBusy ? nil : presenter
    }

    private func handleDismissal() {
        isPresenting = false
        presentedController = nil
        let callback = onDismissed
        onDismissed = nil
        callback?()
    }

    static func topMostViewController() -> UIViewController? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }

        let ordered = windowScenes.filter { $0.activationState == .foregroundActive }
            + windowScenes.filter { $0.activationState == .foregroundInactive }

        for scene in ordered {
            let appWindows = scene.windows.filter { !($0 is FeedbackDuckOverlayWindow) }
            let keyWindow = scene.keyWindow.flatMap { $0 is FeedbackDuckOverlayWindow ? nil : $0 }
                ?? appWindows.first(where: \.isKeyWindow)
                ?? appWindows.first(where: { !$0.isHidden })
            if let root = keyWindow?.rootViewController {
                return topMostViewController(from: root)
            }
        }
        return nil
    }

    static func topMostViewController(from root: UIViewController) -> UIViewController {
        var current = root
        while let next = nextController(from: current) {
            current = next
        }
        return current
    }

    private static func nextController(from current: UIViewController) -> UIViewController? {
        if let presented = current.presentedViewController, !presented.isBeingDismissed {
            return presented
        }
        if let navigation = current as? UINavigationController {
            return navigation.visibleViewController ?? navigation.topViewController
        }
        if let tab = current as? UITabBarController {
            return tab.selectedViewController
        }
        if let split = current as? UISplitViewController {
            return split.viewControllers.last
        }
        return nil
    }
}

@MainActor
private final class FeedbackDuckHostingController: UIHostingController<FeedbackDuckRootView> {
    private var onDidDismiss: (@MainActor () -> Void)?

    init(rootView: FeedbackDuckRootView, onDidDismiss: @escaping @MainActor () -> Void) {
        self.onDidDismiss = onDidDismiss
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            let callback = onDidDismiss
            onDidDismiss = nil
            callback?()
        }
    }
}
