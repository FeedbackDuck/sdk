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

    /// Returns the portion of `transcript` beyond `previous`, so edits neither duplicate nor drop dictated text.
    static func suffix(of transcript: String, beyond previous: String) -> String {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrevious = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else { return "" }
        guard !cleanPrevious.isEmpty else { return cleanTranscript }
        if cleanTranscript == cleanPrevious {
            return ""
        }

        if cleanTranscript.hasPrefix(cleanPrevious) {
            let splitIndex = cleanTranscript.index(cleanTranscript.startIndex, offsetBy: cleanPrevious.count)
            let afterPrefix = cleanTranscript[splitIndex...]
            if let first = afterPrefix.first, isBoundaryCharacter(first) {
                return trimLeadingSeparators(afterPrefix)
            }
        }

        let transcriptTokens = tokenized(cleanTranscript)
        let previousTokens = tokenized(cleanPrevious)
        var matched = 0
        while matched < previousTokens.count, matched < transcriptTokens.count {
            guard transcriptTokens[matched].normalized == previousTokens[matched].normalized else { break }
            matched += 1
        }
        if matched < previousTokens.count, matched < transcriptTokens.count {
            if transcriptTokens[matched].normalized.hasPrefix(previousTokens[matched].normalized) {
                matched += 1
            }
        }
        guard matched < transcriptTokens.count else {
            return ""
        }
        return String(cleanTranscript[transcriptTokens[matched].range.lowerBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct TranscriptToken {
        let range: Range<Substring.Index>
        let normalized: String
    }

    private static func tokenized(_ text: String) -> [TranscriptToken] {
        var tokens: [TranscriptToken] = []
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace || text[index].isNewline {
                index = text.index(after: index)
            }
            guard index < text.endIndex else { break }
            var end = index
            while end < text.endIndex, !text[end].isWhitespace, !text[end].isNewline {
                end = text.index(after: end)
            }
            let normalized = String(text[index ..< end])
                .lowercased()
                .trimmingCharacters(in: .punctuationCharacters)
            if !normalized.isEmpty {
                tokens.append(TranscriptToken(range: index ..< end, normalized: normalized))
            }
            index = end
        }
        return tokens
    }

    private static func isBoundaryCharacter(_ character: Character) -> Bool {
        character.isWhitespace || character.isNewline || isTrailingSentencePunctuation(character)
    }

    private static func isTrailingSentencePunctuation(_ character: Character) -> Bool {
        ",.!?;:…".contains(character)
    }

    private static func trimLeadingSeparators(_ text: Substring) -> String {
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            if character.isWhitespace || character.isNewline || isTrailingSentencePunctuation(character) {
                cursor = text.index(after: cursor)
            } else {
                break
            }
        }
        return String(text[cursor...]).trimmingCharacters(in: .whitespacesAndNewlines)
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
