import Foundation

// Wire contract for `POST /v1/feedback` (contract v1).
// Frozen values. Do not add fields: the server rejects unknown keys.

/// Contract constants shared by the client, the draft store, and the tests.
enum FeedbackDuckContract {
    static let version = 1
    static let maximumAppIdLength = 64
    static let maximumMessageLength = 5000
    static let maximumTitleLength = 120
    static let maximumEmailLength = 254
    static let maximumDiagnosticLength = 32
    static let maximumLocaleLength = 35
    static let maximumBodyBytes = 16 * 1024
    static let maximumScreenshotBytes = 460_800
    static let maximumScreenshotSidePx = 2048
    static let defaultRetryAfter: TimeInterval = 60
    static let defaultTimeout: TimeInterval = 8
    static let screenshotTimeout: TimeInterval = 30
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

/// One feedback report. Property names match the wire keys exactly.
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
    var screenshot: String?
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
        screenshot: String? = nil,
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
        self.screenshot = screenshot
        self.diagnostics = diagnostics
    }

    private enum CodingKeys: String, CodingKey {
        // swiftlint:disable:next identifier_name
        case v
        case appId
        case reportId
        case installId
        case type
        case title
        case message
        case email
        case screenshot
        case diagnostics
    }

    /// Returns a copy with no contact address. Call this when the target repo is public.
    func withoutEmail() -> FeedbackReport {
        var copy = self
        copy.email = nil
        return copy
    }

    /// Returns a copy with no screenshot. Used for public repos and the 16 KB text body cap.
    func withoutScreenshot() -> FeedbackReport {
        var copy = self
        copy.screenshot = nil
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
}

extension FeedbackReport {
    // swiftlint:disable function_parameter_count
    /// Builds a report and checks every limit from contract v1.
    /// The server trims the message first, so this builder trims too.
    static func make(
        appId: String,
        type: FeedbackType,
        title: String?,
        message: String,
        email: String?,
        isPublicRepo: Bool = false,
        screenshotData: Data? = nil,
        diagnostics: FeedbackDiagnostics,
        installId: String,
        reportId: String = UUID().uuidString.lowercased()
    ) throws -> FeedbackReport {
        // swiftlint:enable function_parameter_count
        guard isAppIdValid(appId) else { throw FeedbackDuckValidationError.appIdInvalid }

        let finalMessage = FeedbackDuckText.trim(message)
        guard !finalMessage.isEmpty else { throw FeedbackDuckValidationError.messageEmpty }
        guard FeedbackDuckText.length(of: finalMessage) <= FeedbackDuckContract.maximumMessageLength else {
            throw FeedbackDuckValidationError.messageTooLong
        }

        let trimmedTitle = title.map(FeedbackDuckText.trim)
        let finalTitle = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        if let finalTitle, FeedbackDuckText.length(of: finalTitle) > FeedbackDuckContract.maximumTitleLength {
            throw FeedbackDuckValidationError.titleTooLong
        }

        let finalEmail: String?
        let finalScreenshot: String?
        if isPublicRepo {
            finalEmail = nil
            finalScreenshot = nil
        } else {
            let trimmedEmail = email.map(FeedbackDuckText.trim)
            let candidate = (trimmedEmail?.isEmpty == false) ? trimmedEmail : nil
            if let candidate, !isEmailValid(candidate) {
                throw FeedbackDuckValidationError.emailInvalid
            }
            finalEmail = candidate

            if let screenshotData, !screenshotData.isEmpty {
                guard screenshotData.count <= FeedbackDuckContract.maximumScreenshotBytes else {
                    throw FeedbackDuckValidationError.screenshotTooLarge
                }
                finalScreenshot = screenshotData.base64EncodedString()
            } else {
                finalScreenshot = nil
            }
        }

        guard isDiagnosticsValid(diagnostics) else { throw FeedbackDuckValidationError.diagnosticsTooLong }

        let report = FeedbackReport(
            appId: appId,
            reportId: reportId,
            installId: installId,
            type: type,
            title: finalTitle,
            message: finalMessage,
            email: finalEmail,
            screenshot: finalScreenshot,
            diagnostics: diagnostics
        )
        guard report.textEncodedSize() <= FeedbackDuckContract.maximumBodyBytes else {
            throw FeedbackDuckValidationError.bodyTooLarge
        }
        return report
    }

    /// Encoded JSON body size in bytes without the optional screenshot key.
    /// The server enforces the 16 KB cap on the text body alone.
    func textEncodedSize() -> Int {
        screenshot == nil ? encodedSize() : withoutScreenshot().encodedSize()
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

/// One field of the preview list.
enum FeedbackDuckPreviewField: String, Sendable, CaseIterable {
    case type
    case title
    case message
    case email
    case platform
    case osVersion
    case appVersion
    case build
    case locale
}

struct FeedbackDuckPreviewRow: Sendable, Equatable {
    let field: FeedbackDuckPreviewField
    let value: String
}

/// Data for the preview screen. The preview never shows `installId`.
struct FeedbackDuckPreview: Sendable, Equatable {
    let rows: [FeedbackDuckPreviewRow]
    /// The exact body with `installId` and `reportId` removed.
    let exactJSON: String
}

extension FeedbackReport {
    /// Builds the preview rows and the exact payload text.
    /// The app hides the email row when `isPublicRepo` is true.
    func preview(isPublicRepo: Bool) -> FeedbackDuckPreview {
        var rows: [FeedbackDuckPreviewRow] = [
            // swiftlint:disable:next trailing_comma
            FeedbackDuckPreviewRow(field: .type, value: type.rawValue),
        ]
        if let title {
            rows.append(FeedbackDuckPreviewRow(field: .title, value: title))
        }
        rows.append(FeedbackDuckPreviewRow(field: .message, value: message))
        if let email, !isPublicRepo {
            rows.append(FeedbackDuckPreviewRow(field: .email, value: email))
        }
        rows.append(contentsOf: [
            FeedbackDuckPreviewRow(field: .platform, value: diagnostics.platform),
            FeedbackDuckPreviewRow(field: .osVersion, value: diagnostics.osVersion),
            FeedbackDuckPreviewRow(field: .appVersion, value: diagnostics.appVersion),
            FeedbackDuckPreviewRow(field: .build, value: diagnostics.build),
            // swiftlint:disable:next trailing_comma
            FeedbackDuckPreviewRow(field: .locale, value: diagnostics.locale),
        ])
        return FeedbackDuckPreview(rows: rows, exactJSON: Self.exactJSON(for: self))
    }

    static func exactJSON(for report: FeedbackReport) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard
            let data = try? encoder.encode(report.withoutScreenshot()),
            let json = try? JSONSerialization.jsonObject(with: data),
            var object = json as? [String: Any]
        else {
            return ""
        }
        object.removeValue(forKey: "installId")
        object.removeValue(forKey: "reportId")
        object.removeValue(forKey: "screenshot")
        guard
            let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
            let text = String(data: pretty, encoding: .utf8)
        else {
            return ""
        }
        return text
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
