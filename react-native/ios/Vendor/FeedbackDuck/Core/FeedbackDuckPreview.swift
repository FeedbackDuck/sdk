import Foundation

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
            let data = try? encoder.encode(report),
            let json = try? JSONSerialization.jsonObject(with: data),
            var object = json as? [String: Any]
        else {
            return ""
        }
        object.removeValue(forKey: "installId")
        object.removeValue(forKey: "reportId")
        guard
            let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
            let text = String(data: pretty, encoding: .utf8)
        else {
            return ""
        }
        return text
    }
}
