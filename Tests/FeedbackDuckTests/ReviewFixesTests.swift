@testable import FeedbackDuck
import Foundation
import SwiftUI
import Testing
import UIKit

@Suite("Review Amendments Verification", .serialized)
@MainActor
struct ReviewFixesTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Draft save failure before Send still sends and marks retry as unsaved")
    func unsavedDraftRetryFlow() async {
        struct WriteFailure: Error {}
        let memory = FeedbackDuckMemoryStore(writeError: WriteFailure())
        let store = FeedbackDuckDraftStore(files: memory)
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 500),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        )

        model.message = "Disk is full note"
        #expect(await model.validateAndPreparePreview())
        await model.sendPreparedReport()

        #expect(model.resultKind == .retry)
        #expect(!model.isLastDraftSaved)
        #expect(model.lastSentReport?.message == "Disk is full note")
        #expect(transport.recordedRequests().count == 1)

        await model.handleResultSecondary()
        #expect(model.resultKind == .delivered)
        #expect(transport.recordedRequests().count == 2)
    }

    @Test("Rejected field maps to field hint on Edit for title, email, message, and audio")
    func rejectedFieldHintMapping() async {
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 400, body: #"{"error":"invalid:title"}"#),
            FakeTransport.http(status: 400, body: #"{"error":"invalid:email"}"#),
            FakeTransport.http(status: 400, body: #"{"error":"invalid:message"}"#),
            FakeTransport.http(status: 400, body: #"{"error":"invalid:audio"}"#),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 400, body: #"{"error":"invalid:unknownField"}"#),
        ])
        let model = FeedbackDuckFormModel(
            appId: "demo-ios",
            isPublicRepo: false,
            strings: FeedbackDuckStrings(appName: "Demo"),
            diagnostics: Self.fixedDiagnostics,
            store: store,
            client: FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        )

        model.title = "T"
        model.message = "M"
        model.email = "a@b.co"

        struct ExpectedErrors {
            let title: String?
            let email: String?
            let message: String?
            let voice: String?
        }

        let expected: [ExpectedErrors] = [
            ExpectedErrors(title: "Check this field.", email: nil, message: nil, voice: nil),
            ExpectedErrors(title: nil, email: "Check the email address.", message: nil, voice: nil),
            ExpectedErrors(title: nil, email: nil, message: "Check this field.", voice: nil),
            ExpectedErrors(
                title: nil,
                email: nil,
                message: nil,
                voice: "Remove the voice note and try again."
            ),
            // swiftlint:disable:next trailing_comma
            ExpectedErrors(title: nil, email: nil, message: nil, voice: nil),
        ]
        for item in expected {
            #expect(await model.validateAndPreparePreview())
            await model.sendPreparedReport()
            model.editAfterFailure()
            #expect(model.titleError == item.title)
            #expect(model.emailError == item.email)
            #expect(model.messageError == item.message)
            #expect(model.voiceError == item.voice)
        }
    }

    @Test("URLSession transport does not follow redirects and maps 302 to unexpected")
    func redirectNotFollowed() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RedirectURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = FeedbackDuckClient(
            transport: URLSessionFeedbackDuckTransport(session: session),
            endpoint: TestSupport.endpoint
        )
        let report = FeedbackReport(
            appId: "demo-ios",
            reportId: "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "Redirect test",
            email: nil,
            diagnostics: Self.fixedDiagnostics
        )

        let result = await client.send(report)
        #expect(result == .unexpected(status: 302))
    }

    @Test("Shake detector skips becomeFirstResponder while keyboard is visible or another responder is active")
    func shakeDetectorKeyboardAndResponderGuard() {
        let controller = ShakeDetectorViewController()
        controller.isActive = true
        let otherResponder = UIView()

        controller.handleKeyboardWillShow()
        #expect(!controller.canBecomeFirstResponder)

        controller.handleKeyboardDidHide(currentFirstResponder: { otherResponder })
        #expect(!controller.isFirstResponder)
    }

    @Test("Bubble overlay places trailing edge on physical left in RTL hosting controller")
    func bubbleOverlayRTLPhysicalPosition() async throws {
        let suite = "com.eslamx.feedbackduck.tests.rtl.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = FeedbackDuckPreferences(defaults: defaults)
        var bubbleFrame: CGRect?
        let host = UIHostingController(
            rootView: FeedbackBubbleOverlay(
                theme: .default,
                bottomInset: 100,
                preferences: prefs,
                label: "Send feedback",
                onTap: {},
                onBubbleFrameChange: { bubbleFrame = $0 }
            )
            .environment(\.layoutDirection, .rightToLeft)
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))

        let frame = try #require(bubbleFrame)
        #expect(frame.midX < 200, "Expected RTL trailing bubble on physical left, got \(frame.midX)")
        window.isHidden = true
    }
}

private final class RedirectURLProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let redirectURL = URL(string: "https://feedback.example.com/v1/redirected")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: 302,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": redirectURL.absoluteString]
        )!
        client?.urlProtocol(
            self,
            wasRedirectedTo: URLRequest(url: redirectURL),
            redirectResponse: response
        )
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
