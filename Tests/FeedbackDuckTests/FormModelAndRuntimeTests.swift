@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

final class FakeTransport: FeedbackDuckTransport, @unchecked Sendable {
    struct RecordedRequest: Sendable {
        let url: URL?
        let method: String?
        let contentType: String?
        let body: Data?
        let timeoutInterval: TimeInterval
    }

    private let lock = NSLock()
    private var responses: [Result<(Data, HTTPURLResponse), any Error>]
    private var requests: [RecordedRequest] = []

    init(responses: [Result<(Data, HTTPURLResponse), any Error>]) {
        self.responses = responses
    }

    static func http(
        status: Int,
        body: String = "",
        headers: [String: String] = [:]
    ) -> Result<(Data, HTTPURLResponse), any Error> {
        let response = HTTPURLResponse(
            url: TestSupport.endpoint,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return .success((Data(body.utf8), response))
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let next = recordAndDequeue(request: request)
        guard let next else {
            throw URLError(.cannotConnectToHost)
        }
        return try next.get()
    }

    func recordedRequests() -> [RecordedRequest] {
        lock.withLock { requests }
    }

    private func recordAndDequeue(request: URLRequest) -> Result<(Data, HTTPURLResponse), any Error>? {
        lock.withLock {
            requests.append(
                RecordedRequest(
                    url: request.url,
                    method: request.httpMethod,
                    contentType: request.value(forHTTPHeaderField: "Content-Type"),
                    body: request.httpBody,
                    timeoutInterval: request.timeoutInterval
                )
            )
            return responses.isEmpty ? nil : responses.removeFirst()
        }
    }
}

@Suite("Form Model & Triggers", .serialized)
@MainActor
struct FormModelAndRuntimeTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Trigger resolver covers all 18 combinations of off/beta/on, beta flag, and user choice")
    func triggerResolverMatrix() {
        let choices: [Bool?] = [nil, true, false]
        for trigger in FeedbackDuckTrigger.allCases {
            for isBeta in [false, true] {
                for userChoice in choices {
                    let resolved = FeedbackDuckTriggerResolver.resolve(
                        trigger: trigger,
                        userChoice: userChoice,
                        isBeta: isBeta
                    )
                    switch trigger {
                    case .off:
                        #expect(!resolved)
                    case .beta:
                        #expect(resolved == (userChoice ?? isBeta))
                    case .on:
                        #expect(resolved == (userChoice ?? true))
                    }
                }
            }
        }
    }

    @Test("Form model delivered flow clears draft and shows delivered page")
    func formModelDeliveredFlow() async {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)
        let transport = FakeTransport(responses: [FakeTransport.http(status: 201, body: #"{"reportId":"r1"}"#)])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        var draftFlags: [Bool] = []
        var dismissed = false

        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            onHasWaitingDraftChanged: { draftFlags.append($0) },
            onDismiss: { dismissed = true }
        )

        #expect(!model.canPreview)
        model.message = "Sync stalls on large folders"
        model.title = "Sync stall"
        model.email = "me@example.com"
        #expect(model.canPreview)

        let prepared = await model.validateAndPreparePreview()
        #expect(prepared)
        #expect(model.path == [.preview])
        #expect(model.previewData?.rows.contains(where: { $0.field == .email && $0.value == "me@example.com" }) == true)

        await model.sendPreparedReport()

        #expect(model.resultKind == .delivered)
        #expect(model.secondaryAction == nil)
        #expect(model.path.isEmpty)
        #expect(await store.pendingDraft() == nil)
        #expect(draftFlags.last == false)
        #expect(transport.recordedRequests().count == 1)
        #expect(transport.recordedRequests().first?.timeoutInterval == 8)

        model.handleResultDone()
        #expect(dismissed)
    }

    @Test("Form model 429 keeps draft, shows retry page, and Send now reuses reportId")
    func formModelRetryAndSendNow() async throws {
        let memory = FeedbackDuckMemoryStore()
        let store = FeedbackDuckDraftStore(files: memory)
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 429, headers: ["Retry-After": "45"]),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        var latestDraftFlag = false

        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            onHasWaitingDraftChanged: { latestDraftFlag = $0 }
        )

        model.message = "Button overlaps header"
        #expect(await model.validateAndPreparePreview())
        let expectedReportId = model.preparedReport?.reportId

        await model.sendPreparedReport()

        #expect(model.resultKind == .retry)
        #expect(model.secondaryAction == .sendNow)
        #expect(latestDraftFlag)
        let savedDraft = await store.pendingDraft()
        #expect(savedDraft?.reportId == expectedReportId)
        #expect(await store.shouldAutoRetryOnLaunch())

        await model.handleResultSecondary()

        #expect(model.resultKind == .delivered)
        #expect(!latestDraftFlag)
        #expect(await store.pendingDraft() == nil)

        let requests = transport.recordedRequests()
        #expect(requests.count == 2)
        let sentFirst = try TestSupport.decodeReportPart(
            contentType: requests[0].contentType,
            body: requests[0].body
        )
        let sentSecond = try TestSupport.decodeReportPart(
            contentType: requests[1].contentType,
            body: requests[1].body
        )
        #expect(requests[0].url?.path == "/v2/feedback")
        #expect(sentFirst.v == 2)
        #expect(sentFirst.reportId == expectedReportId)
        #expect(sentSecond.reportId == expectedReportId)
    }

    @Test("Form model validation sets per-field hints and public repo strips email")
    func formModelValidationAndPublicRepo() async {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: true,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client
        )

        model.title = String(repeating: "t", count: 121)
        model.message = "ok"
        #expect(await !(model.validateAndPreparePreview()))
        #expect(model.titleError == "Make the title shorter. The limit is 120 characters.")

        model.title = "Short"
        #expect(model.titleError == nil)
        model.email = "not-an-email"
        #expect(await model.validateAndPreparePreview())
        #expect(model.preparedReport?.email == nil)
        #expect(model.previewData?.rows.contains(where: { $0.field == .email }) == false)
    }

    @Test("Form model edit and discard actions on failure results")
    func formModelEditAndDiscard() async {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 400, body: #"{"error":"invalid:message"}"#),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 403, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        var dismissed = false

        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: client,
            onDismiss: { dismissed = true }
        )

        model.type = .idea
        model.title = "Dark icon"
        model.message = "Please add a dark icon"
        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()

        #expect(model.resultKind == .rejected)
        #expect(model.secondaryAction == .edit)
        await model.handleResultSecondary()
        #expect(model.resultKind == nil)
        #expect(model.type == .idea)
        #expect(model.title == "Dark icon")
        #expect(model.message == "Please add a dark icon")

        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()
        #expect(model.resultKind == .disabled)
        #expect(model.secondaryAction == .discard)

        await model.handleResultSecondary()
        #expect(dismissed)
        #expect(await store.pendingDraft() == nil)
    }
}
