@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Upload Recovery", .serialized)
struct UploadRecoveryTests {
    @Test("PUT 412 means the object is already there")
    func put412Succeeds() async throws {
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot"]))],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 412)
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        #expect(await UploadFixtures.client(transport).send(report).isDelivered)
        #expect(transport.putRequests.count == 1)
    }

    @Test("PUT 500 twice then 200 succeeds on the third attempt with 1 s and 3 s backoff")
    func putRetriesFiveHundreds() async throws {
        let sleeps = SleepLog()
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot"]))],
            reports: [.http(status: 201, body: "{}")],
            puts: [UploadFixtures.screenshotURL(): [.http(status: 500), .http(status: 500), .http(status: 200)]]
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        let result = await UploadFixtures.client(transport, sleeps: sleeps).send(report)
        #expect(result.isDelivered)
        #expect(transport.putRequests.count == 3)
        #expect(sleeps.values == [1, 3])
    }

    @Test("PUT 500 three times gives up with retry and never posts the report")
    func putGivesUpAfterThreeAttempts() async throws {
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot"]))],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 500)
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        let result = await UploadFixtures.client(transport).send(report)
        #expect(result == .retry(retryAfter: nil))
        #expect(transport.putRequests.count == 3)
        #expect(transport.requests(path: "/v2/feedback").isEmpty)
    }

    @Test("A PUT network error retries the same URL")
    func putNetworkErrorRetries() async throws {
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["audio"]))],
            reports: [.http(status: 201, body: "{}")],
            puts: [UploadFixtures.audioURL(): [.networkError, .http(status: 200)]]
        )
        let report = try UploadFixtures.report(voice: UploadFixtures.voiceNote)
        #expect(await UploadFixtures.client(transport).send(report).isDelivered)
        #expect(transport.putRequests.count == 2)
    }

    @Test("PUT 403 asks for new URLs for that kind only, then succeeds")
    func put403ReuploadsFailedKindOnly() async throws {
        let fresh = UploadFixtures.screenshotURL() + "?fresh=1"
        let transport = ScriptedTransport(
            uploads: [
                .http(status: 201, body: TestSupport.uploadsBody(["screenshot", "audio"])),
                // swiftlint:disable:next trailing_comma
                .http(status: 201, body: TestSupport.uploadsBody(["screenshot"], suffix: "?fresh=1")),
            ],
            reports: [.http(status: 201, body: "{}")],
            puts: [
                UploadFixtures.screenshotURL(): [.http(status: 403)],
                fresh: [.http(status: 200)],
                // swiftlint:disable:next trailing_comma
                UploadFixtures.audioURL(): [.http(status: 200)],
            ]
        )
        let report = try UploadFixtures.report(
            screenshot: UploadFixtures.screenshot,
            voice: UploadFixtures.voiceNote
        )
        #expect(await UploadFixtures.client(transport).send(report).isDelivered)

        let uploadsRequests = transport.requests(path: "/v2/uploads")
        #expect(uploadsRequests.count == 2)
        let secondJSON = try TestSupport.json(uploadsRequests[1].body)
        let files = try #require(secondJSON["files"] as? [[String: Any]])
        #expect(files.count == 1)
        #expect(files.first?["kind"] as? String == "screenshot")
        #expect(transport.putRequests.count == 3)
    }

    @Test("PUT 403 twice gives retry")
    func put403TwiceGivesRetry() async throws {
        let transport = ScriptedTransport(
            uploads: [
                .http(status: 201, body: TestSupport.uploadsBody(["screenshot"])),
                // swiftlint:disable:next trailing_comma
                .http(status: 201, body: TestSupport.uploadsBody(["screenshot"], suffix: "?fresh=1")),
            ],
            reports: [.http(status: 201, body: "{}")],
            defaultPut: .http(status: 403)
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        #expect(await UploadFixtures.client(transport).send(report) == .retry(retryAfter: nil))
        #expect(transport.requests(path: "/v2/uploads").count == 2)
        #expect(transport.requests(path: "/v2/feedback").isEmpty)
    }

    @Test("Report 400 missing:video re-uploads once, then posts again")
    func missingVideoReuploadsOnce() async throws {
        let transport = ScriptedTransport(
            uploads: [
                .http(status: 201, body: TestSupport.uploadsBody(["video"])),
                // swiftlint:disable:next trailing_comma
                .http(status: 201, body: TestSupport.uploadsBody(["video"], suffix: "?second=1")),
            ],
            reports: [
                .http(status: 400, body: #"{"error":"missing:video"}"#),
                // swiftlint:disable:next trailing_comma
                .http(status: 201, body: "{}"),
            ],
            defaultPut: .http(status: 200)
        )
        let report = try UploadFixtures.report(video: UploadFixtures.videoClip())
        #expect(await UploadFixtures.client(transport).send(report).isDelivered)
        #expect(transport.requests(path: "/v2/uploads").count == 2)
        #expect(transport.putRequests.count == 2)
        let posts = transport.requests(path: "/v2/feedback")
        #expect(posts.count == 2)
        let media = try TestSupport.media(in: TestSupport.json(posts[1].body))
        #expect(media?["video"] == TestSupport.uploadID("video"))
    }

    @Test("A second missing: gives retry")
    func missingTwiceGivesRetry() async throws {
        let transport = ScriptedTransport(
            uploads: [
                .http(status: 201, body: TestSupport.uploadsBody(["video"])),
                // swiftlint:disable:next trailing_comma
                .http(status: 201, body: TestSupport.uploadsBody(["video"], suffix: "?second=1")),
            ],
            reports: [.http(status: 400, body: #"{"error":"missing:video"}"#)],
            defaultPut: .http(status: 200)
        )
        let report = try UploadFixtures.report(video: UploadFixtures.videoClip())
        #expect(await UploadFixtures.client(transport).send(report) == .retry(retryAfter: nil))
    }

    @Test("A retry reuses the uploaded IDs, and delivered drops the cache entry")
    func cacheReuseAndDrop() async throws {
        let cache = FeedbackDuckUploadCache()
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot"]))],
            reports: [.http(status: 500), .http(status: 201, body: "{}")],
            defaultPut: .http(status: 200)
        )
        let client = UploadFixtures.client(transport, cache: cache)
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)

        #expect(await client.send(report) == .retry(retryAfter: nil))
        #expect(await cache.count() == 1)

        #expect(await client.send(report).isDelivered)
        #expect(transport.requests(path: "/v2/uploads").count == 1)
        #expect(transport.putRequests.count == 1)
        #expect(transport.requests(path: "/v2/feedback").count == 2)
        #expect(await cache.count() == 0)
    }

    @Test("A rejected report drops the cache entry")
    func rejectedDropsCache() async throws {
        let cache = FeedbackDuckUploadCache()
        let transport = ScriptedTransport(
            uploads: [.http(status: 201, body: TestSupport.uploadsBody(["screenshot"]))],
            reports: [.http(status: 400, body: #"{"error":"invalid:email"}"#)],
            defaultPut: .http(status: 200)
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        #expect(await UploadFixtures.client(transport, cache: cache).send(report) == .rejected(field: "email"))
        #expect(await cache.count() == 0)
    }

    @Test("mediaUnavailable never posts the report and stores no IDs")
    func mediaUnavailableStopsTheSend() async throws {
        let cache = FeedbackDuckUploadCache()
        let transport = ScriptedTransport(
            uploads: [.http(status: 503, body: #"{"error":"uploads_not_configured"}"#)],
            reports: [.http(status: 201, body: "{}")]
        )
        let report = try UploadFixtures.report(screenshot: UploadFixtures.screenshot)
        #expect(await UploadFixtures.client(transport, cache: cache).send(report) == .mediaUnavailable)
        #expect(await cache.count() == 0)
        #expect(transport.requests(path: "/v2/feedback").isEmpty)
    }
}
