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

        let withAudio = FeedbackDuckFields(video: .optional, videoAudio: true)
        #expect(!FeedbackDuckVideoRules.wantsMicAudio(fields: available, isPublicRepo: false))
        #expect(FeedbackDuckVideoRules.wantsMicAudio(fields: withAudio, isPublicRepo: false))
        #expect(!FeedbackDuckVideoRules.wantsMicAudio(fields: withAudio, isPublicRepo: true))
        #expect(
            !FeedbackDuckVideoRules.wantsMicAudio(fields: FeedbackDuckFields(videoAudio: true), isPublicRepo: false)
        )

        let publicConfig = FeedbackDuckConfig(
            appId: "demo-ios",
            appName: "Demo",
            endpoint: TestSupport.endpoint,
            publicRepo: FeedbackDuckPublicRepo(slug: "owner/repo"),
            fields: withAudio
        )
        #expect(publicConfig.effectiveFields.video == .off)
        #expect(!publicConfig.effectiveFields.videoAudio)
    }

    @Test("Long-press cancels at 6 points of movement and suppresses drag after firing")
    func dragThreshold() {
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 0, height: 0)))
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 5.9, height: 0)))
        #expect(!FeedbackBubbleInteraction.isDrag(CGSize(width: 0, height: -5.9)))
        #expect(FeedbackBubbleInteraction.isDrag(CGSize(width: 6, height: 0)))
        #expect(FeedbackBubbleInteraction.isDrag(CGSize(width: 4.3, height: 4.3)))
        #expect(FeedbackBubbleInteraction.shouldStartDrag(CGSize(width: 8, height: 0), didFireLongPress: false))
        #expect(!FeedbackBubbleInteraction.shouldStartDrag(CGSize(width: 8, height: 0), didFireLongPress: true))
    }

    @Test("Bubble touch state handles tap, drag, long-press suppression, and system cancellation")
    func bubbleTouchStateTransitions() {
        // Plain tap without long-press firing.
        var tapState = FeedbackBubbleTouchState()
        let tapStart = tapState.handleChanged(translation: .zero, canStartRecording: true)
        let tapEnd = tapState.handleEnded()
        let tapCancelAfterEnd = tapState.handleCancelled()
        #expect(tapStart == .startLongPress)
        #expect(tapEnd == .tap)
        #expect(!tapCancelAfterEnd)

        // Drag cancels long-press and prevents late timer fire.
        var dragState = FeedbackBubbleTouchState()
        let dragStart = dragState.handleChanged(translation: .zero, canStartRecording: true)
        let dragMove = dragState.handleChanged(translation: CGSize(width: 8, height: 0), canStartRecording: true)
        let lateFire = dragState.handleLongPressFired()
        let dragEnd = dragState.handleEnded()
        #expect(dragStart == .startLongPress)
        #expect(dragMove == .beginDrag)
        #expect(!lateFire)
        #expect(dragEnd == .finishDrag)

        // Long-press suppresses later drag and tap on normal end.
        var longPressState = FeedbackBubbleTouchState()
        let lpStart = longPressState.handleChanged(translation: .zero, canStartRecording: true)
        let lpFired = longPressState.handleLongPressFired()
        let lpMove = longPressState.handleChanged(translation: CGSize(width: 12, height: 0), canStartRecording: true)
        let lpEnd = longPressState.handleEnded()
        #expect(lpStart == .startLongPress)
        #expect(lpFired)
        #expect(lpMove == .none)
        #expect(lpEnd == .none)

        // System alert cancels gesture (no onEnded) or resets before onEnded: never taps, next hold works.
        var cancelledState = FeedbackBubbleTouchState()
        let cancelStart = cancelledState.handleChanged(translation: .zero, canStartRecording: true)
        let cancelFired = cancelledState.handleLongPressFired()
        let didCancel = cancelledState.handleCancelled()
        let endAfterCancel = cancelledState.handleEnded()
        let nextHold = cancelledState.handleChanged(translation: .zero, canStartRecording: true)
        #expect(cancelStart == .startLongPress)
        #expect(cancelFired)
        #expect(didCancel)
        #expect(endAfterCancel == .none)
        #expect(nextHold == .startLongPress)
    }

    @Test("SwiftUI .feedbackDuck() modifier passes recording config and callback to bubble overlay")
    @MainActor
    func hostModifierPassesRecordingWiring() async throws {
        let suite = "feedback-duck-host-modifier-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let recorder = FakeVideoRecorder()
        let draftURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("feedback-duck-host-modifier-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: draftURL) }
        let runtime = FeedbackDuckRuntime(
            config: FeedbackDuckConfig(
                appId: "demo-ios",
                appName: "Demo",
                endpoint: TestSupport.endpoint,
                fields: FeedbackDuckFields(video: .optional)
            ),
            state: FeedbackDuckState(bubbleEnabled: true),
            store: FeedbackDuckDraftStore(fileURL: draftURL),
            client: FeedbackDuckClient(
                transport: FakeTransport(responses: []),
                endpoint: TestSupport.endpoint
            ),
            preferences: FeedbackDuckPreferences(defaults: defaults),
            diagnostics: UploadFixtures.diagnostics,
            betaCheck: { false },
            videoRecorder: recorder,
            videoTranscoder: FakeVideoTranscoder()
        )

        let bubble = FeedbackDuckHostModifier.makeBubbleOverlay(runtime: runtime)
        #expect(bubble.canStartRecording)
        #expect(bubble.recordLabel == runtime.strings.string(for: "feedback.video.record"))
        #expect(bubble.onRecord != nil)

        bubble.onRecord?()
        #expect(await waitUntil { recorder.startCalls == 1 })
        runtime.videoSession.cancel()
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

    @Test("The abandoned-clip sweep keeps clips younger than 60 s, the same as Android")
    func sweepKeepsFreshClips() throws {
        let fresh = try VideoTests.makeClip()
        let old = try VideoTests.makeClip()
        defer { FeedbackDuckVideoFiles.removeIfTemporary(fresh.fileURL) }
        let oldDate = Date().addingTimeInterval(-(FeedbackDuckVideoFiles.abandonedAge + 60))
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: old.fileURL.path)

        FeedbackDuckVideoFiles.removeAbandonedTemporaryClips()

        #expect(FileManager.default.fileExists(atPath: fresh.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: old.fileURL.path))
    }
}
