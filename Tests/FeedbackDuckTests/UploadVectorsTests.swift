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

private struct UploadVectorsFile: Decodable {
    let fixed: UploadFixedBlock
    let uploads: UploadBlock
}

private struct UploadFixedBlock: Decodable {
    let appId: String
    let installId: String
    let reportId: String
    let diagnostics: FeedbackDiagnostics
}

private struct UploadInput: Decodable {
    let type: FeedbackType
    let title: VectorString?
    let message: VectorString
    let email: VectorString?
    let dictated: Bool?
}

private struct UploadFileExpect: Decodable {
    let kind: String
    let size: Int
    let type: String
}

private struct UploadRequestExpect: Decodable {
    let files: [UploadFileExpect]
    let path: String
    let contentType: String
    let hasMedia: Bool
}

private struct UploadRequestVector: Decodable {
    let name: String
    let input: UploadInput
    let screenshotBytes: Int?
    let audioBytes: Int?
    let audioDurationMs: Int?
    let videoBytes: Int?
    let videoDurationMs: Int?
    let isPublicRepo: Bool
    let expect: UploadRequestExpect
}

private struct UploadStatusExpect: Decodable {
    let kind: String
    let kinds: [String]?
    let field: String?
    let retryAfter: Double?
    let status: Int?
}

private struct UploadStatusVector: Decodable {
    let name: String
    let request: String
    let status: Int
    let retryAfter: String?
    let kinds: [String]?
    let body: String?
    let expect: UploadStatusExpect
}

private struct UploadReportExpect: Decodable {
    let kind: String
    let media: String?
    let field: String?
}

private struct UploadReportVector: Decodable {
    let name: String
    let status: Int
    let body: String
    let expect: UploadReportExpect
}

private struct UploadBlock: Decodable {
    let requests: [UploadRequestVector]
    let status: [UploadStatusVector]
    let report: [UploadReportVector]
}

@Suite("Shared Upload Contract Vectors", .serialized)
struct UploadVectorsTests {
    private static func loadVectors() throws -> UploadVectorsFile {
        let testDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let vectorsURL = testDir
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("contract", isDirectory: true)
            .appendingPathComponent("vectors.json", isDirectory: false)
        let data = try Data(contentsOf: vectorsURL)
        return try JSONDecoder().decode(UploadVectorsFile.self, from: data)
    }

    @Test("Upload request vectors match contract")
    func uploadRequestVectors() async throws {
        let file = try Self.loadVectors()
        #expect(!file.uploads.requests.isEmpty)

        for vector in file.uploads.requests {
            let built = try Self.buildReport(vector, fixed: file.fixed)
            defer {
                if let videoFile = built.videoFile {
                    try? FileManager.default.removeItem(at: videoFile)
                }
            }

            let kinds = vector.expect.files.map(\.kind)
            let transport = ScriptedTransport(
                uploads: [.http(status: 201, body: TestSupport.uploadsBody(kinds))],
                reports: [.http(status: 201, body: "{}")],
                defaultPut: .http(status: 200)
            )
            let result = await UploadFixtures.client(transport).send(built.report)
            #expect(result.isDelivered, "Expected delivery for \(vector.name): \(result)")
            try Self.verify(transport, vector: vector)
        }
    }

    /// Builds the report and keeps the temporary video file for cleanup.
    private static func buildReport(
        _ vector: UploadRequestVector,
        fixed: UploadFixedBlock
    ) throws -> (report: FeedbackReport, videoFile: URL?) {
        let screenshot = vector.screenshotBytes.map { Data(repeating: 0xAB, count: $0) }
        let voice = vector.audioBytes.map {
            VoiceNote(
                m4aData: Data(repeating: 0xCD, count: $0),
                durationMs: vector.audioDurationMs ?? 1000,
                dictated: vector.input.dictated ?? false
            )
        }
        var videoFile: URL?
        let video: VideoClip? = try vector.videoBytes.map { bytes in
            let url = try UploadFixtures.makeVideoFile(bytes: bytes)
            videoFile = url
            return VideoClip(fileURL: url, durationMs: vector.videoDurationMs ?? 4000, sizeBytes: bytes)
        }
        let report = try FeedbackReport.make(
            appId: fixed.appId,
            type: vector.input.type,
            title: vector.input.title?.value,
            message: vector.input.message.value,
            email: vector.input.email?.value,
            isPublicRepo: vector.isPublicRepo,
            dictated: vector.input.dictated ?? false,
            screenshotData: screenshot,
            voiceNote: voice,
            videoClip: video,
            diagnostics: fixed.diagnostics,
            installId: fixed.installId,
            reportId: fixed.reportId
        )
        return (report, videoFile)
    }

    /// Compares the recorded uploads call and report post to one vector.
    private static func verify(_ transport: ScriptedTransport, vector: UploadRequestVector) throws {
        let uploadsRequests = transport.requests(path: "/v2/uploads")
        let reportPosts = transport.requests(path: vector.expect.path)
        #expect(reportPosts.count == 1, "Report post count for \(vector.name)")

        if vector.expect.files.isEmpty {
            #expect(uploadsRequests.isEmpty, "Unexpected uploads call for \(vector.name)")
        } else {
            #expect(uploadsRequests.count == 1, "Uploads count for \(vector.name)")
            let json = try TestSupport.json(uploadsRequests.first?.body)
            let files = try #require(json["files"] as? [[String: Any]], "Files for \(vector.name)")
            #expect(files.count == vector.expect.files.count, "File count for \(vector.name)")
            for (actual, expected) in zip(files, vector.expect.files) {
                #expect(actual["kind"] as? String == expected.kind, "Kind for \(vector.name)")
                #expect(actual["size"] as? Int == expected.size, "Size for \(vector.name)")
                #expect(actual["type"] as? String == expected.type, "Type for \(vector.name)")
            }
        }

        let post = try #require(reportPosts.first, "Report request for \(vector.name)")
        #expect(post.contentType == vector.expect.contentType, "Content type for \(vector.name)")
        let media = try TestSupport.media(in: TestSupport.json(post.body))
        #expect((media != nil) == vector.expect.hasMedia, "Media key presence for \(vector.name)")
        guard vector.expect.hasMedia else { return }
        let expectedKeys = Set(vector.expect.files.map(\.kind))
        #expect(Set(media?.keys.map { $0 } ?? []) == expectedKeys, "Media keys for \(vector.name)")
    }

    @Test("Upload status vectors match contract")
    func uploadStatusVectors() throws {
        let file = try Self.loadVectors()
        #expect(!file.uploads.status.isEmpty)

        for vector in file.uploads.status {
            switch vector.request {
            case "uploads":
                let requested = (vector.kinds ?? []).compactMap(FeedbackMediaKind.init(rawValue:))
                let outcome = FeedbackDuckClient.uploadsOutcome(
                    status: vector.status,
                    retryAfter: vector.retryAfter,
                    body: Data((vector.body ?? "").utf8),
                    requested: requested
                )
                switch outcome {
                case let .value(targets):
                    #expect(vector.expect.kind == "ok", "Unexpected success for \(vector.name)")
                    #expect(
                        targets.map(\.kind.rawValue) == vector.expect.kinds ?? [],
                        "Kinds for \(vector.name)"
                    )
                case let .failure(result):
                    Self.verify(result, vector: vector)
                }
            case "put":
                switch FeedbackDuckClient.putDecision(status: vector.status) {
                case .done:
                    #expect(vector.expect.kind == "putOk", "PUT done expected for \(vector.name)")
                case .expired:
                    #expect(vector.expect.kind == "putReupload", "PUT reupload expected for \(vector.name)")
                case .retryAgain:
                    #expect(vector.expect.kind == "retry", "PUT retry expected for \(vector.name)")
                case let .failure(result):
                    Self.verify(result, vector: vector)
                }
            default:
                Issue.record("Unknown upload status request \(vector.request)")
            }
        }
    }

    @Test("Upload report vectors match contract")
    func uploadReportVectors() throws {
        let file = try Self.loadVectors()
        #expect(!file.uploads.report.isEmpty)

        for vector in file.uploads.report {
            let body = Data(vector.body.utf8)
            let outcome = PostOutcome(
                result: FeedbackDuckClient.result(
                    status: vector.status,
                    retryAfter: nil,
                    body: body,
                    reportId: file.fixed.reportId
                ),
                errorCode: FeedbackDuckClient.errorCode(from: body)
            )
            switch vector.expect.kind {
            case "delivered":
                #expect(outcome.result.isDelivered, "Expected delivery for \(vector.name)")
            case "missing":
                #expect(outcome.missingKind?.rawValue == vector.expect.media, "Missing kind for \(vector.name)")
            case "rejected":
                #expect(
                    outcome.result == .rejected(field: vector.expect.field),
                    "Rejected field for \(vector.name): \(outcome.result)"
                )
            default:
                Issue.record("Unknown report expectation \(vector.expect.kind)")
            }
        }
    }

    private static func verify(_ result: FeedbackDuckResult, vector: UploadStatusVector) {
        switch vector.expect.kind {
        case "mediaUnavailable":
            #expect(result == .mediaUnavailable, "Expected mediaUnavailable for \(vector.name): \(result)")
        case "disabled":
            #expect(result == .disabled, "Expected disabled for \(vector.name): \(result)")
        case "rejected":
            #expect(result == .rejected(field: vector.expect.field), "Rejected for \(vector.name): \(result)")
        case "retry":
            #expect(
                result == .retry(retryAfter: vector.expect.retryAfter),
                "Retry for \(vector.name): \(result)"
            )
        case "unexpected":
            #expect(
                result == .unexpected(status: vector.expect.status ?? -1),
                "Unexpected status for \(vector.name): \(result)"
            )
        default:
            Issue.record("Unknown status expectation \(vector.expect.kind) for \(vector.name)")
        }
    }
}
