// swiftlint:disable file_length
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
    static let maximumVideoBytes = 4_194_304
    static let maximumVideoDurationMs = 30000
    static let defaultRetryAfter: TimeInterval = 60
    static let defaultTimeout: TimeInterval = 8
    static let mediaUploadTimeout: TimeInterval = 30
    static let videoUploadTimeout: TimeInterval = 120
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

/// One screen recording attached to a report.
/// The client uploads the file straight to R2, so the clip stays on disk until then.
struct VideoClip: Sendable, Equatable {
    let fileURL: URL
    let durationMs: Int
    let sizeBytes: Int
    let hasAudio: Bool

    init(fileURL: URL, durationMs: Int, sizeBytes: Int, hasAudio: Bool = false) {
        self.fileURL = fileURL
        self.durationMs = durationMs
        self.sizeBytes = sizeBytes
        self.hasAudio = hasAudio
    }
}

/// One media kind of the upload contract.
enum FeedbackMediaKind: String, Codable, Sendable, CaseIterable {
    case screenshot
    case audio
    case video

    /// Exact content type that `/v2/uploads` signs and R2 stores.
    var contentType: String {
        switch self {
        case .screenshot: "image/jpeg"
        case .audio: "audio/mp4"
        case .video: "video/mp4"
        }
    }

    /// Cap for this kind. Upload works per kind, not against the JSON body cap.
    var maximumBytes: Int {
        switch self {
        case .screenshot: FeedbackDuckContract.maximumScreenshotBytes
        case .audio: FeedbackDuckContract.maximumAudioBytes
        case .video: FeedbackDuckContract.maximumVideoBytes
        }
    }

    /// PUT timeout for this kind.
    var uploadTimeout: TimeInterval {
        switch self {
        case .screenshot, .audio: FeedbackDuckContract.mediaUploadTimeout
        case .video: FeedbackDuckContract.videoUploadTimeout
        }
    }
}

/// Uploaded media IDs of one report, as `POST /v2/feedback` takes them in `media`.
struct FeedbackMediaIDs: Codable, Sendable, Equatable {
    var screenshot: String?
    var audio: String?
    var video: String?

    init(screenshot: String? = nil, audio: String? = nil, video: String? = nil) {
        self.screenshot = screenshot
        self.audio = audio
        self.video = video
    }

    var isEmpty: Bool {
        screenshot == nil && audio == nil && video == nil
    }

    subscript(kind: FeedbackMediaKind) -> String? {
        get {
            switch kind {
            case .screenshot: screenshot
            case .audio: audio
            case .video: video
            }
        }
        set {
            switch kind {
            case .screenshot: screenshot = newValue
            case .audio: audio = newValue
            case .video: video = newValue
            }
        }
    }
}

/// One feedback report. Wire JSON excludes `screenshotData`, `voiceNote`, and `videoClip`.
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
    var videoClip: VideoClip?
    /// Uploaded media IDs. The client sets this just before it encodes the report.
    var media: FeedbackMediaIDs?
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
        videoClip: VideoClip? = nil,
        media: FeedbackMediaIDs? = nil,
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
        self.videoClip = videoClip
        self.media = media
        self.diagnostics = diagnostics
    }

    private enum CodingKeys: String, CodingKey {
        // swiftlint:disable:next identifier_name
        case v, appId, reportId, installId, type, title, message, email, dictated, media, diagnostics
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
        copy.videoClip = nil
        copy.media = nil
        return copy
    }

    var draftLabel: String {
        let text = FeedbackDuckText.draftLabel(title: title, message: message)
        guard text.isEmpty else { return text }
        // Media-only reports get a readable label. The voice note wins when both exist,
        // the same rule the Worker uses for the issue title.
        if let voiceNote {
            return "Voice note (\(FeedbackDuckVideoRules.clock(durationMs: voiceNote.durationMs)))"
        }
        if let videoClip {
            return FeedbackDuckVideoRules.mediaLabel(durationMs: videoClip.durationMs)
        }
        return text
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
    case videoTooLarge
    case videoInvalid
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
        videoClip: VideoClip? = nil,
        diagnostics: FeedbackDiagnostics,
        installId: String,
        reportId: String = UUID().uuidString.lowercased()
    ) throws -> FeedbackReport {
        // swiftlint:enable function_parameter_count
        guard isAppIdValid(appId) else { throw FeedbackDuckValidationError.appIdInvalid }
        let finalScreenshot = try validatedScreenshot(screenshotData, isPublicRepo: isPublicRepo)
        let finalVoice = try validatedVoiceNote(voiceNote, isPublicRepo: isPublicRepo)
        let finalVideo = try validatedVideoClip(videoClip, isPublicRepo: isPublicRepo)
        let finalMessage = FeedbackDuckText.trim(message)
        guard !finalMessage.isEmpty || finalVoice != nil || finalVideo != nil else {
            throw FeedbackDuckValidationError.messageEmpty
        }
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
            videoClip: finalVideo,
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

    private static func validatedVideoClip(_ videoClip: VideoClip?, isPublicRepo: Bool) throws -> VideoClip? {
        guard !isPublicRepo, let videoClip else { return nil }
        guard videoClip.sizeBytes > 0, videoClip.sizeBytes <= FeedbackDuckContract.maximumVideoBytes else {
            throw FeedbackDuckValidationError.videoTooLarge
        }
        guard videoClip.durationMs > 0, videoClip.durationMs <= FeedbackDuckContract.maximumVideoDurationMs else {
            throw FeedbackDuckValidationError.videoInvalid
        }
        return videoClip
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
    /// `POST /v2/uploads` answered 503 `uploads_not_configured`.
    /// The app has no R2 credentials. Media can never upload until the owner fixes it.
    case mediaUnavailable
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
        case .delivered, .rejected, .disabled, .tooLarge, .mediaUnavailable, .unexpected, .encodingFailed:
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
