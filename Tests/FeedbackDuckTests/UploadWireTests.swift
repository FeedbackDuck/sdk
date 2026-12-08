@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Direct Media Uploads", .serialized)
struct UploadWireTests {
    @Test("Text only sends one JSON POST with no media key")
    func textOnlyPostsJSON() async throws {
        let transport = ScriptedTransport(reports: [.http(status: 201, body: "{}")])
        let result = try await UploadFixtures.client(transport).send(UploadFixtures.report())

        #expect(result.isDelivered)
        let requests = transport.requests
        #expect(requests.count == 1)
        #expect(requests[0].url?.path == "/v2/feedback")
        #expect(requests[0].method == "POST")
        #expect(requests[0].contentType == "application/json")
        #expect(requests[0].timeoutInterval == FeedbackDuckContract.defaultTimeout)
        let json = try TestSupport.json(requests[0].body)
        #expect(json["media"] == nil)
        #expect(json["message"] as? String == "Text only")
    }

    @Test("Screenshot, audio, and video upload in wire order, then the report names all three IDs")
    func allMediaUploadsInWireOrder() async throws {
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot", "audio", "video"]))],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 200)
        )
        let clip = try UploadFixtures.videoClip()
        let report = try UploadFixtures.report(
            screenshot: UploadFixtures.screenshot,
            voice: UploadFixtures.voiceNote,
            video: clip
        )
        #expect(await UploadFixtures.client(transport).send(report).isDelivered)

        try Self.verifyUploadsRequest(transport)
        try Self.verifyPuts(transport)
        let reportJSON = try TestSupport.json(transport.requests(path: "/v2/feedback").first?.body)
        let media = try #require(TestSupport.media(in: reportJSON))
        #expect(media["screenshot"] == TestSupport.uploadID("screenshot"))
        #expect(media["audio"] == TestSupport.uploadID("audio"))
        #expect(media["video"] == TestSupport.uploadID("video"))
    }

    @Test("Uploads status codes map to the contract results")
    func uploadsStatusMapping() async throws {
        let cases: [(ScriptedAnswer, FeedbackDuckResult)] = [
            (.http(status: 503, body: #"{"error":"uploads_not_configured"}"#), .mediaUnavailable),
            (.http(status: 400, body: #"{"error":"invalid:video"}"#), .rejected(field: "video")),
            (.http(status: 400, body: #"{"error":"invalid_body"}"#), .rejected(field: nil)),
            (.http(status: 403, body: #"{"error":"private_repo_only"}"#), .disabled),
            (.http(status: 429, body: "", headers: ["retry-after": "30"]), .retry(retryAfter: 30)),
            (.http(status: 500), .retry(retryAfter: nil)),
            (.http(status: 404), .unexpected(status: 404)),
            // swiftlint:disable:next trailing_comma
            (.http(status: 201, body: "{}"), .unexpected(status: 201)),
        ]
        for (answer, expected) in cases {
            let transport = ScriptedTransport(
                uploads: [answer],
                reports: [.http(status: 201, body: "{}")],
                defaultPut: .http(status: 200)
            )
            let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
            let result = await UploadFixtures.client(transport).send(report)
            #expect(result == expected, "Unexpected result for \(answer): \(result)")
        }
    }

    @Test("A non-https upload URL is unexpected")
    func nonHTTPSUploadURLIsUnexpected() async throws {
        let insecure = [
            #"{"ok":true,"uploads":[{"kind":"screenshot","id":"22222222222222222222222222222222","#,
            #""url":"http://account.r2.cloudflarestorage.com/shots/s.jpg","method":"PUT","headers":{},"#,
            // swiftlint:disable:next trailing_comma
            #""expiresAt":"2999-01-01T00:00:00.000Z"}]}"#,
        ].joined()
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: insecure)],
            reports: [.http(status: 201, body: "{}")]
        )
        let result = try await UploadFixtures.client(transport).send(
            UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        )
        #expect(result == .unexpected(status: 201))
        #expect(transport.putRequests.isEmpty)
    }

    @Test("A public repo drops every media kind and sends text only")
    func publicRepoDropsMedia() async throws {
        let transport = ScriptedTransport(reports: [.http(status: 201, body: "{}")])
        let report = try UploadFixtures.report(
            screenshot: UploadFixtures.screenshot,
            voice: UploadFixtures.voiceNote,
            video: UploadFixtures.videoClip()
        ).forRepo(isPublicRepo: true)

        #expect(await UploadFixtures.client(transport).send(report).isDelivered)
        #expect(transport.requests.count == 1)
        #expect(transport.requests(path: "/v2/uploads").isEmpty)
        let json = try TestSupport.json(transport.requests[0].body)
        #expect(json["media"] == nil)
    }

    @Test("The video progress callback reaches 1.0")
    func videoProgressReachesOne() async throws {
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["video"]))],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 200),
            progressFractions: [0.25, 0.5, 1]
        )
        let seen = ProgressLog()
        let report = try UploadFixtures.report(video: UploadFixtures.videoClip())
        let result = await UploadFixtures.client(transport).send(report) { seen.record($0) }
        #expect(result.isDelivered)
        #expect(seen.values.last == 1.0)
    }

    @Test("Video over the cap or with a zero duration fails validation before any network call")
    func videoValidation() async throws {
        let oversize = VideoClip(
            fileURL: URL(fileURLWithPath: "/tmp/unused.mp4"),
            durationMs: 1000,
            sizeBytes: FeedbackDuckContract.maximumVideoBytes + 1
        )
        #expect(throws: FeedbackDuckValidationError.videoTooLarge) {
            _ = try UploadFixtures.report(video: oversize)
        }
        let zeroDuration = VideoClip(
            fileURL: URL(fileURLWithPath: "/tmp/unused.mp4"),
            durationMs: 0,
            sizeBytes: 256
        )
        #expect(throws: FeedbackDuckValidationError.videoInvalid) {
            _ = try UploadFixtures.report(video: zeroDuration)
        }
        let overDuration = VideoClip(
            fileURL: URL(fileURLWithPath: "/tmp/unused.mp4"),
            durationMs: FeedbackDuckContract.maximumVideoDurationMs + 1,
            sizeBytes: 256
        )
        #expect(throws: FeedbackDuckValidationError.videoInvalid) {
            _ = try UploadFixtures.report(video: overDuration)
        }

        // A hand-built report bypasses `make`: send still refuses it before the network.
        let transport = ScriptedTransport()
        let handBuilt = FeedbackReport(
            appId: "demo-ios",
            reportId: UploadFixtures.reportId,
            installId: UploadFixtures.installId,
            type: .bug,
            title: nil,
            message: "x",
            email: nil,
            videoClip: oversize,
            diagnostics: UploadFixtures.diagnostics
        )
        #expect(await UploadFixtures.client(transport).send(handBuilt) == .tooLarge)
        #expect(transport.requests.isEmpty)
    }

    // MARK: - Helpers

    private static func verifyUploadsRequest(_ transport: ScriptedTransport) throws {
        let requests = transport.requests(path: "/v2/uploads")
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.method == "POST")
        #expect(request.timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        let json = try TestSupport.json(request.body)
        #expect(json["v"] as? Int == 2)
        #expect(json["appId"] as? String == "demo-ios")
        #expect(json["reportId"] as? String == UploadFixtures.reportId)
        let files = try #require(json["files"] as? [[String: Any]])
        #expect(files.map { $0["kind"] as? String } == ["screenshot", "audio", "video"])
        #expect(files.map { $0["size"] as? Int } == [64, 128, 256])
        #expect(files.map { $0["type"] as? String } == ["image/jpeg", "audio/mp4", "video/mp4"])
    }

    private static func verifyPuts(_ transport: ScriptedTransport) throws {
        let puts = transport.putRequests
        #expect(puts.count == 3)
        for put in puts {
            #expect(put.header("x-amz-signature") == "abc")
            #expect(put.header("content-length") == nil, "The HTTP stack sets Content-Length")
            #expect(put.header("content-type") != nil)
        }
        let videoPut = try #require(puts.first { $0.header("content-type") == "video/mp4" })
        #expect(videoPut.timeoutInterval == FeedbackDuckContract.videoUploadTimeout)
        #expect(videoPut.body?.count == 256)
        for put in puts.filter({ $0.header("content-type") != "video/mp4" }) {
            #expect(put.timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        }
    }
}
