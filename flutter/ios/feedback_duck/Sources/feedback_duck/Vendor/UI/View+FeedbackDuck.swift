import SwiftUI
import UIKit

private struct FeedbackDuckHostModifier: ViewModifier {
    @State private var isKeyboardVisible = false

    func body(content: Content) -> some View {
        let state = FeedbackDuck.state
        let runtime = FeedbackDuck.runtime
        let showBubble = FeedbackDuckState.shouldShowBubble(state: state, isKeyboardVisible: isKeyboardVisible)

        content
            .overlay {
                if let runtime, showBubble {
                    FeedbackBubbleOverlay(
                        theme: runtime.config.theme,
                        bottomInset: runtime.config.bubbleBottomInset,
                        preferences: runtime.preferences,
                        label: runtime.strings.string(for: "feedback.bubble.label"),
                        onTap: {
                            FeedbackDuck.present(trigger: .bubble)
                        }
                    )
                }
            }
            .background(
                ShakeDetectorView(
                    isActive: FeedbackDuckState.shouldDetectShake(runtime: runtime, state: state),
                    onShake: {
                        guard FeedbackDuck.state.shakeEnabled, !FeedbackDuck.state.isPresented else { return }
                        FeedbackDuck.present(trigger: .shake)
                    }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
    }
}

public extension View {
    /// Installs the Feedback Duck floating bubble and shake trigger.
    func feedbackDuck() -> some View {
        modifier(FeedbackDuckHostModifier())
    }
}
