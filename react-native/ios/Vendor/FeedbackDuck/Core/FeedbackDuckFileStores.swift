import Foundation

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
        try? FileManager.default.moveItem(at: url, to: target)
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
