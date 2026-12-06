@testable import FeedbackDuck
import Foundation
import Testing

/// Endpoint validation and fail-closed behavior. Shares the global runtime lock with RuntimeGlobalTests.
@Suite("Endpoint Validation", .serialized)
@MainActor
struct EndpointValidationTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    private static func makeSuiteDefaults(_ name: String) -> UserDefaults {
        let suite = "com.eslamx.feedbackduck.tests.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Endpoint validation rejects user info, whitespace, and hostless URLs and accepts uppercase and IP hosts")
    func endpointValidationRejectsInvalidURLs() throws {
        #expect(!FeedbackDuckConfig.isValidEndpoint(""))
        #expect(!FeedbackDuckConfig.isValidEndpoint("http://example.com/v2/feedback"))
        #expect(!FeedbackDuckConfig.isValidEndpoint("https://user:pass@host.example.com/v2"))
        #expect(!FeedbackDuckConfig.isValidEndpoint(" https://example.com"))
        #expect(!FeedbackDuckConfig.isValidEndpoint("https://example.com "))
        #expect(!FeedbackDuckConfig.isValidEndpoint("https://example.com/a b"))
        #expect(!FeedbackDuckConfig.isValidEndpoint("https:///path"))
        #expect(FeedbackDuckConfig.isValidEndpoint("HTTPS://example.com"))
        #expect(FeedbackDuckConfig.isValidEndpoint("https://127.0.0.1:8080/v2"))
        #expect(FeedbackDuckConfig.isValidEndpoint("https://feedback.example.com/v2/feedback"))
        let slashURL = try #require(URL(string: "https://feedback.example.com/"))
        let exactURL = try #require(URL(string: "https://feedback.example.com/v2/feedback"))
        #expect(
            FeedbackDuckClient.feedbackURL(from: TestSupport.endpoint).absoluteString
                == "https://feedback.example.com/v2/feedback"
        )
        #expect(
            FeedbackDuckClient.feedbackURL(from: slashURL).absoluteString
                == "https://feedback.example.com/v2/feedback"
        )
        #expect(
            FeedbackDuckClient.feedbackURL(from: exactURL).absoluteString
                == "https://feedback.example.com/v2/feedback"
        )
    }

    @Test("Invalid endpoint never reaches the transport and leaves no runtime")
    func invalidEndpointNeverReachesTransport() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let defaults = Self.makeSuiteDefaults("invalid-endpoint")
        let transport = FakeTransport(responses: [FakeTransport.http(status: 201, body: "{}")])
        let userInfoURL = try #require(URL(string: "https://user:pass@host.example.com/v1"))
        let innerWhitespaceURL = try #require(URL(string: "https://example.com/a b"))
        let emptyHostURL = try #require(URL(string: "https:///path"))
        let noHostURL = try #require(URL(string: "https://"))
        let httpURL = try #require(URL(string: "http://example.com/v1/feedback"))
        let malformedURL = try #require(URL(string: "not a url"))
        let invalidEndpoints: [URL] = [userInfoURL, innerWhitespaceURL, emptyHostURL, noHostURL, httpURL, malformedURL]
        for endpoint in invalidEndpoints {
            let config = FeedbackDuckConfig(appId: "demo-ios", appName: "Demo", endpoint: endpoint)
            FeedbackDuck.configure(
                config,
                store: FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore()),
                transport: transport,
                defaults: defaults,
                diagnostics: Self.fixedDiagnostics,
                betaCheck: { false }
            )
            #expect(FeedbackDuck.runtime == nil)
        }
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test("Invalid reconfigure stops sends to the previous endpoint")
    func invalidReconfigureStopsSends() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let defaults = Self.makeSuiteDefaults("reconfigure")
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let pending = FeedbackReport(
            appId: "demo-ios",
            reportId: "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "Saved earlier",
            email: nil,
            diagnostics: Self.fixedDiagnostics
        )
        try await store.saveDraft(pending)
        try await store.recordResult(.retry(retryAfter: 60), reportId: pending.reportId)

        let transport = FakeTransport(responses: [FakeTransport.http(status: 500, body: "{}")])
        let validConfig = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .off,
            shake: .off
        )
        FeedbackDuck.configure(
            validConfig,
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        try await Task.sleep(for: .milliseconds(500))
        let callsAfterValid = transport.recordedRequests().count
        #expect(callsAfterValid == 1)

        let invalidEndpoint = try #require(URL(string: "http://example.com/v1/feedback"))
        let invalidConfig = FeedbackDuckConfig(appId: "demo-ios", appName: "Demo", endpoint: invalidEndpoint)
        FeedbackDuck.configure(
            invalidConfig,
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        #expect(FeedbackDuck.runtime == nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(transport.recordedRequests().count == callsAfterValid)
    }

    @Test("Invalid reconfigure cancels a pending startup retry before it sends")
    func invalidReconfigureCancelsPendingStartupRetry() async throws {
        await GlobalRuntimeTestLock.acquire()
        defer { GlobalRuntimeTestLock.release() }
        let defaults = Self.makeSuiteDefaults("reconfigure-pending")
        let store = FeedbackDuckDraftStore(files: FeedbackDuckMemoryStore())
        let pending = FeedbackReport(
            appId: "demo-ios",
            reportId: "7a1c2b3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: "Saved earlier",
            email: nil,
            diagnostics: Self.fixedDiagnostics
        )
        try await store.saveDraft(pending)
        try await store.recordResult(.retry(retryAfter: 60), reportId: pending.reportId)
        let transport = FakeTransport(responses: [FakeTransport.http(status: 201, body: "{}")])
        let validConfig = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            bubble: .off,
            shake: .off
        )
        // The startup retry task is scheduled but has not run yet: no await between the two calls.
        FeedbackDuck.configure(
            validConfig,
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        let invalidEndpoint = try #require(URL(string: "http://example.com/v1/feedback"))
        FeedbackDuck.configure(
            FeedbackDuckConfig(appId: "demo-ios", appName: "Demo", endpoint: invalidEndpoint),
            store: store,
            transport: transport,
            defaults: defaults,
            diagnostics: Self.fixedDiagnostics,
            betaCheck: { false }
        )
        #expect(FeedbackDuck.runtime == nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(transport.recordedRequests().isEmpty)
    }
}
