import Foundation

// One pending draft, one install ID. Stored in one small JSON file.
// Writes are atomic. A corrupt file is quarantined, then defaults load.
// A read error is not empty state: the store never caches it and never overwrites the file.

/// Byte-level seam so tests use memory and the app uses a file.
protocol FeedbackDuckFileStore: Sendable {
    /// Returns nil when the file is missing. Throws when the read fails.
    func read() throws -> Data?
    func write(_ data: Data) throws
    func quarantine() throws
}

/// Atomic JSON file store in Application Support.
struct FeedbackDuckFile: FeedbackDuckFileStore {
    let url: URL

    /// Default location: `Application Support/FeedbackDuck/feedback-duck.json`.
    static func defaultURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("FeedbackDuck", isDirectory: true)
            .appendingPathComponent("feedback-duck.json", isDirectory: false)
    }

    func read() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    /// `.atomic` writes a temp file, then renames it into place.
    func write(_ data: Data) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: Self.writingOptions)
        try Self.excludeFromBackup(url)
    }

    func quarantine() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "\(url.lastPathComponent).corrupt-\(stamp)"
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: url, to: target)
    }

    /// File protection and backup exclusion, per ADR 004 section 4.
    static var writingOptions: Data.WritingOptions {
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
            [.atomic]
        #endif
    }

    static func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try target.setResourceValues(values)
    }
}

/// Thread-safe memory store for tests.
final class FeedbackDuckMemoryStore: FeedbackDuckFileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Data?
    private var quarantines = 0
    private let readError: (any Error)?
    private let writeError: (any Error)?

    init(
        initial: Data? = nil,
        readError: (any Error)? = nil,
        writeError: (any Error)? = nil
    ) {
        storage = initial
        self.readError = readError
        self.writeError = writeError
    }

    func read() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let readError {
            throw readError
        }
        return storage
    }

    func write(_ data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        if let writeError {
            throw writeError
        }
        storage = data
    }

    func quarantine() throws {
        lock.lock()
        defer { lock.unlock() }
        storage = nil
        quarantines += 1
    }

    func quarantineCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return quarantines
    }
}

/// A write that cannot run because the stored file cannot be read.
enum FeedbackDuckStoreError: Error, Equatable, Sendable {
    case unreadableFile
}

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
    /// The stored draft was last `retry`. Nil for old files and for a new draft.
    var draftWasRetryable: Bool?

    static let empty = FeedbackDuckStoredState(
        schemaVersion: FeedbackDuckDraftStore.schemaVersion,
        installId: "",
        draft: nil,
        draftScreenshot: nil,
        draftVoiceNote: nil,
        draftWasRetryable: nil
    )
}

/// Holds at most one pending report and the install ID.
actor FeedbackDuckDraftStore {
    static let schemaVersion = 3

    private let files: any FeedbackDuckFileStore
    private var cached: FeedbackDuckStoredState?
    private var readFailed = false
    private var memoryInstallId = ""

    init(files: any FeedbackDuckFileStore) {
        self.files = files
    }

    init(fileURL: URL) {
        files = FeedbackDuckFile(url: fileURL)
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
        next.draft = nil
        next.draftScreenshot = nil
        next.draftVoiceNote = nil
        next.draftWasRetryable = nil
        try persist(next)
    }

    /// Deletes the draft when the user taps Discard. The install ID stays.
    func discardDraft() throws {
        var next = try writableState()
        next.draft = nil
        next.draftScreenshot = nil
        next.draftVoiceNote = nil
        next.draftWasRetryable = nil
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
