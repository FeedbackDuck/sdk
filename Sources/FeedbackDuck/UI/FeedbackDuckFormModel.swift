import Foundation
import Observation
import UIKit

enum FeedbackRoute: Hashable {
    case preview
    case editor
}

enum FeedbackResultKind: Equatable {
    case delivered
    case retry
    case rejected
    case tooLarge
    case disabled
    case unexpected

    init(result: FeedbackDuckResult) {
        switch result {
        case .delivered:
            self = .delivered
        case .retry:
            self = .retry
        case .rejected:
            self = .rejected
        case .tooLarge:
            self = .tooLarge
        case .disabled:
            self = .disabled
        case .unexpected, .encodingFailed:
            self = .unexpected
        }
    }

    var keyPrefix: String {
        switch self {
        case .delivered: "feedback.status.delivered"
        case .retry: "feedback.status.retry"
        case .rejected: "feedback.status.rejected"
        case .tooLarge: "feedback.status.tooLarge"
        case .disabled: "feedback.status.disabled"
        case .unexpected: "feedback.status.unexpected"
        }
    }
}

enum FeedbackResultSecondaryAction: Equatable {
    case sendNow
    case edit
    case discard
}

/// Testable state and logic for Form -> Preview -> Result and the waiting-draft panel.
@MainActor
@Observable
final class FeedbackDuckFormModel {
    var type: FeedbackType = .bug {
        didSet { clearErrorsForInputChange() }
    }

    var title: String = "" {
        didSet {
            titleError = nil
            bodySizeError = nil
        }
    }

    var message: String = "" {
        didSet {
            messageError = nil
            bodySizeError = nil
        }
    }

    var email: String = "" {
        didSet {
            emailError = nil
            bodySizeError = nil
        }
    }

    var titleError: String?
    var messageError: String?
    var emailError: String?
    var screenshotError: String?
    var editorError: String?
    var bodySizeError: String?

    var isScreenshotAttached = false {
        didSet {
            screenshotError = nil
            bodySizeError = nil
        }
    }

    var screenshotMarks: [ScreenshotMark] = []
    var capturedScreenshot: UIImage?
    var editedPreviewImage: UIImage?
    var attachedScreenshotData: Data?
    var isEncodingScreenshot = false

    var waitingDraft: FeedbackReport?
    var preparedReport: FeedbackReport?
    var lastSentReport: FeedbackReport?
    var activeResult: FeedbackDuckResult?
    var isLastDraftSaved = true
    var path: [FeedbackRoute] = []

    let appId: String
    let isPublicRepo: Bool
    let screenshotsEnabled: Bool
    let branding: Bool
    let strings: FeedbackDuckStrings
    let diagnostics: FeedbackDiagnostics
    let sendManager: FeedbackDuckSendManager
    private let store: FeedbackDuckDraftStore
    private let client: FeedbackDuckClient
    private let onHasWaitingDraftChanged: @MainActor (Bool) -> Void
    private let onClearCapturedScreenshot: @MainActor () -> Void
    private let onDismiss: @MainActor () -> Void

    init(
        appId: String,
        isPublicRepo: Bool,
        screenshotsEnabled: Bool = true,
        branding: Bool = true,
        capturedScreenshot: UIImage? = nil,
        strings: FeedbackDuckStrings,
        diagnostics: FeedbackDiagnostics,
        store: FeedbackDuckDraftStore,
        client: FeedbackDuckClient,
        sendManager: FeedbackDuckSendManager = FeedbackDuckSendManager(),
        onHasWaitingDraftChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        onClearCapturedScreenshot: @escaping @MainActor () -> Void = {},
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        self.appId = appId
        self.isPublicRepo = isPublicRepo
        let resolvedScreenshots = screenshotsEnabled && !isPublicRepo
        self.screenshotsEnabled = resolvedScreenshots
        self.branding = branding
        self.capturedScreenshot = resolvedScreenshots ? capturedScreenshot : nil
        self.strings = strings
        self.diagnostics = diagnostics
        self.store = store
        self.client = client
        self.sendManager = sendManager
        self.onHasWaitingDraftChanged = onHasWaitingDraftChanged
        self.onClearCapturedScreenshot = onClearCapturedScreenshot
        self.onDismiss = onDismiss
    }

    convenience init(runtime: FeedbackDuckRuntime) {
        self.init(
            appId: runtime.config.appId,
            isPublicRepo: runtime.config.isPublicRepo,
            screenshotsEnabled: runtime.config.screenshots && !runtime.config.isPublicRepo,
            branding: runtime.config.branding,
            capturedScreenshot: runtime.capturedScreenshot,
            strings: runtime.strings,
            diagnostics: runtime.diagnostics,
            store: runtime.store,
            client: runtime.client,
            sendManager: runtime.sendManager,
            onHasWaitingDraftChanged: { hasDraft in
                runtime.state.hasWaitingDraft = hasDraft
            },
            onClearCapturedScreenshot: {
                runtime.clearCapturedScreenshot()
            },
            onDismiss: {
                runtime.dismiss()
            }
        )
    }

    var inFlightReportIds: Set<String> {
        sendManager.inFlightReportIds
    }

    var isSendingPrepared: Bool {
        preparedReport.map { sendManager.isInFlight($0.reportId) } ?? false
    }

    var isSendingWaitingDraft: Bool {
        waitingDraft.map { sendManager.isInFlight($0.reportId) } ?? false
    }

    var isSendingResult: Bool {
        (lastSentReport ?? waitingDraft).map { sendManager.isInFlight($0.reportId) } ?? false
    }

    var isSending: Bool {
        isSendingPrepared || isSendingWaitingDraft || isSendingResult
    }

    var canPreview: Bool {
        !FeedbackDuckText.trim(message).isEmpty && !isEncodingScreenshot
    }

    var hasScreenshotRow: Bool {
        screenshotsEnabled && (capturedScreenshot != nil || attachedScreenshotData != nil)
    }

    var thumbnailImage: UIImage? {
        editedPreviewImage ?? capturedScreenshot ?? attachedScreenshotData.flatMap { UIImage(data: $0) }
    }

    var editableImage: UIImage? {
        capturedScreenshot ?? attachedScreenshotData.flatMap { UIImage(data: $0) }
    }

    var previewData: FeedbackDuckPreview? {
        preparedReport?.preview(isPublicRepo: isPublicRepo)
    }

    var resultKind: FeedbackResultKind? {
        activeResult.map(FeedbackResultKind.init(result:))
    }

    var secondaryAction: FeedbackResultSecondaryAction? {
        guard let resultKind else { return nil }
        switch resultKind {
        case .delivered:
            return nil
        case .retry:
            return .sendNow
        case .rejected, .tooLarge:
            return .edit
        case .disabled, .unexpected:
            return .discard
        }
    }

    func loadWaitingDraft() async {
        let draft = await store.pendingDraft()
        waitingDraft = draft
        onHasWaitingDraftChanged(draft != nil)
    }

    func waitingDraftSubtitle() -> String? {
        guard let waitingDraft else { return nil }
        return strings.string(
            for: "feedback.draft.not_sent",
            replacements: ["{title}": waitingDraft.draftLabel]
        )
    }

    @discardableResult
    func validateAndPreparePreview() async -> Bool {
        clearAllErrors()
        let screenshotData = await prepareScreenshotDataForPreview()
        if screenshotsEnabled, isScreenshotAttached, screenshotData == nil, screenshotError != nil {
            return false
        }

        let installId = await store.installId()
        do {
            let report = try FeedbackReport.make(
                appId: appId,
                type: type,
                title: title,
                message: message,
                email: email,
                isPublicRepo: isPublicRepo,
                screenshotData: screenshotData,
                diagnostics: diagnostics,
                installId: installId
            )
            preparedReport = report
            path = [.preview]
            return true
        } catch let error as FeedbackDuckValidationError {
            applyValidationError(error)
            return false
        } catch {
            bodySizeError = strings.string(for: "feedback.status.unexpected.body")
            return false
        }
    }

    func sendPreparedReport() async {
        guard let report = preparedReport, let task = sendManager.startSend(
            report: report,
            saveDraftFirst: true,
            isPublicRepo: isPublicRepo,
            store: store,
            client: client,
            onDraftPresenceChanged: onHasWaitingDraftChanged
        ) else {
            return
        }
        let outcome = await task.value
        await applySendOutcome(outcome)
    }

    func sendWaitingDraft() async {
        guard let draft = waitingDraft ?? lastSentReport else { return }
        let saveBeforeSend = (waitingDraft == nil)
        guard let task = sendManager.startSend(
            report: draft,
            saveDraftFirst: saveBeforeSend,
            isPublicRepo: isPublicRepo,
            store: store,
            client: client,
            onDraftPresenceChanged: onHasWaitingDraftChanged
        ) else {
            return
        }
        let outcome = await task.value
        await applySendOutcome(outcome)
    }
}

extension FeedbackDuckFormModel {
    func discardWaitingDraft() async {
        try? await store.discardDraft()
        waitingDraft = nil
        onHasWaitingDraftChanged(false)
    }

    func handleResultDone() {
        dropScreenshotState()
        onDismiss()
    }

    func handleResultSecondary() async {
        guard let secondaryAction else { return }
        switch secondaryAction {
        case .sendNow:
            await sendWaitingDraft()
        case .edit:
            editAfterFailure()
        case .discard:
            await discardWaitingDraft()
            dropScreenshotState()
            onDismiss()
        }
    }

    func close() {
        dropScreenshotState()
        onDismiss()
    }

    func displayOSValue() -> String {
        "iOS \(diagnostics.osVersion)"
    }

    func displayAppVersionValue() -> String {
        "\(diagnostics.appVersion) (\(diagnostics.build))"
    }

    func clearCapturedScreenshot() {
        onClearCapturedScreenshot()
    }

    func applySendOutcome(_ outcome: FeedbackDuckSendOutcome) async {
        // Clear the send sources before the first await. The in-flight id is already
        // released here, so a tap in this gap must find nothing to send again.
        preparedReport = nil
        waitingDraft = nil
        dropScreenshotState()
        await loadWaitingDraft()
        lastSentReport = outcome.outgoing
        isLastDraftSaved = outcome.draftSaved
        activeResult = outcome.result
        path = []
    }

    func clearErrorsForInputChange() {
        bodySizeError = nil
    }

    func clearAllErrors() {
        titleError = nil
        messageError = nil
        emailError = nil
        screenshotError = nil
        bodySizeError = nil
    }

    private func applyValidationError(_ error: FeedbackDuckValidationError) {
        let hint = strings.errorMessage(for: error)
        switch error {
        case .titleTooLong:
            titleError = hint
        case .messageEmpty, .messageTooLong:
            messageError = hint
        case .emailInvalid:
            emailError = hint
        case .screenshotTooLarge:
            screenshotError = hint
        case .bodyTooLarge, .appIdInvalid, .diagnosticsTooLong:
            bodySizeError = hint
        }
    }
}
