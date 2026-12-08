import Foundation

// Wire contract for `POST /v2/uploads` (Worker v4) and the media IDs that
// `POST /v2/feedback` takes back.

/// One file in the uploads request. The server signs `size` and `type` into the URL.
struct FeedbackUploadFile: Codable, Sendable, Equatable {
    let kind: FeedbackMediaKind
    let size: Int
    let type: String

    init(kind: FeedbackMediaKind, size: Int) {
        self.kind = kind
        self.size = size
        type = kind.contentType
    }
}

/// Request body for `POST /v2/uploads`. The server rejects unknown keys.
struct FeedbackUploadsRequest: Codable, Sendable, Equatable {
    // swiftlint:disable:next identifier_name
    let v: Int
    let appId: String
    let reportId: String
    let installId: String
    let files: [FeedbackUploadFile]

    init(appId: String, reportId: String, installId: String, files: [FeedbackUploadFile]) {
        v = FeedbackDuckContract.version
        self.appId = appId
        self.reportId = reportId
        self.installId = installId
        self.files = files
    }
}

/// One write-once presigned PUT URL from `POST /v2/uploads`.
struct FeedbackUploadTarget: Sendable, Equatable {
    let kind: FeedbackMediaKind
    let id: String
    let url: URL
    let method: String
    let headers: [String: String]
    let expiresAt: Date

    /// True when the URL is usable: `https` only, and `PUT` only.
    var isUsable: Bool {
        method.uppercased() == "PUT" && url.scheme?.lowercased() == "https"
    }
}

extension FeedbackUploadTarget: Decodable {
    private enum CodingKeys: String, CodingKey {
        case kind, id, url, method, headers, expiresAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(FeedbackMediaKind.self, forKey: .kind)
        id = try container.decode(String.self, forKey: .id)
        let urlText = try container.decode(String.self, forKey: .url)
        guard let parsed = URL(string: urlText) else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: container, debugDescription: "Bad URL")
        }
        url = parsed
        method = try container.decode(String.self, forKey: .method)
        headers = try container.decode([String: String].self, forKey: .headers)
        let expiresText = try container.decode(String.self, forKey: .expiresAt)
        guard let date = FeedbackDuckUploadDate.parse(expiresText) else {
            throw DecodingError.dataCorruptedError(
                forKey: .expiresAt,
                in: container,
                debugDescription: "Bad ISO 8601 date"
            )
        }
        expiresAt = date
    }
}

/// Decodes the `201` body of `POST /v2/uploads`.
struct FeedbackUploadsResponse: Decodable, Sendable, Equatable {
    let uploads: [FeedbackUploadTarget]
}

/// ISO 8601 parsing for `expiresAt`. The server sends milliseconds.
enum FeedbackDuckUploadDate {
    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

/// Remembers uploaded media IDs per report so a later send skips the uploads.
/// Memory only, never on disk. One entry per `reportId`.
actor FeedbackDuckUploadCache {
    struct Entry: Sendable, Equatable {
        let ids: FeedbackMediaIDs
        let expiresAt: Date
    }

    /// The presigned URLs stop working after `expiresAt`. The IDs stay valid for
    /// months, but the SDK drops the entry 75 minutes after the URLs expire to
    /// keep memory small.
    static let retention: TimeInterval = 75 * 60

    static let shared = FeedbackDuckUploadCache()

    private var entries: [String: Entry] = [:]

    /// The entry of `reportId`, or nil when it is absent or past its retention.
    func entry(for reportId: String, now: Date) -> Entry? {
        guard let entry = entries[reportId] else { return nil }
        guard now < entry.expiresAt.addingTimeInterval(Self.retention) else {
            entries[reportId] = nil
            return nil
        }
        return entry
    }

    func store(_ entry: Entry, for reportId: String) {
        entries[reportId] = entry
    }

    func remove(reportId: String) {
        entries[reportId] = nil
    }

    /// Test hook: number of live entries.
    func count() -> Int {
        entries.count
    }
}
