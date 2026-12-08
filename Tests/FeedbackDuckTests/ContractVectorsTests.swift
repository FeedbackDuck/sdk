@testable import FeedbackDuck
import Foundation
import Testing

private struct VectorString: Decodable {
    let value: String

    private enum CodingKeys: String, CodingKey {
        case `repeat`
        case count
    }

    init(from decoder: any Decoder) throws {
        if let container = try? decoder.singleValueContainer(), let plain = try? container.decode(String.self) {
            value = plain
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let chunk = try container.decode(String.self, forKey: .repeat)
        let count = try container.decode(Int.self, forKey: .count)
        value = String(repeating: chunk, count: count)
    }
}

private struct VectorsFile: Decodable {
    let version: Int
    let fixed: FixedBlock
    let validation: [ValidationVector]
    let status: [StatusVector]
    let prefilledIssue: [PrefilledIssueVector]
    let draftLabel: [DraftLabelVector]
}

private struct PrefilledIssueLabels: Decodable {
    let field, value, osName, appVersion, language: String

    private enum CodingKeys: String, CodingKey {
        case field, value, appVersion, language
        case osName = "os"
    }
}

private struct PrefilledIssueValues: Decodable {
    let osName, appVersion, language: String

    private enum CodingKeys: String, CodingKey {
        case appVersion, language
        case osName = "os"
    }
}

private struct PrefilledIssueExpect: Decodable {
    let title, titleStartsWith, urlStartsWith, bodyStartsWith: String?
    let titleCodePoints, urlBytesUnder: Int?
}

private struct PrefilledIssueVector: Decodable {
    let name, slug, typeLabel: String
    let title: VectorString?
    let message: VectorString
    let labels: PrefilledIssueLabels
    let values: PrefilledIssueValues
    let expect: PrefilledIssueExpect
}

private struct FixedBlock: Decodable {
    let appId: String
    let installId: String
    let reportId: String
    let diagnostics: FeedbackDiagnostics
}

private struct ValidationVectorInput: Decodable {
    let type: FeedbackType
    let title: VectorString?
    let message: VectorString
    let email: VectorString?
    let dictated: Bool?
}

private enum ExpectValue<T: Decodable>: Decodable {
    case value(T)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else {
            self = try .value(container.decode(T.self))
        }
    }
}

private struct ValidationVectorExpect: Decodable {
    let isValid: Bool
    let message, title, email: ExpectValue<String>?
    let dictated: ExpectValue<Bool>?
    let error: ExpectValue<String>?

    private enum CodingKeys: String, CodingKey {
        case isValid = "ok"
        case message, title, email, dictated, error
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isValid = try container.decode(Bool.self, forKey: .isValid)
        message = try Self.decodeOptionalField(container: container, key: .message)
        title = try Self.decodeOptionalField(container: container, key: .title)
        email = try Self.decodeOptionalField(container: container, key: .email)
        dictated = try Self.decodeOptionalField(container: container, key: .dictated)
        error = try Self.decodeOptionalField(container: container, key: .error)
    }

    private static func decodeOptionalField<T: Decodable>(
        container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) throws -> ExpectValue<T>? {
        guard container.contains(key) else { return nil }
        if try container.decodeNil(forKey: key) {
            return .null
        }
        return try .value(container.decode(T.self, forKey: key))
    }
}

private struct ValidationVector: Decodable {
    let name: String
    let input: ValidationVectorInput
    let screenshotBytes: Int?
    let audioBytes: Int?
    let audioDurationMs: Int?
    let isPublicRepo: Bool
    let expect: ValidationVectorExpect
}

private struct StatusVectorExpect: Decodable {
    let kind: String
    let reportId, issueUrl, field: ExpectValue<String>?
    let retryAfter: ExpectValue<Double>?
    let status: ExpectValue<Int>?

    private enum CodingKeys: String, CodingKey {
        case kind, reportId, issueUrl, field, retryAfter, status
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        reportId = try Self.decodeOptionalField(container: container, key: .reportId)
        issueUrl = try Self.decodeOptionalField(container: container, key: .issueUrl)
        field = try Self.decodeOptionalField(container: container, key: .field)
        retryAfter = try Self.decodeOptionalField(container: container, key: .retryAfter)
        status = try Self.decodeOptionalField(container: container, key: .status)
    }

    private static func decodeOptionalField<T: Decodable>(
        container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) throws -> ExpectValue<T>? {
        guard container.contains(key) else { return nil }
        if try container.decodeNil(forKey: key) {
            return .null
        }
        return try .value(container.decode(T.self, forKey: key))
    }
}

private struct StatusVector: Decodable {
    let name: String
    let status: Int
    let retryAfter: String?
    let body: String
    let expect: StatusVectorExpect
}

private struct DraftLabelVector: Decodable {
    let name: String
    let title: VectorString?
    let message: VectorString
    let expect: VectorString
}

@Suite("Shared Contract Vectors")
struct ContractVectorsTests {
    private static func loadVectors() throws -> VectorsFile {
        let testDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let vectorsURL = testDir
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("contract", isDirectory: true)
            .appendingPathComponent("vectors.json", isDirectory: false)
        let data = try Data(contentsOf: vectorsURL)
        return try JSONDecoder().decode(VectorsFile.self, from: data)
    }

    @Test("Validation vectors match contract")
    func validationVectors() throws {
        let vectors = try Self.loadVectors()
        #expect(vectors.version == 3)
        #expect(!vectors.validation.isEmpty)

        for vector in vectors.validation {
            do {
                let screenshotData = vector.screenshotBytes.map { Data(repeating: 0xAB, count: $0) }
                let voiceNote = vector.audioBytes.map {
                    VoiceNote(
                        m4aData: Data(repeating: 0xCD, count: $0),
                        durationMs: vector.audioDurationMs ?? 1000,
                        dictated: vector.input.dictated ?? false
                    )
                }
                let report = try FeedbackReport.make(
                    appId: vectors.fixed.appId,
                    type: vector.input.type,
                    title: vector.input.title?.value,
                    message: vector.input.message.value,
                    email: vector.input.email?.value,
                    isPublicRepo: vector.isPublicRepo,
                    dictated: vector.input.dictated ?? false,
                    screenshotData: screenshotData,
                    voiceNote: voiceNote,
                    diagnostics: vectors.fixed.diagnostics,
                    installId: vectors.fixed.installId,
                    reportId: vectors.fixed.reportId
                )
                #expect(vector.expect.isValid, "Expected failure for vector \(vector.name)")
                Self.expectString(report.message, matches: vector.expect.message, label: "Msg", vector: vector.name)
                Self.expectString(report.title, matches: vector.expect.title, label: "Title", vector: vector.name)
                Self.expectString(report.email, matches: vector.expect.email, label: "Email", vector: vector.name)
                Self.expectValue(
                    report.dictated,
                    matches: vector.expect.dictated,
                    label: "Dictated",
                    vector: vector.name
                )
                if let expectedError = vector.expect.error, case let .value(name) = expectedError {
                    Issue.record("Expected error \(name) for vector \(vector.name)")
                }
            } catch let error as FeedbackDuckValidationError {
                #expect(!vector.expect.isValid, "Unexpected error \(error) for vector \(vector.name)")
                Self.expectString(
                    Self.errorName(error),
                    matches: vector.expect.error,
                    label: "Error",
                    vector: vector.name
                )
            }
        }
    }

    @Test("Status mapping vectors match contract")
    func statusVectors() throws {
        let vectors = try Self.loadVectors()
        #expect(!vectors.status.isEmpty)

        for vector in vectors.status {
            let result = FeedbackDuckClient.result(
                status: vector.status,
                retryAfter: vector.retryAfter,
                body: Data(vector.body.utf8),
                reportId: vectors.fixed.reportId
            )

            switch (vector.expect.kind, result) {
            case let ("delivered", .delivered(reportId, issueURL)):
                #expect(reportId == vectors.fixed.reportId, "ReportId mismatch for \(vector.name)")
                Self.expectString(reportId, matches: vector.expect.reportId, label: "ReportId", vector: vector.name)
                Self.expectString(issueURL, matches: vector.expect.issueUrl, label: "IssueUrl", vector: vector.name)
            case let ("rejected", .rejected(field)):
                Self.expectString(field, matches: vector.expect.field, label: "Field", vector: vector.name)
            case ("disabled", .disabled):
                break
            case ("tooLarge", .tooLarge):
                break
            case let ("retry", .retry(retryAfter)):
                Self.expectValue(retryAfter, matches: vector.expect.retryAfter, label: "Retry", vector: vector.name)
            case let ("unexpected", .unexpected(status)):
                Self.expectValue(status, matches: vector.expect.status, label: "Status", vector: vector.name)
            default:
                Issue.record("Status mismatch for \(vector.name): expected \(vector.expect.kind), got \(result)")
            }
        }
    }

    @Test("Prefilled issue vectors match contract")
    func prefilledIssueVectors() throws {
        let vectors = try Self.loadVectors()
        #expect(!vectors.prefilledIssue.isEmpty)

        for vector in vectors.prefilledIssue {
            let context = FeedbackDuckIssueContext(
                slug: vector.slug,
                typeLabel: vector.typeLabel,
                title: vector.title?.value,
                message: vector.message.value,
                fieldLabel: vector.labels.field,
                valueLabel: vector.labels.value,
                osLabel: vector.labels.osName,
                osValue: vector.values.osName,
                appVersionLabel: vector.labels.appVersion,
                appVersionValue: vector.values.appVersion,
                languageLabel: vector.labels.language,
                languageValue: vector.values.language
            )
            let title = FeedbackDuckIssueLink.title(for: context)
            if let expected = vector.expect.title {
                #expect(title == expected, "Title mismatch for \(vector.name)")
            }
            if let prefix = vector.expect.titleStartsWith {
                #expect(title.hasPrefix(prefix), "Title prefix mismatch for \(vector.name)")
            }
            if let codePoints = vector.expect.titleCodePoints {
                #expect(FeedbackDuckText.length(of: title) == codePoints, "Title length mismatch for \(vector.name)")
            }

            let body = FeedbackDuckIssueLink.body(
                for: context,
                messagePrefix: vector.message.value
            )
            if let prefix = vector.expect.bodyStartsWith {
                #expect(body.hasPrefix(prefix), "Body prefix mismatch for \(vector.name)")
            }

            let url = try #require(FeedbackDuckIssueLink.url(for: context), "Missing URL for \(vector.name)")
            if let prefix = vector.expect.urlStartsWith {
                #expect(url.hasPrefix(prefix), "URL prefix mismatch for \(vector.name)")
            }
            if let limit = vector.expect.urlBytesUnder {
                #expect(url.utf8.count < limit, "URL too long for \(vector.name): \(url.utf8.count)")
            }
            #expect(url.contains("&body="), "URL has no body for \(vector.name)")
        }
    }

    @Test("Percent encoding uses RFC 3986 and UTF-8")
    func percentEncoding() {
        #expect(FeedbackDuckIssueLink.percentEncode("a b/c?d=e&f") == "a%20b%2Fc%3Fd%3De%26f")
        #expect(FeedbackDuckIssueLink.percentEncode("café/🦆") == "caf%C3%A9%2F%F0%9F%A6%86")
    }

    @Test("Draft label vectors match contract")
    func draftLabelVectors() throws {
        let vectors = try Self.loadVectors()
        #expect(!vectors.draftLabel.isEmpty)

        for vector in vectors.draftLabel {
            let label = FeedbackDuckText.draftLabel(
                title: vector.title?.value,
                message: vector.message.value
            )
            #expect(label == vector.expect.value, "Draft label mismatch for \(vector.name)")
        }
    }

    private static func expectString(
        _ actual: String?,
        matches expected: ExpectValue<String>?,
        label: String,
        vector: String
    ) {
        expectValue(actual, matches: expected, label: label, vector: vector)
    }

    private static func expectValue<T: Equatable>(
        _ actual: T?,
        matches expected: ExpectValue<T>?,
        label: String,
        vector: String
    ) {
        guard let expected else { return }
        switch expected {
        case let .value(value):
            #expect(actual == value, "\(label) mismatch for \(vector)")
        case .null:
            #expect(actual == nil, "\(label) expected nil for \(vector)")
        }
    }

    private static let errorNames: [FeedbackDuckValidationError: String] = [
        .appIdInvalid: "appIdInvalid",
        .messageEmpty: "messageEmpty",
        .messageTooLong: "messageTooLong",
        .titleTooLong: "titleTooLong",
        .emailInvalid: "emailInvalid",
        .diagnosticsTooLong: "diagnosticsTooLong",
        .bodyTooLarge: "bodyTooLarge",
        .screenshotTooLarge: "screenshotTooLarge",
        .audioTooLarge: "audioTooLarge",
        .audioTooLong: "audioTooLong",
        .audioInvalid: "audioInvalid",
        // swiftlint:disable:next trailing_comma
        .videoTooLarge: "videoTooLarge", .videoInvalid: "videoInvalid",
    ]

    private static func errorName(_ error: FeedbackDuckValidationError) -> String {
        errorNames[error] ?? ""
    }
}
