// swiftlint:disable file_length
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
    case mediaUnavailable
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
        case .mediaUnavailable:
            self = .mediaUnavailable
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
        case .mediaUnavailable: "feedback.status.mediaUnavailable"
        case .unexpected: "feedback.status.unexpected"
        }
    }
}

enum FeedbackResultSecondaryAction: Equatable {
    case sendNow
    case edit
    case discard
}

extension FeedbackDuckTypeKind {
    var feedbackType: FeedbackType {
        switch self {
        case .bug: .bug
        case .idea: .idea
        case .other: .other
        }
    }

    init(feedbackType: FeedbackType) {
        switch feedbackType {
        case .bug: self = .bug
        case .idea: self = .idea
        case .other: self = .other
        }
    }
}

/// Testable state and logic for Form -> Preview -> Result and the waiting-draft panel.
@MainActor
@Observable
// swiftlint:disable:next type_body_length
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
            if FeedbackDuckText.trim(message).isEmpty {
                dictated = false
                if let existing = recordedVoiceNote, existing.dictated {
                    recordedVoiceNote = VoiceNote(
                        m4aData: existing.m4aData,
                        durationMs: existing.durationMs,
                        dictated: false
                    )
                }
            }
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
    var voiceError: String?
    var editorError: String?
    var bodySizeError: String?

    var isScreenshotAttached = false {
        didSet {
            screenshotError = nil
            bodySizeError = nil
        }
    }

    var recordedVoiceNote: VoiceNote? {
        didSet {
            voiceError = nil
            messageError = nil
            bodySizeError = nil
        }
    }

    var isVoiceNoteAttached = false {
        didSet {
            voiceError = nil
            messageError = nil
            bodySizeError = nil
        }
    }

    var voiceNote: VoiceNote? {
        get {
            guard !isPublicRepo, isVoiceNoteAttached else { return nil }
            return recordedVoiceNote
        }
        set {
            if let newValue, !isPublicRepo {
                recordedVoiceNote = newValue
                isVoiceNoteAttached = true
            } else {
                recordedVoiceNote = nil
                isVoiceNoteAttached = false
            }
        }
    }

    var dictated = false
    var isRecordingVoice = false
    var recordingElapsedSeconds = 0
    var speechAssetState: TranscriberAssetState = .idle
    var voicePermissionDenied = false
    var voicePrefixBeforeRecording = ""
    var voiceLastMergedMessage: String?
    var voiceAnchoredTranscript = ""
    var voiceLastAppliedTranscript = ""
    var voiceHadTranscriptInSession = false

    var screenshotMarks: [ScreenshotMark] = []
    var capturedScreenshot: UIImage?
    var editedPreviewImage: UIImage?
    var attachedScreenshotData: Data?
    var isEncodingScreenshot = false

    /// One screen recording attached to this report. No attach toggle: a clip that exists is sent.
    var recordedVideoClip: VideoClip? {
        didSet {
            videoError = nil
            messageError = nil
            bodySizeError = nil
        }
    }

    var videoError: String?
    var videoThumbnail: UIImage?
    /// Over 4 MiB after the first re-encode. The form offers the 20 s trim.
    var videoNeedsTrim = false
    var isTrimmingVideo = false

    var waitingDraft: FeedbackReport?
    var preparedReport: FeedbackReport?
    var lastSentReport: FeedbackReport?
    var activeResult: FeedbackDuckResult?
    var isLastDraftSaved = true
    var path: [FeedbackRoute] = []

    let appId: String
    let isPublicRepo: Bool
    let publicRepo: FeedbackDuckPublicRepo?
    let fields: FeedbackDuckFields
    let types: [FeedbackDuckTypeOption]
    let screenshotsEnabled: Bool
    let branding: Bool
    let previewPlacement: FeedbackDuckPreviewPlacement
    let strings: FeedbackDuckStrings
    let diagnostics: FeedbackDiagnostics
    let sendManager: FeedbackDuckSendManager
    let voiceRecorder: FeedbackDuckVoiceRecorder
    let voicePlayer: FeedbackDuckAudioPlayer
    let videoSession: any FeedbackDuckVideoSessionControlling
    let store: FeedbackDuckDraftStore
    private let client: FeedbackDuckClient
    private let onDelivered: @MainActor () -> Void
    private let onHasWaitingDraftChanged: @MainActor (Bool) -> Void
    private let onClearCapturedScreenshot: @MainActor () -> Void
    let onHideForRecording: @MainActor () -> Void
    private let onDismiss: @MainActor () -> Void

    init(
        appId: String,
        isPublicRepo: Bool,
        publicRepo: FeedbackDuckPublicRepo? = nil,
        screenshotsEnabled: Bool = true,
        branding: Bool = true,
        previewPlacement: FeedbackDuckPreviewPlacement = .inline,
        fields: FeedbackDuckFields = .default,
        types: [FeedbackDuckTypeOption] = FeedbackDuckTypeOption.defaultTypes,
        capturedScreenshot: UIImage? = nil,
        strings: FeedbackDuckStrings,
        diagnostics: FeedbackDiagnostics,
        store: FeedbackDuckDraftStore,
        client: FeedbackDuckClient,
        sendManager: FeedbackDuckSendManager = FeedbackDuckSendManager(),
        voiceRecorder: FeedbackDuckVoiceRecorder = FeedbackDuckVoiceRecorder(),
        voicePlayer: FeedbackDuckAudioPlayer = FeedbackDuckAudioPlayer(),
        videoSession: (any FeedbackDuckVideoSessionControlling)? = nil,
        videoOutcome: FeedbackDuckVideoOutcome? = nil,
        onDelivered: @escaping @MainActor () -> Void = {},
        onHasWaitingDraftChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        onClearCapturedScreenshot: @escaping @MainActor () -> Void = {},
        onHideForRecording: @escaping @MainActor () -> Void = {},
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        self.appId = appId
        let resolvedIsPublic = isPublicRepo || publicRepo != nil
        self.isPublicRepo = resolvedIsPublic
        self.publicRepo = publicRepo
        var resolvedFields = fields
        if !screenshotsEnabled {
            resolvedFields.screenshot = .off
        }
        if resolvedIsPublic {
            resolvedFields.email = .off
            resolvedFields.screenshot = .off
            resolvedFields.markup = false
            resolvedFields.voice = .off
        }
        self.fields = resolvedFields
        let resolvedTypes = FeedbackDuckTypeOption.normalized(types)
        self.types = resolvedTypes
        type = resolvedTypes.first?.kind.feedbackType ?? .bug
        let resolvedScreenshots = resolvedFields.screenshot != .off
        self.screenshotsEnabled = resolvedScreenshots
        self.branding = branding
        self.previewPlacement = previewPlacement
        self.capturedScreenshot = resolvedScreenshots ? capturedScreenshot : nil
        isScreenshotAttached = resolvedFields.screenshot == .required && capturedScreenshot != nil
        self.strings = strings
        self.diagnostics = diagnostics
        self.store = store
        self.client = client
        self.sendManager = sendManager
        self.voiceRecorder = voiceRecorder
        self.voicePlayer = voicePlayer
        self.videoSession = videoSession ?? FeedbackDuckDisabledVideoSession()
        self.onDelivered = onDelivered
        self.onHasWaitingDraftChanged = onHasWaitingDraftChanged
        self.onClearCapturedScreenshot = onClearCapturedScreenshot
        self.onHideForRecording = onHideForRecording
        self.onDismiss = onDismiss
        applyVideoOutcome(videoOutcome)
    }

    convenience init(runtime: FeedbackDuckRuntime) {
        self.init(
            appId: runtime.config.appId,
            isPublicRepo: runtime.config.isPublic,
            publicRepo: runtime.config.publicRepo,
            screenshotsEnabled: runtime.config.effectiveFields.screenshot != .off,
            branding: runtime.config.branding,
            previewPlacement: runtime.config.previewPlacement,
            fields: runtime.config.effectiveFields,
            types: runtime.types,
            capturedScreenshot: runtime.capturedScreenshot,
            strings: runtime.strings,
            diagnostics: runtime.diagnostics,
            store: runtime.store,
            client: runtime.client,
            sendManager: runtime.sendManager,
            videoSession: runtime.videoSession,
            videoOutcome: runtime.takePendingVideoOutcome(),
            onDelivered: {
                runtime.playSentSound()
            },
            onHasWaitingDraftChanged: { hasDraft in
                runtime.state.hasWaitingDraft = hasDraft
            },
            onClearCapturedScreenshot: {
                runtime.clearCapturedScreenshot()
            },
            onHideForRecording: {
                runtime.hideFormForVideoRecording()
            },
            onDismiss: {
                runtime.dismiss()
            }
        )
        runtime.registerActiveFormModel(self)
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

    var visibleTypes: [FeedbackDuckTypeOption] {
        types
    }

    var showsTypePicker: Bool {
        types.count > 1
    }

    var canMarkupScreenshot: Bool {
        fields.markup
    }

    var canPreview: Bool {
        let hasMessage = !FeedbackDuckText.trim(message).isEmpty
        let hasVoice = !isPublicRepo && voiceNote != nil
        let hasVideo = !isPublicRepo && recordedVideoClip != nil
        guard hasMessage || hasVoice || hasVideo, !isEncodingScreenshot, !isRecordingVoice, !isTrimmingVideo else {
            return false
        }
        if fields.title == .required, FeedbackDuckText.trim(title).isEmpty {
            return false
        }
        if fields.email == .required, FeedbackDuckText.trim(email).isEmpty {
            return false
        }
        if fields.screenshot == .required, hasScreenshotRow, !isScreenshotAttached {
            return false
        }
        return true
    }

    var hasScreenshotRow: Bool {
        screenshotsEnabled && (capturedScreenshot != nil || attachedScreenshotData != nil)
    }

    func typeLabel(for type: FeedbackType) -> String {
        let matching = types.first { $0.kind.feedbackType == type }
        if let label = matching?.label, !FeedbackDuckText.trim(label).isEmpty {
            return label
        }
        return strings.label(for: type)
    }

    func typeIcon(for type: FeedbackType) -> String? {
        types.first(where: { $0.kind.feedbackType == type })?.icon
    }

    var deliveredIssueURL: URL? {
        guard case let .delivered(_, issueURL) = activeResult, let issueURL, let url = URL(string: issueURL),
              FeedbackDuckIssueLink.isTrustedGitHubURL(url) else { return nil }
        return url
    }

    var prefilledIssueURL: URL? {
        guard
            isPublicRepo,
            let slug = publicRepo?.slug,
            FeedbackDuckIssueLink.isValidSlug(slug),
            let report = preparedReport
        else {
            return nil
        }
        let context = FeedbackDuckIssueContext(
            slug: slug,
            typeLabel: typeLabel(for: report.type),
            title: report.title,
            message: report.message,
            fieldLabel: strings.string(for: "feedback.issue.field"),
            valueLabel: strings.string(for: "feedback.issue.value"),
            osLabel: strings.string(for: "feedback.preview.os"),
            osValue: displayOSValue(),
            appVersionLabel: strings.string(for: "feedback.preview.app_version"),
            appVersionValue: displayAppVersionValue(),
            languageLabel: strings.string(for: "feedback.preview.language"),
            languageValue: diagnostics.locale
        )
        guard let raw = FeedbackDuckIssueLink.url(for: context) else { return nil }
        return URL(string: raw)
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
        case .mediaUnavailable, .disabled, .unexpected:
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
        guard validateRequiredFields() else { return false }
        let screenshotData = await prepareScreenshotDataForPreview()
        if screenshotsEnabled, isScreenshotAttached, screenshotData == nil, screenshotError != nil {
            return false
        }

        let installId = await store.installId()
        do {
            let report = try FeedbackReport.make(
                appId: appId,
                type: type,
                title: fields.title == .off ? nil : title,
                message: message,
                email: fields.email == .off ? nil : email,
                isPublicRepo: isPublicRepo,
                dictated: dictated,
                screenshotData: screenshotData,
                voiceNote: isPublicRepo ? nil : voiceNote,
                videoClip: isPublicRepo ? nil : recordedVideoClip,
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
        if outcome.result.isDelivered {
            onDelivered()
        }
    }

    func clearErrorsForInputChange() {
        bodySizeError = nil
    }

    private func validateRequiredFields() -> Bool {
        let requiredHint = strings.string(for: "feedback.form.error.required")
        if fields.title == .required, FeedbackDuckText.trim(title).isEmpty {
            titleError = requiredHint
            return false
        }
        if fields.email == .required {
            let cleanEmail = FeedbackDuckText.trim(email)
            if cleanEmail.isEmpty {
                emailError = requiredHint
                return false
            }
            if !FeedbackReport.isEmailValid(cleanEmail) {
                emailError = strings.string(for: "feedback.form.error.email_invalid")
                return false
            }
        }
        if fields.screenshot == .required, hasScreenshotRow, !isScreenshotAttached {
            screenshotError = requiredHint
            return false
        }
        return true
    }

    func clearAllErrors() {
        titleError = nil
        messageError = nil
        emailError = nil
        screenshotError = nil
        voiceError = nil
        videoError = nil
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
        case .audioTooLarge, .audioTooLong, .audioInvalid:
            voiceError = hint
        case .videoTooLarge, .videoInvalid:
            videoError = hint
        case .bodyTooLarge, .appIdInvalid, .diagnosticsTooLong:
            bodySizeError = hint
        }
    }
}

// swiftlint:enable file_length
