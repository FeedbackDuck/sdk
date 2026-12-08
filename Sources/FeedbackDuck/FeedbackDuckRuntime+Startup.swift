import Foundation

/// Trigger defaults and the launch auto-retry.
@MainActor
extension FeedbackDuckRuntime {
    func applyResolvedTriggers(isBeta: Bool) {
        state.bubbleEnabled = FeedbackDuckTriggerResolver.resolve(
            trigger: config.bubble,
            userChoice: preferences.bubbleUserChoice(),
            isBeta: isBeta
        )
        state.shakeEnabled = FeedbackDuckTriggerResolver.resolve(
            trigger: config.shake,
            userChoice: preferences.shakeUserChoice(),
            isBeta: isBeta
        )
        FeedbackDuck.syncOverlayState()
    }

    func runStartup() async {
        let needsBetaCheck = (config.bubble == .beta && preferences.bubbleUserChoice() == nil)
            || (config.shake == .beta && preferences.shakeUserChoice() == nil)

        if needsBetaCheck {
            let isBeta = await betaCheck()
            if !Task.isCancelled {
                applyResolvedTriggers(isBeta: isBeta)
            }
        }

        guard !Task.isCancelled else { return }
        await refreshWaitingDraftFlag()

        guard !Task.isCancelled else { return }
        if await store.shouldAutoRetryOnLaunch(), let draft = await store.pendingDraft() {
            let task = sendManager.startSend(
                report: draft,
                saveDraftFirst: false,
                isPublicRepo: config.isPublic,
                store: store,
                client: client,
                onDraftPresenceChanged: { [weak self] hasDraft in
                    self?.state.hasWaitingDraft = hasDraft
                }
            )
            _ = await task?.value
        }
    }
}
