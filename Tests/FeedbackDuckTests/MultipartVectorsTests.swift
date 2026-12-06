@testable import FeedbackDuck
import Foundation
import Testing

private struct MultipartString: Decodable {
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

private struct MultipartVectorsFile: Decodable {
    let fixed: MultipartFixedBlock
    let multipart: [MultipartVector]
}

private struct MultipartFixedBlock: Decodable {
    let appId: String
    let installId: String
    let reportId: String
    let diagnostics: FeedbackDiagnostics
}

private struct MultipartInput: Decodable {
    let type: FeedbackType
    let title: MultipartString?
    let message: MultipartString
    let email: MultipartString?
    let dictated: Bool?
}

private struct MultipartPartExpect: Decodable {
    let name: String
    let contentType: String
    let filename: String?
}

private struct MultipartVectorExpect: Decodable {
    let endpointPath: String
    let parts: [MultipartPartExpect]
    let reportV: Int
    let reportHasScreenshot: Bool
    let reportDictated: Bool?
}

private struct MultipartVector: Decodable {
    let name: String
    let input: MultipartInput
    let screenshotBytes: Int?
    let audioBytes: Int?
    let audioDurationMs: Int?
    let isPublicRepo: Bool
    let expect: MultipartVectorExpect
}

@Suite("Shared Multipart Contract Vectors")
struct MultipartVectorsTests {
    private static func loadVectors() throws -> MultipartVectorsFile {
        let testDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let vectorsURL = testDir
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("contract", isDirectory: true)
            .appendingPathComponent("vectors.json", isDirectory: false)
        let data = try Data(contentsOf: vectorsURL)
        return try JSONDecoder().decode(MultipartVectorsFile.self, from: data)
    }

    @Test("Multipart encoding vectors match contract")
    func multipartVectors() async throws {
        let file = try Self.loadVectors()
        #expect(!file.multipart.isEmpty)

        for vector in file.multipart {
            let screenshotData = vector.screenshotBytes.map { Data(repeating: 0xAB, count: $0) }
            let voiceNote = vector.audioBytes.map {
                VoiceNote(
                    m4aData: Data(repeating: 0xCD, count: $0),
                    durationMs: vector.audioDurationMs ?? 1000,
                    dictated: vector.input.dictated ?? false
                )
            }
            let report = try FeedbackReport.make(
                appId: file.fixed.appId,
                type: vector.input.type,
                title: vector.input.title?.value,
                message: vector.input.message.value,
                email: vector.input.email?.value,
                isPublicRepo: vector.isPublicRepo,
                dictated: vector.input.dictated ?? false,
                screenshotData: screenshotData,
                voiceNote: voiceNote,
                diagnostics: file.fixed.diagnostics,
                installId: file.fixed.installId,
                reportId: file.fixed.reportId
            )
            let transport = FakeTransport(responses: [FakeTransport.http(status: 201, body: "{}")])
            let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
            #expect(await client.send(report).isDelivered)

            let recorded = try #require(transport.recordedRequests().first)
            #expect(recorded.url?.path == vector.expect.endpointPath)
            let parts = try TestSupport.parseMultipart(contentType: recorded.contentType, body: recorded.body)
            Self.verifyParts(parts, expected: vector.expect.parts, vectorName: vector.name)
            try Self.verifyReportPart(parts[0].data, vector: vector)
            if let screenshotData {
                let shotPart = try #require(parts.first(where: { $0.name == "screenshot" }))
                #expect(shotPart.data == screenshotData)
            }
            if let voiceNote {
                let audioPart = try #require(parts.first(where: { $0.name == "audio" }))
                #expect(audioPart.data == voiceNote.m4aData)
            }
        }
    }

    private static func verifyParts(
        _ parts: [MultipartPart],
        expected: [MultipartPartExpect],
        vectorName: String
    ) {
        #expect(parts.count == expected.count, "Part count mismatch for \(vectorName)")
        for (actual, item) in zip(parts, expected) {
            #expect(actual.name == item.name, "Part name mismatch for \(vectorName)")
            #expect(actual.contentType == item.contentType, "Part type mismatch for \(vectorName)")
            #expect(actual.filename == item.filename, "Part filename mismatch for \(vectorName)")
        }
    }

    private static func verifyReportPart(_ data: Data, vector: MultipartVector) throws {
        let reportJSON = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(reportJSON["v"] as? Int == vector.expect.reportV)
        #expect((reportJSON["screenshot"] != nil) == vector.expect.reportHasScreenshot)
        #expect(reportJSON["dictated"] as? Bool == vector.expect.reportDictated)
    }
}
