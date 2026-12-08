import Foundation

/// Screen video entry points and the outcome handoff to the form.
@MainActor
extension FeedbackDuckRuntime {
    /// True when the bubble long-press may start a recording.
    var canStartVideoFromBubble: Bool {
        FeedbackDuckVideoRules.canRecord(
            fields: config.effectiveFields,
            isPublicRepo: config.isPublic,
            isAvailable: videoSession.isAvailable
        )
    }

    /// Bubble entry point. The form is not on screen, so capture starts at once.
    func startVideoRecording(source: FeedbackDuckVideoSource) {
        guard canStartVideoFromBubble, !state.isPresented, !isPresenting, !videoSession.isRecording else {
            return
        }
        Task { await videoSession.start(source: source) }
    }

    /// One-shot handoff to the form model that the next presentation creates.
    func takePendingVideoOutcome() -> FeedbackDuckVideoOutcome? {
        defer { pendingVideoOutcome = nil }
        return pendingVideoOutcome
    }

    func presentVideoOutcome(_ outcome: FeedbackDuckVideoOutcome) {
        if let activeFormModel, state.isPresented {
            activeFormModel.applyVideoOutcome(outcome)
            return
        }
        pendingVideoOutcome = outcome
        present(trigger: .video)
    }
}
