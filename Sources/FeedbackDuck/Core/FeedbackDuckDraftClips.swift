import Foundation

/// Relative path and sizes of the draft's video sidecar. The bytes stay in a `.mp4`.
struct FeedbackDuckStoredVideoClip: Codable, Sendable, Equatable {
    let path: String
    let durationMs: Int
    let sizeBytes: Int
    /// Optional so older v4 drafts decode without audio as `nil` (treated as `false`).
    let hasAudio: Bool?
}

/// Seam for the draft's media folder so tests never touch the file system.
protocol FeedbackDuckDraftClipStoring: Sendable {
    /// Copies a clip into the draft folder and returns its file name.
    /// Nil when the clip cannot be stored.
    func store(_ source: URL) throws -> String?
    /// Absolute URL of a stored clip, or nil when the file is gone.
    func url(for name: String) -> URL?
    func remove(_ name: String)
}

/// Sidecar folder next to the draft JSON. `.mp4` files are excluded from backup.
struct FeedbackDuckDraftClips: FeedbackDuckDraftClipStoring {
    let directory: URL

    /// `Application Support/FeedbackDuck/FeedbackDuckMedia`.
    static func defaultDirectory(forDraftFile fileURL: URL) -> URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("FeedbackDuckMedia", isDirectory: true)
    }

    func store(_ source: URL) throws -> String? {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let sourceURL = source.standardizedFileURL
        // A clip that already sits in the draft folder keeps its name.
        if sourceURL.deletingLastPathComponent() == directory.standardizedFileURL {
            return sourceURL.lastPathComponent
        }
        let name = "\(UUID().uuidString.lowercased()).mp4"
        let target = directory.appendingPathComponent(name, isDirectory: false)
        // Copy, not move: the report still points at the source file for this send.
        try manager.copyItem(at: source, to: target)
        try? FeedbackDuckFile.excludeFromBackup(target)
        return name
    }

    func url(for name: String) -> URL? {
        guard Self.isSafeFileName(name) else { return nil }
        let url = directory.appendingPathComponent(name, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func remove(_ name: String) {
        guard Self.isSafeFileName(name) else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name, isDirectory: false))
    }

    private static func isSafeFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && !name.contains("/") && !name.contains("\\") && !name.contains("..")
    }
}

/// No-op clip store. Tests that do not use video keep the plain initializer.
struct FeedbackDuckNoopDraftClips: FeedbackDuckDraftClipStoring {
    func store(_: URL) throws -> String? {
        nil
    }

    func url(for _: String) -> URL? {
        nil
    }

    func remove(_: String) {}
}
