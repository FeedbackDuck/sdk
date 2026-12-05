import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Small seam over `URLSession` so tests never touch the network.
protocol FeedbackDuckTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production transport. Uses the shared session, Apple TLS, and never follows redirects.
struct URLSessionFeedbackDuckTransport: FeedbackDuckTransport, @unchecked Sendable {
    private let session: URLSession
    private let redirectBlocker = RedirectBlockingDelegate()

    init(session: URLSession = .shared) {
        self.session = session
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: redirectBlocker)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

private final class RedirectBlockingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Sends one report to the feedback relay. It never logs the payload.
struct FeedbackDuckClient: Sendable {
    private let transport: any FeedbackDuckTransport
    private let endpoint: URL
    private let timeout: TimeInterval?

    init(
        transport: any FeedbackDuckTransport = URLSessionFeedbackDuckTransport(),
        endpoint: URL,
        timeout: TimeInterval? = nil
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.timeout = timeout
    }

    /// The exact body that `send` puts on the wire. Tests assert on this value.
    func payload(for report: FeedbackReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(report)
    }

    /// Sends one report. Returns a result for every status code. It never throws.
    /// The caller deletes the draft only when `result.isDelivered` is true.
    func send(_ report: FeedbackReport) async -> FeedbackDuckResult {
        guard report.textEncodedSize() <= FeedbackDuckContract.maximumBodyBytes else {
            return .tooLarge
        }
        if let screenshot = report.screenshot {
            guard
                let decoded = Data(base64Encoded: screenshot),
                !decoded.isEmpty,
                decoded.count <= FeedbackDuckContract.maximumScreenshotBytes
            else {
                return .tooLarge
            }
        }

        let body: Data
        do {
            body = try payload(for: report)
        } catch {
            return .encodingFailed
        }

        let requestTimeout = timeout ?? (
            report.screenshot != nil
                ? FeedbackDuckContract.screenshotTimeout
                : FeedbackDuckContract.defaultTimeout
        )
        var request = URLRequest(url: endpoint, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("feedback-duck/\(FeedbackDuckContract.version)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            // No network, a timeout, or missing permission. All are retryable.
            return .retry(retryAfter: nil)
        }

        return Self.result(
            status: response.statusCode,
            retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
            body: data,
            reportId: report.reportId
        )
    }

    static func result(status: Int, retryAfter: String?, body: Data, reportId: String) -> FeedbackDuckResult {
        switch status {
        case 200 ..< 300:
            .delivered(reportId: reportId, issueURL: successBody(from: body)?.issueUrl)
        case 400:
            .rejected(field: invalidField(from: body))
        case 403:
            .disabled
        case 413:
            .tooLarge
        case 429:
            .retry(retryAfter: seconds(from: retryAfter) ?? FeedbackDuckContract.defaultRetryAfter)
        case 500 ..< 600:
            .retry(retryAfter: nil)
        default:
            .unexpected(status: status)
        }
    }

    private struct SuccessBody: Decodable {
        let issueUrl: String?
    }

    private struct ErrorBody: Decodable {
        let error: String?
    }

    private static func successBody(from body: Data) -> SuccessBody? {
        try? JSONDecoder().decode(SuccessBody.self, from: body)
    }

    private static func invalidField(from body: Data) -> String? {
        guard
            let error = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error,
            error.hasPrefix("invalid:")
        else { return nil }
        let field = String(error.dropFirst("invalid:".count))
        return field.isEmpty ? nil : field
    }

    static func seconds(from header: String?) -> TimeInterval? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        // HTTP delay-seconds is a whole number. Reject fractions and negatives.
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return TimeInterval(value)
    }
}
