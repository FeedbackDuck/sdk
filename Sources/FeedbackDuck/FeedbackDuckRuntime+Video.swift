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
        guard canStartVideoFromBubble, !state.isPresented, !isPresenting, !videoSession.isBusy else {
            return
        }
        Task { await videoSession.start(source: source) }
    }

    /// Stashes the open form model while recording so typed text and attachments return intact.
    func hideFormForVideoRecording() {
        pausedFormModelForVideo = activeFormModel
        dismiss()
    }

    /// Reclaims the stashed form model on the next presentation after recording.
    func makeOrResumeFormModel() -> FeedbackDuckFormModel {
        guard let resumed = pausedFormModelForVideo else {
            return FeedbackDuckFormModel(runtime: self)
        }
        pausedFormModelForVideo = nil
        if let outcome = takePendingVideoOutcome() {
            resumed.applyVideoOutcome(outcome)
        }
        registerActiveFormModel(resumed)
        return resumed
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
