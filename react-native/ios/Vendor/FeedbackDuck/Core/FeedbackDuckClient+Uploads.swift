import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One file of a report that goes to R2 before the report itself.
struct MediaUpload: Sendable, Equatable {
    let kind: FeedbackMediaKind
    let size: Int
    let body: FeedbackDuckUploadBody
}

/// The IDs and the earliest URL expiry of one uploads round.
struct UploadBatch: Sendable, Equatable {
    let ids: FeedbackMediaIDs
    let expiresAt: Date
}

/// What one PUT status means for the client.
enum PutDecision: Sendable, Equatable {
    /// 200, 201, 204, or 412 (the object is already there).
    case done
    /// 403: the URL expired or does not match the bytes.
    case expired
    /// 5xx: try the same URL again.
    case retryAgain
    /// A status outside the contract.
    case failure(FeedbackDuckResult)
}

extension FeedbackDuckClient {
    /// Pure status mapping of one media PUT.
    static func putDecision(status: Int) -> PutDecision {
        switch status {
        case 200, 201, 204, 412:
            .done
        case 403:
            .expired
        case 500 ..< 600:
            .retryAgain
        default:
            .failure(.unexpected(status: status))
        }
    }
}

/// Outcome of one uploads step: a value, or the result to hand back to the caller.
enum UploadStep<Value: Sendable>: Sendable {
    case value(Value)
    case failure(FeedbackDuckResult)
}

/// Outcome of all PUTs of one round.
struct PutRound: Sendable, Equatable {
    var expired: [FeedbackMediaKind] = []
    var retry = false
    var failure: FeedbackDuckResult?
}

extension FeedbackDuckClient {
    /// Local checks that run before any network call, one cap per kind.
    static func mediaValidationFailure(for report: FeedbackReport) -> FeedbackDuckResult? {
        guard report.encodedSize() <= FeedbackDuckContract.maximumBodyBytes else {
            return .tooLarge
        }
        if let screenshot = report.screenshotData {
            guard !screenshot.isEmpty, screenshot.count <= FeedbackDuckContract.maximumScreenshotBytes else {
                return .tooLarge
            }
        }
        if let voiceNote = report.voiceNote {
            guard voiceNote.m4aData.count <= FeedbackDuckContract.maximumAudioBytes else {
                return .tooLarge
            }
            guard !voiceNote.m4aData.isEmpty,
                  voiceNote.durationMs > 0,
                  voiceNote.durationMs <= FeedbackDuckContract.maximumAudioDurationMs
            else {
                return .rejected(field: "audio")
            }
        }
        if let videoClip = report.videoClip {
            guard videoClip.sizeBytes > 0, videoClip.sizeBytes <= FeedbackDuckContract.maximumVideoBytes else {
                return .tooLarge
            }
            guard videoClip.durationMs > 0,
                  videoClip.durationMs <= FeedbackDuckContract.maximumVideoDurationMs
            else {
                return .rejected(field: "video")
            }
        }
        return nil
    }

    /// The media payloads in wire order: screenshot, audio, video.
    static func mediaUploads(for report: FeedbackReport) -> [MediaUpload] {
        var uploads: [MediaUpload] = []
        if let screenshot = report.screenshotData, !screenshot.isEmpty {
            uploads.append(MediaUpload(kind: .screenshot, size: screenshot.count, body: .data(screenshot)))
        }
        if let voiceNote = report.voiceNote, !voiceNote.m4aData.isEmpty {
            uploads.append(MediaUpload(kind: .audio, size: voiceNote.m4aData.count, body: .data(voiceNote.m4aData)))
        }
        if let videoClip = report.videoClip, videoClip.sizeBytes > 0 {
            uploads.append(MediaUpload(kind: .video, size: videoClip.sizeBytes, body: .file(videoClip.fileURL)))
        }
        return uploads
    }

    /// Uploads every media file and returns the IDs. One extra round covers a PUT 403.
    func uploadAll(
        _ report: FeedbackReport,
        uploads: [MediaUpload],
        onVideoProgress: (@Sendable (Double) -> Void)?
    ) async -> UploadStep<UploadBatch> {
        let targets: [FeedbackUploadTarget]
        switch await requestUploads(report, kinds: uploads.map(\.kind)) {
        case let .value(list):
            targets = list
        case let .failure(result):
            return .failure(result)
        }

        var known = Dictionary(uniqueKeysWithValues: targets.map { ($0.kind, $0) })
        var expiresAt = targets.map(\.expiresAt).min() ?? now()

        let first = await putRound(targets, uploads: uploads, onVideoProgress: onVideoProgress)
        if let failure = first.failure {
            return .failure(failure)
        }
        if first.retry {
            return .failure(.retry(retryAfter: nil))
        }

        if !first.expired.isEmpty {
            // A 403 means the URL expired or does not match. Ask once for those kinds only.
            switch await refreshExpired(
                report,
                kinds: first.expired,
                uploads: uploads,
                onVideoProgress: onVideoProgress
            ) {
            case let .value(fresh):
                for target in fresh {
                    known[target.kind] = target
                    expiresAt = min(expiresAt, target.expiresAt)
                }
            case let .failure(result):
                return .failure(result)
            }
        }

        var ids = FeedbackMediaIDs()
        for upload in uploads {
            guard let target = known[upload.kind] else {
                return .failure(.retry(retryAfter: nil))
            }
            ids[upload.kind] = target.id
        }
        return .value(UploadBatch(ids: ids, expiresAt: expiresAt))
    }

    /// One more uploads call and one more PUT round for the kinds that got a 403.
    private func refreshExpired(
        _ report: FeedbackReport,
        kinds: [FeedbackMediaKind],
        uploads: [MediaUpload],
        onVideoProgress: (@Sendable (Double) -> Void)?
    ) async -> UploadStep<[FeedbackUploadTarget]> {
        let fresh: [FeedbackUploadTarget]
        switch await requestUploads(report, kinds: kinds) {
        case let .value(list):
            fresh = list
        case let .failure(result):
            return .failure(result)
        }
        let retryUploads = uploads.filter { kinds.contains($0.kind) }
        let second = await putRound(fresh, uploads: retryUploads, onVideoProgress: onVideoProgress)
        if let failure = second.failure {
            return .failure(failure)
        }
        if second.retry || !second.expired.isEmpty {
            return .failure(.retry(retryAfter: nil))
        }
        return .value(fresh)
    }

    /// `POST /v2/uploads`. Returns one target per requested kind.
    func requestUploads(
        _ report: FeedbackReport,
        kinds: [FeedbackMediaKind]
    ) async -> UploadStep<[FeedbackUploadTarget]> {
        let files = Self.mediaUploads(for: report)
            .filter { kinds.contains($0.kind) }
            .map { FeedbackUploadFile(kind: $0.kind, size: $0.size) }
        let body: Data
        do {
            body = try JSONEncoder().encode(
                FeedbackUploadsRequest(
                    appId: report.appId,
                    reportId: report.reportId,
                    installId: report.installId,
                    files: files
                )
            )
        } catch {
            return .failure(.encodingFailed)
        }

        var request = URLRequest(
            url: Self.uploadsURL(from: endpoint),
            timeoutInterval: timeout ?? FeedbackDuckContract.mediaUploadTimeout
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
            return .failure(.retry(retryAfter: nil))
        }
        return Self.uploadsOutcome(
            status: response.statusCode,
            retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
            body: data,
            requested: kinds
        )
    }

    static func uploadsOutcome(
        status: Int,
        retryAfter: String?,
        body: Data,
        requested: [FeedbackMediaKind]
    ) -> UploadStep<[FeedbackUploadTarget]> {
        if status == 201 {
            guard let decoded = try? JSONDecoder().decode(FeedbackUploadsResponse.self, from: body) else {
                return .failure(.unexpected(status: status))
            }
            let targets = decoded.uploads.filter { requested.contains($0.kind) }
            let coversRequest = requested.allSatisfy { kind in
                targets.contains { $0.kind == kind }
            }
            guard coversRequest, targets.allSatisfy(\.isUsable) else {
                return .failure(.unexpected(status: status))
            }
            return .value(targets)
        }
        switch status {
        case 400:
            let kind = errorCode(from: body).flatMap { field(in: $0, prefix: "invalid:") }
            return .failure(.rejected(field: kind))
        case 403:
            return .failure(.disabled)
        case 429:
            return .failure(.retry(retryAfter: seconds(from: retryAfter) ?? FeedbackDuckContract.defaultRetryAfter))
        case 500 ..< 600:
            if status == 503, errorCode(from: body) == "uploads_not_configured" {
                return .failure(.mediaUnavailable)
            }
            return .failure(.retry(retryAfter: nil))
        default:
            return .failure(.unexpected(status: status))
        }
    }

    /// Runs every PUT of one round in parallel.
    func putRound(
        _ targets: [FeedbackUploadTarget],
        uploads: [MediaUpload],
        onVideoProgress: (@Sendable (Double) -> Void)?
    ) async -> PutRound {
        var bodies: [FeedbackMediaKind: FeedbackDuckUploadBody] = [:]
        for upload in uploads {
            bodies[upload.kind] = upload.body
        }
        var decisions: [FeedbackMediaKind: PutDecision] = [:]
        await withTaskGroup(of: (FeedbackMediaKind, PutDecision).self) { group in
            for target in targets {
                guard let body = bodies[target.kind] else { continue }
                let progress = target.kind == .video ? onVideoProgress : nil
                let client = self
                group.addTask {
                    await (target.kind, client.put(target, body: body, onProgress: progress))
                }
            }
            for await (kind, decision) in group {
                decisions[kind] = decision
            }
        }

        var round = PutRound()
        for upload in uploads {
            switch decisions[upload.kind] {
            case .none, .retryAgain:
                round.retry = true
            case .done:
                break
            case .expired:
                round.expired.append(upload.kind)
            case let .failure(result):
                round.failure = round.failure ?? result
            }
        }
        return round
    }

    /// One PUT with the signed headers. At most 3 attempts for a network error or a 5xx.
    func put(
        _ target: FeedbackUploadTarget,
        body: FeedbackDuckUploadBody,
        onProgress: (@Sendable (Double) -> Void)?
    ) async -> PutDecision {
        var attempt = 0
        while true {
            var request = URLRequest(url: target.url, timeoutInterval: target.kind.uploadTimeout)
            request.httpMethod = target.method
            for (name, value) in target.headers where name.lowercased() != "content-length" {
                request.setValue(value, forHTTPHeaderField: name)
            }

            var status: Int?
            do {
                let (_, response) = try await transport.upload(for: request, body: body, onProgress: onProgress)
                status = response.statusCode
            } catch {
                // Network error or timeout. The bytes may still arrive later.
                status = nil
            }

            let decision = status.map(Self.putDecision(status:)) ?? .retryAgain
            switch decision {
            case .done, .expired:
                return decision
            case let .failure(result):
                return .failure(result)
            case .retryAgain:
                break
            }

            attempt += 1
            guard attempt < 3 else { return .retryAgain }
            let backoff: TimeInterval = attempt == 1 ? 1 : 3
            guard now().addingTimeInterval(backoff) < target.expiresAt else { return .retryAgain }
            await sleepFor(backoff)
        }
    }
}
