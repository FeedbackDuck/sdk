import Foundation

/// Pure builder for the "Post with my GitHub account" link. It matches the Worker title rule.
struct FeedbackDuckIssueContext: Sendable, Equatable {
    let slug: String
    let typeLabel: String
    let title: String?
    let message: String
    let fieldLabel: String
    let valueLabel: String
    let osLabel: String
    let osValue: String
    let appVersionLabel: String
    let appVersionValue: String
    let languageLabel: String
    let languageValue: String
}

enum FeedbackDuckIssueLink {
    static let defaultMaxURLBytes = 8000
    static let maxTitleLineLength = 80

    /// The Worker title rule: the user title, else "<type label>: <first line, max 80 chars>".
    static func title(for context: FeedbackDuckIssueContext) -> String {
        if let title = context.title.map(FeedbackDuckText.trim), !title.isEmpty {
            return title
        }
        let firstLine = context.message
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? ""
        let cleanLine = FeedbackDuckText.trim(firstLine)
        let shortLine = FeedbackDuckText.prefixCodePoints(of: cleanLine, limit: maxTitleLineLength)
        return "\(context.typeLabel): \(shortLine)"
    }

    /// The prefilled body: the message, then a diagnostics table.
    static func body(for context: FeedbackDuckIssueContext, messagePrefix: String) -> String {
        let message = FeedbackDuckText.trim(messagePrefix)
        let table = [
            "| \(escapeCell(context.fieldLabel)) | \(escapeCell(context.valueLabel)) |",
            "| --- | --- |",
            "| \(escapeCell(context.osLabel)) | \(escapeCell(context.osValue)) |",
            "| \(escapeCell(context.appVersionLabel)) | \(escapeCell(context.appVersionValue)) |",
            // swiftlint:disable:next trailing_comma
            "| \(escapeCell(context.languageLabel)) | \(escapeCell(context.languageValue)) |",
        ].joined(separator: "\n")
        if message.isEmpty {
            return table
        }
        return "\(message)\n\n\(table)"
    }

    /// Builds the URL and trims the body so the full URL stays under `maxURLBytes`.
    static func url(
        for context: FeedbackDuckIssueContext,
        maxURLBytes: Int = defaultMaxURLBytes
    ) -> String? {
        guard isValidSlug(context.slug) else { return nil }
        let title = title(for: context)
        let message = FeedbackDuckText.trim(context.message)
        let basePrefix = "https://github.com/\(context.slug)/issues/new?title="

        func build(title: String, messagePrefix: String) -> String {
            let encodedTitle = percentEncode(title)
            let encodedBody = percentEncode(body(for: context, messagePrefix: messagePrefix))
            return "\(basePrefix)\(encodedTitle)&body=\(encodedBody)"
        }

        func fits(title: String, messagePrefix: String) -> Bool {
            build(title: title, messagePrefix: messagePrefix).utf8.count < maxURLBytes
        }

        let messageLength = FeedbackDuckText.length(of: message)
        var low = 0
        var high = messageLength
        var bestMessage = ""
        while low <= high {
            let mid = (low + high) / 2
            let candidate = FeedbackDuckText.prefixCodePoints(of: message, limit: mid)
            if fits(title: title, messagePrefix: candidate) {
                bestMessage = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        if fits(title: title, messagePrefix: bestMessage) {
            return build(title: title, messagePrefix: bestMessage)
        }

        // The diagnostics table alone is too long for this title. Shorten the title.
        var shortTitle = title
        while !shortTitle.isEmpty {
            let shorterLimit = FeedbackDuckText.length(of: shortTitle) - 1
            shortTitle = FeedbackDuckText.prefixCodePoints(of: shortTitle, limit: shorterLimit)
            if fits(title: shortTitle, messagePrefix: "") {
                return build(title: shortTitle, messagePrefix: "")
            }
        }
        return nil
    }

    /// True when the slug is exactly `owner/name` with safe ASCII characters and no dot segments.
    static func isValidSlug(_ slug: String) -> Bool {
        let parts = slug.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.utf8.allSatisfy(isSlugByte)
        }
    }

    /// True only for a plain https URL on the exact host `github.com`.
    static func isTrustedGitHubURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
    }

    private static func isSlugByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x41 ... 0x5A, 0x61 ... 0x7A, 0x30 ... 0x39, 0x2D, 0x2E, 0x5F:
            true
        default:
            false
        }
    }

    /// RFC 3986 percent encoding with UTF-8 bytes. A space becomes `%20`.
    static func percentEncode(_ text: String) -> String {
        var result = ""
        for byte in text.utf8 {
            switch byte {
            case 0x41 ... 0x5A, 0x61 ... 0x7A, 0x30 ... 0x39, 0x2D, 0x2E, 0x5F, 0x7E:
                result.append(Character(UnicodeScalar(byte)))
            default:
                result.append("%")
                result.append(String(format: "%02X", byte))
            }
        }
        return result
    }

    private static func escapeCell(_ value: String) -> String {
        FeedbackDuckText.trim(value)
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
