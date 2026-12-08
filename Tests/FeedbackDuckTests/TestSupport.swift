@testable import FeedbackDuck
import Foundation

enum TestSupportError: Error {
    case invalidBody(String)
}

/// Shared constants and test helpers. Tests never call a real network.
enum TestSupport {
    /// A neutral https base URL for configs and clients. It never resolves in tests.
    static let endpoint = URL(string: "https://feedback.example.com")!

    /// A far-future `expiresAt` for presigned upload URLs.
    static let uploadExpiry = "2999-01-01T00:00:00.000Z"

    /// Decodes a JSON request body into a dictionary.
    static func json(_ body: Data?) throws -> [String: Any] {
        guard let body, let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw TestSupportError.invalidBody("Missing or non-object JSON body")
        }
        return object
    }

    /// Decodes the `POST /v2/feedback` body into a report.
    static func decodeReport(_ body: Data?) throws -> FeedbackReport {
        guard let body else {
            throw TestSupportError.invalidBody("Missing report body")
        }
        return try JSONDecoder().decode(FeedbackReport.self, from: body)
    }

    /// The `media` object of a report body, or nil when the key is absent.
    static func media(in json: [String: Any]) -> [String: String]? {
        json["media"] as? [String: String]
    }

    /// A 32-character hex ID for one media kind.
    static func uploadID(_ kind: String) -> String {
        String(repeating: String(kind.prefix(1)), count: 32)
    }

    /// A presigned upload URL on the R2 host, not on the Worker host.
    static func uploadURL(_ kind: String) -> String {
        "https://account.r2.cloudflarestorage.com/" + uploadPath(kind)
    }

    /// The exact content type of one media kind.
    static func uploadContentType(_ kind: String) -> String {
        switch kind {
        case "screenshot": "image/jpeg"
        case "audio": "audio/mp4"
        default: "video/mp4"
        }
    }

    private static func uploadPath(_ kind: String) -> String {
        switch kind {
        case "screenshot": "shots/s.jpg"
        case "audio": "voice/a.m4a"
        default: "video/v.mp4"
        }
    }

    /// Builds a `201` body for `POST /v2/uploads`, one entry per kind, in the given order.
    static func uploadsBody(_ kinds: [String], suffix: String = "") -> String {
        let uploads: [[String: Any]] = kinds.map { kind in
            var entry: [String: Any] = ["kind": kind, "id": uploadID(kind)]
            entry["url"] = uploadURL(kind) + suffix
            entry["method"] = "PUT"
            let headers = ["content-type": uploadContentType(kind), "x-amz-signature": "abc"]
            entry["headers"] = headers
            entry["expiresAt"] = uploadExpiry
            return entry
        }
        let root: [String: Any] = ["ok": true, "uploads": uploads]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else {
            return "{}"
        }
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }
}
