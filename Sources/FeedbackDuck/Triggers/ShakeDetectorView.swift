import SwiftUI
import UIKit

/// Swizzle-free shake detector installed as a hidden zero-size view controller.
@MainActor
final class ShakeDetectorViewController: UIViewController {
    var onShake: (@MainActor () -> Void)?
    var isActive = false
    private var lastShakeTime: Date = .distantPast
    private var isKeyboardVisible = false
    private var keyboardShowObserver: NSObjectProtocol?
    private var keyboardHideObserver: NSObjectProtocol?

    override var canBecomeFirstResponder: Bool {
        isActive && !isKeyboardVisible
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Observers were off while hidden, so a keyboardDidHide may be missed. The
        // first-responder check still protects a focused host text field.
        isKeyboardVisible = false
        installKeyboardObservers()
        becomeFirstResponderIfEligible()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeKeyboardObservers()
        isKeyboardVisible = false
        if isFirstResponder {
            resignFirstResponder()
        }
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        guard isActive, motion == .motionShake else { return }
        let now = Date()
        guard now.timeIntervalSince(lastShakeTime) >= 1.5 else { return }
        lastShakeTime = now
        onShake?()
    }

    func update(isActive: Bool, onShake: @escaping @MainActor () -> Void) {
        let wasActive = self.isActive
        self.isActive = isActive
        self.onShake = onShake
        if isActive, !wasActive, view.window != nil {
            becomeFirstResponderIfEligible()
        } else if !isActive, isFirstResponder {
            resignFirstResponder()
        }
    }

    func becomeFirstResponderIfEligible(
        currentFirstResponder: @MainActor () -> UIResponder? = { UIResponder.feedbackDuckCurrentFirstResponder() }
    ) {
        guard isActive, view.window != nil, !isKeyboardVisible else { return }
        if let current = currentFirstResponder(), current !== self {
            return
        }
        if !isFirstResponder {
            becomeFirstResponder()
        }
    }

    func handleKeyboardWillShow() {
        isKeyboardVisible = true
    }

    func handleKeyboardDidHide(
        currentFirstResponder: @MainActor () -> UIResponder? = { UIResponder.feedbackDuckCurrentFirstResponder() }
    ) {
        isKeyboardVisible = false
        becomeFirstResponderIfEligible(currentFirstResponder: currentFirstResponder)
    }

    private func installKeyboardObservers() {
        if keyboardShowObserver == nil {
            keyboardShowObserver = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillShowNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleKeyboardWillShow()
                }
            }
        }
        if keyboardHideObserver == nil {
            keyboardHideObserver = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardDidHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleKeyboardDidHide()
                }
            }
        }
    }

    private func removeKeyboardObservers() {
        if let observer = keyboardShowObserver {
            NotificationCenter.default.removeObserver(observer)
            keyboardShowObserver = nil
        }
        if let observer = keyboardHideObserver {
            NotificationCenter.default.removeObserver(observer)
            keyboardHideObserver = nil
        }
    }
}

private extension UIResponder {
    @MainActor private weak static var feedbackDuckActiveResponder: UIResponder?

    @MainActor
    static func feedbackDuckCurrentFirstResponder() -> UIResponder? {
        feedbackDuckActiveResponder = nil
        UIApplication.shared.sendAction(
            #selector(feedbackDuckRecordFirstResponder(_:)),
            to: nil,
            from: nil,
            for: nil
        )
        return feedbackDuckActiveResponder
    }

    @objc private func feedbackDuckRecordFirstResponder(_: Any?) {
        UIResponder.feedbackDuckActiveResponder = self
    }
}

struct ShakeDetectorView: UIViewControllerRepresentable {
    let isActive: Bool
    let onShake: @MainActor () -> Void

    func makeUIViewController(context _: Context) -> ShakeDetectorViewController {
        let controller = ShakeDetectorViewController()
        controller.isActive = isActive
        controller.onShake = onShake
        return controller
    }

    func updateUIViewController(_ controller: ShakeDetectorViewController, context _: Context) {
        controller.update(isActive: isActive, onShake: onShake)
    }
}
