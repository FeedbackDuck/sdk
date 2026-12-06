import Foundation

// Wire contract for `POST /v2/feedback` (contract v2).
// Frozen values. Do not add fields: the server rejects unknown keys.

/// Contract constants shared by the client, the draft store, and the tests.
enum FeedbackDuckContract {
    static let version = 2
    static let maximumAppIdLength = 64
    static let maximumMessageLength = 5000
    static let maximumTitleLength = 120
    static let maximumEmailLength = 254
    static let maximumDiagnosticLength = 32
    static let maximumLocaleLength = 35
    static let maximumBodyBytes = 16 * 1024
    static let maximumScreenshotBytes = 460_800
    static let maximumScreenshotSidePx = 2048
    static let maximumAudioBytes = 524_288
    static let maximumAudioDurationMs = 120_000
    static let defaultRetryAfter: TimeInterval = 60
    static let defaultTimeout: TimeInterval = 8
    static let mediaTimeout: TimeInterval = 30
    static let draftLabelLimit = 40
    static let unknownValue = "unknown"

    /// Whitespace, newlines, and the byte order mark.
    static let trimCharacters: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.formUnion(CharacterSet(charactersIn: "\u{FEFF}"))
        return set
    }()
}

/// Text rules shared by validation, diagnostics, and the draft store.
/// The server counts Unicode code points, so this code counts the same unit.
enum FeedbackDuckText {
    /// Trims whitespace, newlines, and U+FEFF at both ends.
    static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: FeedbackDuckContract.trimCharacters)
    }

    /// Counts Unicode code points. One emoji counts as one code point.
    static func length(of value: String) -> Int {
        value.unicodeScalars.count
    }

    /// Trims, then cuts to a code point limit. An empty value becomes `unknown`.
    static func clamp(_ value: String, to limit: Int) -> String {
        let trimmed = trim(value)
        guard !trimmed.isEmpty else { return FeedbackDuckContract.unknownValue }
        return prefixCodePoints(of: trimmed, limit: limit)
    }

    /// Cuts a string to at most `limit` Unicode code points.
    static func prefixCodePoints(of value: String, limit: Int) -> String {
        guard length(of: value) > limit else { return value }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: value.unicodeScalars.prefix(limit))
        return String(scalars)
    }

    /// Builds the short draft label: trimmed title if non-empty, else first 40 code points of message.
    static func draftLabel(title: String?, message: String) -> String {
        if let title {
            let trimmedTitle = trim(title)
            if !trimmedTitle.isEmpty {
                return trimmedTitle
            }
        }
        return prefixCodePoints(of: trim(message), limit: FeedbackDuckContract.draftLabelLimit)
    }
}

/// Feedback type. The app maps each case to a localized label.
enum FeedbackType: String, Codable, Sendable, CaseIterable {
    case bug
    case idea
    case other
}

/// Non-identifying diagnostics. Five fields only. No device ID, no device model, no logs.
struct FeedbackDiagnostics: Codable, Sendable, Equatable {
    let platform: String
    let osVersion: String
    let appVersion: String
    let build: String
    let locale: String
}

/// One recorded voice note attached to a report.
struct VoiceNote: Sendable, Equatable {
    let m4aData: Data
    let durationMs: Int
    let dictated: Bool
}

/// One feedback report. Wire JSON excludes `screenshotData` and `voiceNote`.
struct FeedbackReport: Codable, Sendable, Equatable {
    // swiftlint:disable:next identifier_name
    let v: Int
    let appId: String
    let reportId: String
    let installId: String
    let type: FeedbackType
    var title: String?
    let message: String
    var email: String?
    var dictated: Bool?
    var screenshotData: Data?
    var voiceNote: VoiceNote?
    let diagnostics: FeedbackDiagnostics

    init(
        // swiftlint:disable:next identifier_name
        v: Int = FeedbackDuckContract.version,
        appId: String,
        reportId: String,
        installId: String,
        type: FeedbackType,
        title: String?,
        message: String,
        email: String?,
        dictated: Bool? = nil,
        screenshotData: Data? = nil,
        voiceNote: VoiceNote? = nil,
        diagnostics: FeedbackDiagnostics
    ) {
        self.v = v
        self.appId = appId
        self.reportId = reportId
        self.installId = installId
        self.type = type
        self.title = title
        self.message = message
        self.email = email
        self.dictated = dictated
        self.screenshotData = screenshotData
        self.voiceNote = voiceNote
        self.diagnostics = diagnostics
    }

    private enum CodingKeys: String, CodingKey {
        // swiftlint:disable:next identifier_name
        case v, appId, reportId, installId, type, title, message, email, dictated, diagnostics
    }

    /// Returns a copy with no contact address.
    func withoutEmail() -> FeedbackReport {
        var copy = self
        copy.email = nil
        return copy
    }

    /// Returns a copy stripped of private data when targeting a public repo.
    func forRepo(isPublicRepo: Bool) -> FeedbackReport {
        guard isPublicRepo else { return self }
        var copy = self
        copy.email = nil
        copy.dictated = nil
        copy.screenshotData = nil
        copy.voiceNote = nil
        return copy
    }

    var draftLabel: String {
        FeedbackDuckText.draftLabel(title: title, message: message)
    }
}

/// Validation failures. Each case maps to one localized hint in the app.
enum FeedbackDuckValidationError: Error, Equatable, Sendable {
    case appIdInvalid
    case messageEmpty
    case messageTooLong
    case titleTooLong
    case emailInvalid
    case diagnosticsTooLong
    case bodyTooLarge
    case screenshotTooLarge
    case audioTooLarge
    case audioTooLong
    case audioInvalid
}

extension FeedbackReport {
    // swiftlint:disable function_parameter_count
    /// Builds a report and checks every limit from contract v2.
    static func make(
        appId: String,
        type: FeedbackType,
        title: String?,
        message: String,
        email: String?,
        isPublicRepo: Bool = false,
        dictated: Bool = false,
        screenshotData: Data? = nil,
        voiceNote: VoiceNote? = nil,
        diagnostics: FeedbackDiagnostics,
        installId: String,
        reportId: String = UUID().uuidString.lowercased()
    ) throws -> FeedbackReport {
        // swiftlint:enable function_parameter_count
        guard isAppIdValid(appId) else { throw FeedbackDuckValidationError.appIdInvalid }
        let finalScreenshot = try validatedScreenshot(screenshotData, isPublicRepo: isPublicRepo)
        let finalVoice = try validatedVoiceNote(voiceNote, isPublicRepo: isPublicRepo)
        let finalMessage = FeedbackDuckText.trim(message)
        guard !finalMessage.isEmpty || finalVoice != nil else { throw FeedbackDuckValidationError.messageEmpty }
        guard FeedbackDuckText.length(of: finalMessage) <= FeedbackDuckContract.maximumMessageLength else {
            throw FeedbackDuckValidationError.messageTooLong
        }
        let trimmedTitle = title.map(FeedbackDuckText.trim)
        let finalTitle = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        if let finalTitle, FeedbackDuckText.length(of: finalTitle) > FeedbackDuckContract.maximumTitleLength {
            throw FeedbackDuckValidationError.titleTooLong
        }
        let finalEmail = try validatedEmail(email, isPublicRepo: isPublicRepo)
        guard isDiagnosticsValid(diagnostics) else { throw FeedbackDuckValidationError.diagnosticsTooLong }
        let finalDictated: Bool? = (!isPublicRepo && (dictated || finalVoice?.dictated == true)) ? true : nil
        let report = FeedbackReport(
            appId: appId,
            reportId: reportId,
            installId: installId,
            type: type,
            title: finalTitle,
            message: finalMessage,
            email: finalEmail,
            dictated: finalDictated,
            screenshotData: finalScreenshot,
            voiceNote: finalVoice,
            diagnostics: diagnostics
        )
        guard report.encodedSize() <= FeedbackDuckContract.maximumBodyBytes else {
            throw FeedbackDuckValidationError.bodyTooLarge
        }
        return report
    }

    private static func validatedEmail(_ email: String?, isPublicRepo: Bool) throws -> String? {
        guard !isPublicRepo else { return nil }
        let trimmed = email.map(FeedbackDuckText.trim)
        let candidate = (trimmed?.isEmpty == false) ? trimmed : nil
        if let candidate, !isEmailValid(candidate) {
            throw FeedbackDuckValidationError.emailInvalid
        }
        return candidate
    }

    private static func validatedScreenshot(_ data: Data?, isPublicRepo: Bool) throws -> Data? {
        guard !isPublicRepo, let data, !data.isEmpty else { return nil }
        guard data.count <= FeedbackDuckContract.maximumScreenshotBytes else {
            throw FeedbackDuckValidationError.screenshotTooLarge
        }
        return data
    }

    private static func validatedVoiceNote(_ voiceNote: VoiceNote?, isPublicRepo: Bool) throws -> VoiceNote? {
        guard !isPublicRepo, let voiceNote else { return nil }
        guard !voiceNote.m4aData.isEmpty, voiceNote.durationMs > 0 else {
            throw FeedbackDuckValidationError.audioInvalid
        }
        guard voiceNote.m4aData.count <= FeedbackDuckContract.maximumAudioBytes else {
            throw FeedbackDuckValidationError.audioTooLarge
        }
        guard voiceNote.durationMs <= FeedbackDuckContract.maximumAudioDurationMs else {
            throw FeedbackDuckValidationError.audioTooLong
        }
        return voiceNote
    }

    /// Encoded JSON body size in bytes.
    func textEncodedSize() -> Int {
        encodedSize()
    }

    /// Encoded JSON body size in bytes.
    func encodedSize() -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self).count) ?? 0
    }

    static func isAppIdValid(_ appId: String) -> Bool {
        guard !appId.isEmpty, FeedbackDuckText.length(of: appId) <= FeedbackDuckContract.maximumAppIdLength else {
            return false
        }
        return appId.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil
    }

    static func isEmailValid(_ email: String) -> Bool {
        guard FeedbackDuckText.length(of: email) <= FeedbackDuckContract.maximumEmailLength else { return false }
        let pattern = "^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return email.range(of: pattern, options: .regularExpression) != nil
    }

    static func isDiagnosticsValid(_ diagnostics: FeedbackDiagnostics) -> Bool {
        let limit = FeedbackDuckContract.maximumDiagnosticLength
        let values = [
            diagnostics.platform,
            diagnostics.osVersion,
            diagnostics.appVersion,
            // swiftlint:disable:next trailing_comma
            diagnostics.build,
        ]
        guard values.allSatisfy({ !$0.isEmpty && FeedbackDuckText.length(of: $0) <= limit }) else {
            return false
        }
        return !diagnostics.locale.isEmpty
            && FeedbackDuckText.length(of: diagnostics.locale) <= FeedbackDuckContract.maximumLocaleLength
    }
}

/// Result of one send attempt. The app maps each case to one localized message.
enum FeedbackDuckResult: Sendable, Equatable {
    /// 2xx. The draft is now safe to delete.
    case delivered(reportId: String, issueURL: String?)
    /// 400. `field` comes from `invalid:<field>` when the server sends it.
    case rejected(field: String?)
    /// 403. The app is unknown or disabled in `apps.json`.
    case disabled
    /// 413. The body is over 16 KB.
    case tooLarge
    /// 429, any 5xx, or a network error. Keep the draft and retry later.
    /// A missing `Retry-After` header becomes 60 seconds for 429, and nil for 5xx.
    case retry(retryAfter: TimeInterval?)
    /// Any other 4xx, or a status outside the contract. Keep the draft.
    case unexpected(status: Int)
    /// The report did not encode. This is a programming error.
    case encodingFailed

    /// True when a later attempt can succeed without edits.
    var isRetryable: Bool {
        switch self {
        case .retry:
            true
        case .delivered, .rejected, .disabled, .tooLarge, .unexpected, .encodingFailed:
            false
        }
    }

    /// True only after the server confirms the issue.
    var isDelivered: Bool {
        if case .delivered = self {
            return true
        }
        return false
    }
}
