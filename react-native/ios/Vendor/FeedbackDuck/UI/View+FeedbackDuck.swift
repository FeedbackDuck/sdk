import SwiftUI
import UIKit

struct FeedbackDuckHostModifier: ViewModifier {
    @State private var isKeyboardVisible = false

    @MainActor
    static func makeBubbleOverlay(runtime: FeedbackDuckRuntime) -> FeedbackBubbleOverlay {
        FeedbackBubbleOverlay(runtime: runtime)
    }

    func body(content: Content) -> some View {
        let state = FeedbackDuck.state
        let runtime = FeedbackDuck.runtime
        let showBubble = FeedbackDuckState.shouldShowBubble(state: state, isKeyboardVisible: isKeyboardVisible)

        content
            .overlay {
                if let runtime, showBubble {
                    Self.makeBubbleOverlay(runtime: runtime)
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
