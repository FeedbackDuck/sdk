import Foundation

// One pending draft, one install ID. Stored in one small JSON file.
// Writes are atomic. A corrupt file is quarantined, then defaults load.
// A read error is not empty state: the store never caches it and never overwrites the file.
// Video clips live beside the JSON as sidecar files (schemaVersion 4).

/// Base64-encoded voice note persisted alongside a pending draft.
struct FeedbackDuckStoredVoiceNote: Codable, Sendable, Equatable {
    let audio: String
    let durationMs: Int
    let dictated: Bool
}

/// On-disk state. `schemaVersion` guards future changes.
struct FeedbackDuckStoredState: Codable, Sendable, Equatable {
    var schemaVersion: Int
    var installId: String
    var draft: FeedbackReport?
    var draftScreenshot: String?
    var draftVoiceNote: FeedbackDuckStoredVoiceNote?
    var draftVideoClip: FeedbackDuckStoredVideoClip?
    /// The stored draft was last `retry`. Nil for old files and for a new draft.
    var draftWasRetryable: Bool?

    static let empty = FeedbackDuckStoredState(
        schemaVersion: FeedbackDuckDraftStore.schemaVersion,
        installId: "",
        draft: nil,
        draftScreenshot: nil,
        draftVoiceNote: nil,
        draftVideoClip: nil,
        draftWasRetryable: nil
    )
}

/// Holds at most one pending report and the install ID.
actor FeedbackDuckDraftStore {
    static let schemaVersion = 4

    private let files: any FeedbackDuckFileStore
    private let clips: any FeedbackDuckDraftClipStoring
    private var cached: FeedbackDuckStoredState?
    private var readFailed = false
    private var memoryInstallId = ""

    init(files: any FeedbackDuckFileStore, clips: any FeedbackDuckDraftClipStoring = FeedbackDuckNoopDraftClips()) {
        self.files = files
        self.clips = clips
    }

    init(fileURL: URL) {
        files = FeedbackDuckFile(url: fileURL)
        clips = FeedbackDuckDraftClips(directory: FeedbackDuckDraftClips.defaultDirectory(forDraftFile: fileURL))
    }

    /// Random 16 bytes in base64url form (22 characters). Generated once.
    /// The value never appears in the UI and never reaches the issue body.
    /// It stays in memory when the write fails, so it stays stable for the session.
    func installId() -> String {
        if !memoryInstallId.isEmpty {
            return memoryInstallId
        }
        let current = loaded()
        if !current.installId.isEmpty {
            memoryInstallId = current.installId
            return current.installId
        }
        let generated = Self.makeInstallID()
        memoryInstallId = generated
        var next = current
        next.installId = generated
        try? persist(next)
        return generated
    }

    func pendingDraft() -> FeedbackReport? {
        loaded().draft
    }

    /// True when the stored file exists but the read failed.
    func hasUnreadableFile() -> Bool {
        _ = loaded()
        return readFailed
    }

    /// True when one draft exists and its last send result was retryable.
    /// The app auto-retries once on launch only when this returns true.
    func shouldAutoRetryOnLaunch() -> Bool {
        let state = loaded()
        return state.draft != nil && (state.draftWasRetryable ?? false)
    }

    /// Stores the draft. Call this before the send, so a crash cannot lose it.
    /// A new draft starts as not retryable. Call `recordResult` after the send.
    func saveDraft(_ report: FeedbackReport) throws {
        var next = try writableState()
        next.installId = currentInstallId()
        next.draft = report
        next.draftScreenshot = report.screenshotData?.base64EncodedString()
        next.draftVoiceNote = report.voiceNote.map {
            FeedbackDuckStoredVoiceNote(
                audio: $0.m4aData.base64EncodedString(),
                durationMs: $0.durationMs,
                dictated: $0.dictated
            )
        }
        let previousClip = next.draftVideoClip?.path
        next.draftVideoClip = storeVideoClip(report.videoClip)
        if let previousClip, previousClip != next.draftVideoClip?.path {
            clips.remove(previousClip)
        }
        next.draftWasRetryable = false
        try persist(next)
    }

    /// Stores whether the last send can retry without edits, only when the stored draft matches `reportId`.
    /// Call this after every send that keeps the draft.
    func recordResult(_ result: FeedbackDuckResult, reportId: String) throws {
        var next = try writableState()
        guard let draft = next.draft, draft.reportId == reportId else { return }
        next.draftWasRetryable = result.isRetryable
        try persist(next)
    }

    /// Deletes the draft only when the stored report ID matches. The install ID stays.
    func clearDraft(reportId: String) throws {
        let current = try writableState()
        guard let draft = current.draft, draft.reportId == reportId else { return }
        var next = current
        removeStoredClip(from: &next)
        next.draft = nil
        next.draftScreenshot = nil
        next.draftVoiceNote = nil
        next.draftWasRetryable = nil
        try persist(next)
    }

    /// Deletes the draft when the user taps Discard. The install ID stays.
    func discardDraft() throws {
        var next = try writableState()
        removeStoredClip(from: &next)
        next.draft = nil
        next.draftScreenshot = nil
        next.draftVoiceNote = nil
        next.draftWasRetryable = nil
        try persist(next)
    }

    /// Drops the sidecar and its stored clip after the user deletes the video in the form.
    func removeDraftVideoClip() throws {
        var next = try writableState()
        removeStoredClip(from: &next)
        if var draft = next.draft {
            draft.videoClip = nil
            next.draft = draft
        }
        try persist(next)
    }

    // MARK: - Internals

    static func makeInstallID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: UInt8.min ... UInt8.max)
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func currentInstallId() -> String {
        if !memoryInstallId.isEmpty {
            return memoryInstallId
        }
        let current = loaded()
        let value = current.installId.isEmpty ? Self.makeInstallID() : current.installId
        memoryInstallId = value
        return value
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    private struct LegacyState: Decodable {
        let draft: LegacyDraft?
    }

    private struct LegacyDraft: Decodable {
        let screenshot: String?
    }

    /// Returns the cached state. A read error returns empty state without caching.
    private func loaded() -> FeedbackDuckStoredState {
        if let cached {
            return cached
        }
        do {
            let state = try loadFromDisk()
            cached = state
            return state
        } catch {
            readFailed = true
            return .empty
        }
    }

    private func writableState() throws -> FeedbackDuckStoredState {
        let state = loaded()
        guard !readFailed else { throw FeedbackDuckStoreError.unreadableFile }
        return state
    }

    private func loadFromDisk() throws -> FeedbackDuckStoredState {
        guard let data = try files.read() else {
            return .empty
        }
        let header: SchemaHeader
        do {
            header = try JSONDecoder().decode(SchemaHeader.self, from: data)
        } catch {
            try? files.quarantine()
            return .empty
        }
        if header.schemaVersion > Self.schemaVersion {
            throw FeedbackDuckStoreError.unreadableFile
        }
        guard
            header.schemaVersion >= 1,
            header.schemaVersion <= Self.schemaVersion,
            var decoded = try? JSONDecoder().decode(FeedbackDuckStoredState.self, from: data),
            Self.isInstallIDValid(decoded.installId) || decoded.installId.isEmpty
        else {
            try? files.quarantine()
            return .empty
        }
        Self.hydrateAttachments(state: &decoded, rawData: data, schemaVersion: header.schemaVersion)
        hydrateVideoClip(state: &decoded)
        return decoded
    }

    private static func hydrateAttachments(
        state: inout FeedbackDuckStoredState,
        rawData: Data,
        schemaVersion: Int
    ) {
        guard var draft = state.draft else { return }
        if let encoded = state.draftScreenshot, let data = Data(base64Encoded: encoded) {
            draft.screenshotData = data
        } else if schemaVersion <= 2 {
            let legacy = try? JSONDecoder().decode(LegacyState.self, from: rawData)
            if let encoded = legacy?.draft?.screenshot, let data = Data(base64Encoded: encoded) {
                draft.screenshotData = data
                state.draftScreenshot = encoded
            }
        }
        if let note = state.draftVoiceNote, let data = Data(base64Encoded: note.audio) {
            draft.voiceNote = VoiceNote(m4aData: data, durationMs: note.durationMs, dictated: note.dictated)
        }
        state.draft = draft
    }

    /// A missing sidecar file drops the clip silently.
    private func hydrateVideoClip(state: inout FeedbackDuckStoredState) {
        guard var draft = state.draft, let stored = state.draftVideoClip, let url = clips.url(for: stored.path) else {
            state.draftVideoClip = nil
            return
        }
        draft.videoClip = VideoClip(
            fileURL: url,
            durationMs: stored.durationMs,
            sizeBytes: stored.sizeBytes,
            hasAudio: stored.hasAudio ?? false
        )
        state.draft = draft
    }

    private func storeVideoClip(_ clip: VideoClip?) -> FeedbackDuckStoredVideoClip? {
        guard let clip, let name = try? clips.store(clip.fileURL) else {
            return nil
        }
        return FeedbackDuckStoredVideoClip(
            path: name,
            durationMs: clip.durationMs,
            sizeBytes: clip.sizeBytes,
            hasAudio: clip.hasAudio
        )
    }

    private func removeStoredClip(from state: inout FeedbackDuckStoredState) {
        if let name = state.draftVideoClip?.path {
            clips.remove(name)
        }
        state.draftVideoClip = nil
    }

    private func persist(_ state: FeedbackDuckStoredState) throws {
        guard !readFailed else { throw FeedbackDuckStoreError.unreadableFile }
        var value = state
        value.schemaVersion = Self.schemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        try files.write(data)
        cached = value
    }

    static func isInstallIDValid(_ value: String) -> Bool {
        guard value.count >= 16, value.count <= 64 else { return false }
        return value.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }
}
