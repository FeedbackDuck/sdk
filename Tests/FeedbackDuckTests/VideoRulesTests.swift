@testable import FeedbackDuck
import Foundation
import Testing

// MARK: - Rules and size guard

@Suite("Screen Video Rules", .serialized)
struct VideoRulesTests {
    @Test("Record entry shows only for optional, private, and available")
    func recordVisibility() {
        let available = FeedbackDuckFields(video: .optional)
        #expect(
            FeedbackDuckVideoRules.canRecord(fields: available, isPublicRepo: false, isAvailable: true)
        )
        #expect(
            !FeedbackDuckVideoRules.canRecord(fields: available, isPublicRepo: true, isAvailable: true)
        )
        #expect(
            !FeedbackDuckVideoRules.canRecord(fields: .default, isPublicRepo: false, isAvailable: true)
        )
        #expect(
            !FeedbackDuckVideoRules.canRecord(fields: available, isPublicRepo: false, isAvailable: false)
        )
    }

    @Test("Long-press cancels at 6 points of movement")
    func dragThreshold() {
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 0, height: 0)))
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 5.9, height: 0)))
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 0, height: -5.9)))
        #expect(FeedbackBubbleInteraction.isDrag(CGSize(width: 6, height: 0)))
        #expect(FeedbackBubbleInteraction.isDrag(CGSize(width: 4.3, height: 4.3)))
    }

    @Test("Timer text, cap, minimum length, and 20 s trim window")
    func timingRules() {
        #expect(FeedbackDuckVideoRules.clock(durationMs: 0) == "0:00")
        #expect(FeedbackDuckVideoRules.clock(durationMs: 7400) == "0:07")
        #expect(FeedbackDuckVideoRules.clock(durationMs: 65000) == "1:05")
        #expect(FeedbackDuckVideoRules.mediaLabel(durationMs: 24000) == "Screen video (0:24)")

        #expect(!FeedbackDuckVideoRules.reachedCap(durationMs: 29999))
        #expect(FeedbackDuckVideoRules.reachedCap(durationMs: 30000))
        #expect(FeedbackDuckVideoRules.isTooShort(durationMs: 999))
        #expect(!FeedbackDuckVideoRules.isTooShort(durationMs: 1000))
        #expect(FeedbackDuckVideoRules.trimStartMs(durationMs: 30000) == 10000)
        #expect(FeedbackDuckVideoRules.trimStartMs(durationMs: 5000) == 0)
    }

    @Test("Scaled capture size keeps the aspect ratio and even dimensions")
    func scaledSize() {
        let portrait = FeedbackDuckVideoRules.scaledSize(for: CGSize(width: 1179, height: 2556))
        #expect(portrait.width == 720)
        #expect(portrait.height == 1560)
        let landscape = FeedbackDuckVideoRules.scaledSize(for: CGSize(width: 2556, height: 1179))
        #expect(landscape.width == 1560)
        #expect(landscape.height == 720)
        let odd = FeedbackDuckVideoRules.scaledSize(for: CGSize(width: 100, height: 101))
        #expect(Int(odd.width) % 2 == 0)
        #expect(Int(odd.height) % 2 == 0)
    }

    @Test("Size guard order: accept, one re-encode, then trim")
    func sizeGuard() {
        let cap = FeedbackDuckVideoRules.maximumBytes
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap, stage: .initial) == .accept)
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap + 1, stage: .initial) == .reencode)
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap, stage: .afterReencode) == .accept)
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap + 1, stage: .afterReencode) == .offerTrim)
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap, stage: .afterTrim) == .accept)
        #expect(FeedbackDuckVideoSizeGuard.decision(sizeBytes: cap + 1, stage: .afterTrim) == .reject)
    }

    @Test("Preparer re-encodes once, then offers trim, then accepts a trimmed clip")
    func preparerFlow() async throws {
        let over = try VideoTests.makeClip(sizeBytes: 5_000_000)
        let small = try VideoTests.makeClip(sizeBytes: 3_000_000)
        let transcoder = FakeVideoTranscoder()

        transcoder.fullResult = small
        let preparer = FeedbackDuckVideoPreparer(transcoder: transcoder)
        #expect(await preparer.prepare(over) == .ready(small))
        #expect(transcoder.bitrates == [FeedbackDuckVideoRules.reducedBitrate])
        #expect(transcoder.windows == [nil])

        // Still over after the re-encode: keep the smaller clip and offer the trim.
        let stillOver = try VideoTests.makeClip(sizeBytes: 5_500_000)
        transcoder.fullResult = stillOver
        #expect(await preparer.prepare(over) == .needsTrim(stillOver))

        // Trim succeeds with a small file.
        transcoder.trimResult = small
        #expect(await preparer.trim(stillOver) == .ready(small))
        #expect(transcoder.windows.last == 20000)

        // Trim still over the cap: reject.
        transcoder.trimResult = stillOver
        #expect(await preparer.trim(stillOver) == .tooLarge)

        // The small clip skips the encoder.
        let untouched = try VideoTests.makeClip(sizeBytes: 1000)
        #expect(await preparer.prepare(untouched) == .ready(untouched))
    }
}
