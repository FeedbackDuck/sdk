@testable import FeedbackDuck
import Foundation

/// One scripted answer of the fake transport.
enum ScriptedAnswer: Sendable {
    case http(status: Int, body: String = "", headers: [String: String] = [:])
    case networkError
}

/// Fake transport that routes by path and by PUT URL, and records every request.
final class ScriptedTransport: FeedbackDuckTransport, @unchecked Sendable {
    struct Recorded: Sendable {
        let url: URL?
        let method: String?
        let headers: [String: String]
        let body: Data?
        let timeoutInterval: TimeInterval

        var contentType: String? {
            header("content-type")
        }

        /// Case-insensitive header lookup, because `URLRequest` normalizes names.
        func header(_ name: String) -> String? {
            headers.first { $0.key.lowercased() == name }?.value
        }
    }

    private let lock = NSLock()
    private var uploadsQueue: [ScriptedAnswer]
    private var reportsQueue: [ScriptedAnswer]
    private var putQueues: [String: [ScriptedAnswer]]
    private var defaultPut: ScriptedAnswer?
    private var recorded: [Recorded] = []
    private var progress: [Double] = []
    private let progressFractions: [Double]

    init(
        uploads: [ScriptedAnswer] = [],
        reports: [ScriptedAnswer] = [],
        puts: [String: [ScriptedAnswer]] = [:],
        defaultPut: ScriptedAnswer? = nil,
        progressFractions: [Double] = []
    ) {
        uploadsQueue = uploads
        reportsQueue = reports
        putQueues = puts
        self.defaultPut = defaultPut
        self.progressFractions = progressFractions
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let record = Self.record(request, body: request.httpBody)
        let answer = lock.withLock { () -> ScriptedAnswer? in
            recorded.append(record)
            if request.url?.path == "/v2/uploads" {
                return uploadsQueue.isEmpty ? nil : uploadsQueue.removeFirst()
            }
            return reportsQueue.isEmpty ? nil : reportsQueue.removeFirst()
        }
        guard let answer else { throw URLError(.cannotConnectToHost) }
        return try Self.response(for: answer, request: request)
    }

    func upload(
        for request: URLRequest,
        body: FeedbackDuckUploadBody,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        let bytes: Data = switch body {
        case let .data(data):
            data
        case let .file(url):
            try Data(contentsOf: url)
        }
        let record = Self.record(request, body: bytes)
        let answer = lock.withLock { () -> ScriptedAnswer? in
            recorded.append(record)
            let key = request.url?.absoluteString ?? ""
            if var queue = putQueues[key], !queue.isEmpty {
                let next = queue.removeFirst()
                putQueues[key] = queue
                return next
            }
            return defaultPut
        }
        for fraction in progressFractions {
            onProgress?(fraction)
        }
        lock.withLock { progress.append(contentsOf: progressFractions) }
        guard let answer else { throw URLError(.cannotConnectToHost) }
        return try Self.response(for: answer, request: request)
    }

    var requests: [Recorded] {
        lock.withLock { recorded }
    }

    var progressCalls: [Double] {
        lock.withLock { progress }
    }

    /// Requests whose path matches, in arrival order.
    func requests(path: String) -> [Recorded] {
        requests.filter { $0.url?.path == path }
    }

    /// PUT requests in arrival order.
    var putRequests: [Recorded] {
        requests.filter { $0.method == "PUT" }
    }

    private static func record(_ request: URLRequest, body: Data?) -> Recorded {
        Recorded(
            url: request.url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body,
            timeoutInterval: request.timeoutInterval
        )
    }

    private static func response(
        for answer: ScriptedAnswer,
        request: URLRequest
    ) throws -> (Data, HTTPURLResponse) {
        switch answer {
        case let .http(status, body, headers):
            let response = HTTPURLResponse(
                url: request.url ?? TestSupport.endpoint,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            return (Data(body.utf8), response)
        case .networkError:
            throw URLError(.networkConnectionLost)
        }
    }
}

/// Shared fixtures for the upload tests.
enum UploadFixtures {
    static let diagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "26.2",
        appVersion: "1.5.1",
        build: "15",
        locale: "en-US"
    )

    static let installId = "AAAAAAAAAAAAAAAAAAAAAA"
    static let reportId = "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f"

    static func screenshotURL() -> String {
        TestSupport.uploadURL("screenshot")
    }

    static func audioURL() -> String {
        TestSupport.uploadURL("audio")
    }

    static func videoURL() -> String {
        TestSupport.uploadURL("video")
    }

    /// Writes a temporary video file and returns its URL.
    static func makeVideoFile(bytes: Int = 256) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-duck-video-\(UUID().uuidString).mp4")
        try Data(repeating: 0xEF, count: bytes).write(to: url)
        return url
    }

    static func videoClip(bytes: Int = 256, durationMs: Int = 4000) throws -> VideoClip {
        try VideoClip(fileURL: makeVideoFile(bytes: bytes), durationMs: durationMs, sizeBytes: bytes)
    }

    static func client(
        _ transport: ScriptedTransport,
        cache: FeedbackDuckUploadCache = FeedbackDuckUploadCache(),
        sleeps: SleepLog? = nil
    ) -> FeedbackDuckClient {
        FeedbackDuckClient(
            transport: transport,
            endpoint: TestSupport.endpoint,
            cache: cache,
            now: { Date() },
            sleepFor: { seconds in sleeps?.record(seconds) }
        )
    }

    static func report(
        screenshot: Data? = nil,
        voice: VoiceNote? = nil,
        video: VideoClip? = nil
    ) throws -> FeedbackReport {
        try FeedbackReport.make(
            appId: "demo-ios",
            type: .bug,
            title: nil,
            message: video == nil && voice == nil ? "Text only" : "All media",
            email: nil,
            isPublicRepo: false,
            screenshotData: screenshot,
            voiceNote: voice,
            videoClip: video,
            diagnostics: diagnostics,
            installId: installId,
            reportId: reportId
        )
    }

    static var voiceNote: VoiceNote {
        VoiceNote(m4aData: Data(repeating: 0xCD, count: 128), durationMs: 3200, dictated: false)
    }

    static var screenshot: Data {
        Data(repeating: 0xAB, count: 64)
    }
}

/// Records the backoff that the client asked for.
final class SleepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var sleeps: [TimeInterval] = []

    func record(_ seconds: TimeInterval) {
        lock.withLock { sleeps.append(seconds) }
    }

    var values: [TimeInterval] {
        lock.withLock { sleeps }
    }
}

/// Records the fractions the client reported.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var fractions: [Double] = []

    func record(_ value: Double) {
        lock.withLock { fractions.append(value) }
    }

    var values: [Double] {
        lock.withLock { fractions }
    }
}
