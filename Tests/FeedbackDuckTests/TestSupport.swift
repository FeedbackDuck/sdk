@testable import FeedbackDuck
import Foundation

struct MultipartPart: Equatable {
    let name: String
    let filename: String?
    let contentType: String
    let data: Data
}

enum TestSupportError: Error {
    case invalidMultipart(String)
}

/// Shared constants and test helpers. Tests never call a real network.
enum TestSupport {
    /// A neutral https base URL for configs and clients. It never resolves in tests.
    static let endpoint = URL(string: "https://feedback.example.com")!

    static func parseMultipart(contentType: String?, body: Data?) throws -> [MultipartPart] {
        guard
            let contentType,
            let body,
            let range = contentType.range(of: "multipart/form-data; boundary=")
        else {
            throw TestSupportError.invalidMultipart("Missing multipart content-type or body")
        }
        let boundary = String(contentType[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        let boundaryPrefix = Data("--\(boundary)\r\n".utf8)
        let closingMarker = Data("--\(boundary)--\r\n".utf8)
        let headerSeparator = Data("\r\n\r\n".utf8)
        let crlf = Data("\r\n".utf8)

        var cursor = body.startIndex
        var parts: [MultipartPart] = []

        while cursor < body.endIndex {
            if body[cursor...].starts(with: closingMarker) {
                let afterClose = body.index(cursor, offsetBy: closingMarker.count)
                if afterClose == body.endIndex {
                    return parts
                }
                throw TestSupportError.invalidMultipart("Trailing bytes after closing boundary")
            }
            guard body[cursor...].starts(with: boundaryPrefix) else {
                throw TestSupportError.invalidMultipart("Expected boundary marker at offset \(cursor)")
            }
            cursor = body.index(cursor, offsetBy: boundaryPrefix.count)
            guard let headerEnd = body.range(of: headerSeparator, in: cursor ..< body.endIndex),
                  let headerText = String(bytes: body[cursor ..< headerEnd.lowerBound], encoding: .utf8)
            else {
                throw TestSupportError.invalidMultipart("Missing header separator")
            }
            let dataStart = headerEnd.upperBound
            let nextBoundary = body.range(of: Data("\r\n--\(boundary)".utf8), in: dataStart ..< body.endIndex)
            guard let nextBoundary else {
                throw TestSupportError.invalidMultipart("Missing part terminator")
            }
            let partData = Data(body[dataStart ..< nextBoundary.lowerBound])
            cursor = nextBoundary.lowerBound + crlf.count
            try parts.append(parseHeaders(headerText, data: partData))
        }
        throw TestSupportError.invalidMultipart("Missing closing boundary")
    }

    static func decodeReportPart(contentType: String?, body: Data?) throws -> FeedbackReport {
        let parts = try parseMultipart(contentType: contentType, body: body)
        guard let reportPart = parts.first(where: { $0.name == "report" }) else {
            throw TestSupportError.invalidMultipart("Missing report part")
        }
        return try JSONDecoder().decode(FeedbackReport.self, from: reportPart.data)
    }

    private static func parseHeaders(_ headerText: String, data: Data) throws -> MultipartPart {
        var name: String?
        var filename: String?
        var partType: String?
        for line in headerText.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-disposition:") {
                name = extractQuotedParam("name", in: line)
                filename = extractQuotedParam("filename", in: line)
            } else if line.lowercased().hasPrefix("content-type:") {
                partType = String(line.dropFirst("content-type:".count)).trimmingCharacters(in: .whitespaces)
            }
        }
        guard let name, let partType else {
            throw TestSupportError.invalidMultipart("Incomplete part headers: \(headerText)")
        }
        return MultipartPart(name: name, filename: filename, contentType: partType, data: data)
    }

    private static func extractQuotedParam(_ param: String, in header: String) -> String? {
        let token = "\(param)=\""
        guard
            let start = header.range(of: token)?.upperBound,
            let end = header[start...].firstIndex(of: "\"")
        else { return nil }
        return String(header[start ..< end])
    }
}
