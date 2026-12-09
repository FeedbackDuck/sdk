import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Body of one media PUT: bytes in memory, or a file that stays on disk.
enum FeedbackDuckUploadBody: Sendable, Equatable {
    case data(Data)
    case file(URL)
}

/// Small seam over `URLSession` so tests never touch the network.
protocol FeedbackDuckTransport: Sendable {
    /// One request with a body the caller already built.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// One media PUT. `onProgress` reports a 0.0...1.0 fraction.
    func upload(
        for request: URLRequest,
        body: FeedbackDuckUploadBody,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (Data, HTTPURLResponse)
}

extension FeedbackDuckTransport {
    /// Default: one shot request with the bytes in the body.
    /// A fake that implements only `data(for:)` still gets a working PUT.
    func upload(
        for request: URLRequest,
        body: FeedbackDuckUploadBody,
        onProgress _: (@Sendable (Double) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        var request = request
        switch body {
        case let .data(data):
            request.httpBody = data
        case let .file(url):
            request.httpBody = try Data(contentsOf: url, options: .mappedIfSafe)
        }
        return try await data(for: request)
    }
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

    func upload(
        for request: URLRequest,
        body: FeedbackDuckUploadBody,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        let delegate = UploadTaskDelegate(onProgress: onProgress)
        let data: Data
        let response: URLResponse
        switch body {
        case let .data(bytes):
            (data, response) = try await session.upload(for: request, from: bytes, delegate: delegate)
        case let .file(url):
            (data, response) = try await session.upload(for: request, fromFile: url, delegate: delegate)
        }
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

/// Blocks redirects and reports the body bytes that the URL stack has sent.
private final class UploadTaskDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    /// At most 10 progress calls per second.
    private static let minimumInterval: TimeInterval = 0.1

    private let onProgress: (@Sendable (Double) -> Void)?
    private let lock = NSLock()
    private var lastEmit: Date = .distantPast

    init(onProgress: (@Sendable (Double) -> Void)?) {
        self.onProgress = onProgress
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didSendBodyData _: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard let onProgress, totalBytesExpectedToSend > 0 else { return }
        let fraction = min(1, max(0, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        guard shouldEmit(fraction) else { return }
        onProgress(fraction)
    }

    private func shouldEmit(_ fraction: Double) -> Bool {
        let now = Date()
        return lock.withLock {
            guard fraction >= 1 || now.timeIntervalSince(lastEmit) >= Self.minimumInterval else {
                return false
            }
            lastEmit = now
            return true
        }
    }
}

/// Sends one report to the feedback relay. It never logs the payload.
struct FeedbackDuckClient: Sendable {
    let transport: any FeedbackDuckTransport
    let endpoint: URL
    let timeout: TimeInterval?
    let cache: FeedbackDuckUploadCache
    let now: @Sendable () -> Date
    let sleepFor: @Sendable (TimeInterval) async -> Void

    init(
        transport: any FeedbackDuckTransport = URLSessionFeedbackDuckTransport(),
        endpoint: URL,
        timeout: TimeInterval? = nil,
        cache: FeedbackDuckUploadCache = .shared,
        now: @escaping @Sendable () -> Date = { Date() },
        sleepFor: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
            guard seconds > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.timeout = timeout
        self.cache = cache
        self.now = now
        self.sleepFor = sleepFor
    }

    static func feedbackURL(from endpoint: URL) -> URL {
        pathURL(from: endpoint, suffix: "/v2/feedback")
    }

    static func uploadsURL(from endpoint: URL) -> URL {
        pathURL(from: endpoint, suffix: "/v2/uploads")
    }

    private static func pathURL(from endpoint: URL, suffix: String) -> URL {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return endpoint.appendingPathComponent(suffix)
        }
        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if !path.hasSuffix(suffix) {
            path += suffix
        }
        components.path = path
        return components.url ?? endpoint
    }

    /// The exact JSON body that `send` posts to `/v2/feedback`.
    func payload(for report: FeedbackReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(report)
    }

    /// Sends one report. Returns a result for every status code. It never throws.
    /// The caller deletes the draft only when `result.isDelivered` is true.
    func send(
        _ report: FeedbackReport,
        onVideoProgress: (@Sendable (Double) -> Void)? = nil
    ) async -> FeedbackDuckResult {
        if let failure = Self.mediaValidationFailure(for: report) {
            return failure
        }
        let uploads = Self.mediaUploads(for: report)
        guard !uploads.isEmpty else {
            return await post(report, media: nil).result
        }
        return await sendWithUploads(report, uploads: uploads, onVideoProgress: onVideoProgress)
    }

    /// Sends the report with media: reuse, upload, post, then recover at most once.
    private func sendWithUploads(
        _ report: FeedbackReport,
        uploads: [MediaUpload],
        onVideoProgress: (@Sendable (Double) -> Void)?
    ) async -> FeedbackDuckResult {
        var ids = FeedbackMediaIDs()
        var needsUpload = true
        let cached = await cache.entry(for: report.reportId, now: now())
        let cacheCoversAllKinds = cached.map { entry in
            uploads.allSatisfy { entry.ids[$0.kind] != nil }
        } ?? false
        if let cached, cacheCoversAllKinds {
            ids = cached.ids
            needsUpload = false
        }

        // One recovery round: a PUT 403 or a report `400 missing:<kind>` costs
        // at most one more uploads call for the whole send.
        var recoveryUsed = false
        while true {
            if needsUpload {
                switch await uploadAll(report, uploads: uploads, onVideoProgress: onVideoProgress) {
                case let .value(batch):
                    ids = batch.ids
                    await cache.store(
                        FeedbackDuckUploadCache.Entry(ids: batch.ids, expiresAt: batch.expiresAt),
                        for: report.reportId
                    )
                    needsUpload = false
                case let .failure(result):
                    return await finish(result, reportId: report.reportId)
                }
            }

            let outcome = await post(report, media: ids.isEmpty ? nil : ids)
            let missingKind = outcome.missingKind
            if missingKind != nil {
                guard !recoveryUsed else {
                    // The server lost the objects twice. Keep the draft.
                    return await finish(.retry(retryAfter: nil), reportId: report.reportId)
                }
                recoveryUsed = true
                await cache.remove(reportId: report.reportId)
                ids = FeedbackMediaIDs()
                needsUpload = true
                continue
            }
            return await finish(outcome.result, reportId: report.reportId)
        }
    }

    /// Posts the report JSON. `media` is nil for a report with no attachments.
    func post(_ report: FeedbackReport, media: FeedbackMediaIDs?) async -> PostOutcome {
        var wire = report
        wire.media = media
        let body: Data
        do {
            body = try payload(for: wire)
        } catch {
            return PostOutcome(result: .encodingFailed, errorCode: nil)
        }
        guard body.count <= FeedbackDuckContract.maximumBodyBytes else {
            return PostOutcome(result: .tooLarge, errorCode: nil)
        }

        var request = URLRequest(
            url: Self.feedbackURL(from: endpoint),
            timeoutInterval: timeout ?? FeedbackDuckContract.defaultTimeout
        )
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
            return PostOutcome(result: .retry(retryAfter: nil), errorCode: nil)
        }

        return PostOutcome(
            result: Self.result(
                status: response.statusCode,
                retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
                body: data,
                reportId: report.reportId
            ),
            errorCode: Self.errorCode(from: data)
        )
    }

    /// Drops the cached IDs for the terminal results, then returns the result.
    private func finish(_ result: FeedbackDuckResult, reportId: String) async -> FeedbackDuckResult {
        switch result {
        case .delivered, .rejected, .disabled, .mediaUnavailable:
            await cache.remove(reportId: reportId)
        case .retry, .tooLarge, .unexpected, .encodingFailed:
            break
        }
        return result
    }

    static func result(status: Int, retryAfter: String?, body: Data, reportId: String) -> FeedbackDuckResult {
        switch status {
        case 200 ..< 300:
            .delivered(reportId: reportId, issueURL: successBody(from: body)?.issueUrl)
        case 400:
            .rejected(field: errorCode(from: body).flatMap { field(in: $0, prefix: "invalid:") })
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

    /// The server error string, such as `invalid:screenshot` or `missing:video`.
    static func errorCode(from body: Data) -> String? {
        (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error
    }

    /// The part after `prefix` when it is not empty.
    static func field(in code: String, prefix: String) -> String? {
        guard code.hasPrefix(prefix) else { return nil }
        let value = String(code.dropFirst(prefix.count))
        return value.isEmpty ? nil : value
    }

    private static func successBody(from body: Data) -> SuccessBody? {
        try? JSONDecoder().decode(SuccessBody.self, from: body)
    }

    static func seconds(from header: String?) -> TimeInterval? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        // HTTP delay-seconds is a whole number. Reject fractions and negatives.
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return TimeInterval(value)
    }
}

/// Result of one `POST /v2/feedback`, plus the server error string when there is one.
struct PostOutcome: Sendable, Equatable {
    let result: FeedbackDuckResult
    let errorCode: String?

    /// The media kind of a `400 missing:<kind>` answer, else nil.
    var missingKind: FeedbackMediaKind? {
        guard let errorCode, let kind = FeedbackDuckClient.field(in: errorCode, prefix: "missing:") else {
            return nil
        }
        return FeedbackMediaKind(rawValue: kind)
    }
}
