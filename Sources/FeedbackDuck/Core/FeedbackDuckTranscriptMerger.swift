import Foundation

/// Pure helpers for merging dictated text into existing message content and formatting voice durations.
enum FeedbackDuckTranscriptMerger {
    /// Merges live or final transcript text onto text the user already typed before recording.
    static func merge(transcript: String, into prefix: String) -> String {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else {
            return prefix
        }
        guard !prefix.isEmpty else {
            return cleanTranscript
        }
        if let last = prefix.last, last.isWhitespace || last.isNewline {
            return prefix + cleanTranscript
        }
        return prefix + " " + cleanTranscript
    }

    /// Appends a finalized speech segment onto previously finalized text.
    static func appendFinalized(_ segment: String, to existing: String) -> String {
        let cleanSegment = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSegment.isEmpty else {
            return existing
        }
        guard !existing.isEmpty else {
            return cleanSegment
        }
        if let last = existing.last, last.isWhitespace || last.isNewline {
            return existing + cleanSegment
        }
        return existing + " " + cleanSegment
    }

    /// Combines finalized speech segments with the active volatile segment.
    static func joinSegments(finalized: String, volatile: String) -> String {
        appendFinalized(volatile, to: finalized)
    }

    /// Formats whole seconds as `M:SS` (for example `0:00`, `1:05`, `2:00`).
    static func formatDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remaining = clamped % 60
        return String(format: "%d:%02d", minutes, remaining)
    }

    /// Formats milliseconds as `M:SS`, showing at least `0:01` for non-zero recordings.
    static func formatDuration(durationMs: Int) -> String {
        let clampedMs = max(0, durationMs)
        let seconds = clampedMs > 0 ? max(1, (clampedMs + 500) / 1000) : 0
        return formatDuration(seconds: seconds)
    }

    /// Localized spoken duration for VoiceOver labels.
    static func voiceOverDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return Duration.seconds(clamped).formatted(
            .units(allowed: [.minutes, .seconds], width: .wide)
        )
    }

    /// Localized spoken duration from milliseconds for VoiceOver labels.
    static func voiceOverDuration(durationMs: Int) -> String {
        let clampedMs = max(0, durationMs)
        let seconds = clampedMs > 0 ? max(1, (clampedMs + 500) / 1000) : 0
        return voiceOverDuration(seconds: seconds)
    }
}
