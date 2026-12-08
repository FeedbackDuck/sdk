package com.eslamx.feedbackduck

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pure rules for the screen video slice. No device, no encoder, no timer. */
class FeedbackDuckScreenVideoRulesTest {
    @Test
    fun autoStopAtTheThirtySecondCap() {
        assertFalse(ScreenVideoRules.shouldAutoStop(29_999L))
        assertTrue(ScreenVideoRules.shouldAutoStop(30_000L))
        assertTrue(ScreenVideoRules.shouldAutoStop(31_500L))
        assertEquals(30_000L, ScreenVideoRules.clampedDurationMillis(45_000L))
        assertEquals(0L, ScreenVideoRules.clampedDurationMillis(-5L))
    }

    @Test
    fun clipUnderOneSecondIsDroppedAndAnEmptyFileIsDropped() {
        assertEquals(ScreenVideoOutcome.TooShort, ScreenVideoRules.outcome(999L, 2_000L))
        assertEquals(ScreenVideoOutcome.Empty, ScreenVideoRules.outcome(3_000L, 0L))
        assertEquals(ScreenVideoOutcome.Keep, ScreenVideoRules.outcome(1_000L, 1L))
        assertEquals(ScreenVideoOutcome.Keep, ScreenVideoRules.outcome(24_000L, 3_500_000L))
    }

    @Test
    fun timerShowsMinutesAndPaddedSeconds() {
        assertEquals("0:00", ScreenVideoRules.formatDuration(0L))
        assertEquals("0:09", ScreenVideoRules.formatDuration(9_400L))
        assertEquals("0:24", ScreenVideoRules.formatDuration(24_000L))
        assertEquals("1:00", ScreenVideoRules.formatDuration(60_000L))
        assertEquals("0:00", ScreenVideoRules.formatDuration(-1L))
    }

    @Test
    fun encoderSizeUsesSevenHundredTwentyShortSideWithEvenDimensions() {
        assertEquals(720 to 1600, ScreenVideoRules.targetSize(1080, 2400))
        assertEquals(720 to 1280, ScreenVideoRules.targetSize(1440, 2560))
        assertEquals(1600 to 720, ScreenVideoRules.targetSize(2400, 1080))
        // A small window is never upscaled. Both sides stay even.
        assertEquals(480 to 800, ScreenVideoRules.targetSize(480, 800))
        assertEquals(720 to 1440, ScreenVideoRules.targetSize(1081, 2162))
        assertEquals(0 to 0, ScreenVideoRules.targetSize(0, 800))
    }

    @Test
    fun sizeGuardReencodesThenOffersTrimThenDrops() {
        val cap = FeedbackLimits.MAX_VIDEO_BYTES.toLong()
        assertEquals(ScreenVideoSizeAction.Keep, ScreenVideoRules.sizeGuardAction(cap, false, false))
        assertEquals(
            ScreenVideoSizeAction.Reencode,
            ScreenVideoRules.sizeGuardAction(cap + 1, reencoded = false, trimmed = false),
        )
        assertEquals(
            ScreenVideoSizeAction.OfferTrim,
            ScreenVideoRules.sizeGuardAction(cap + 1, reencoded = true, trimmed = false),
        )
        assertEquals(
            ScreenVideoSizeAction.OfferTrim,
            ScreenVideoRules.sizeGuardAction(cap + 1, reencoded = true, trimmed = false),
        )
        assertEquals(
            ScreenVideoSizeAction.Keep,
            ScreenVideoRules.sizeGuardAction(cap - 1, reencoded = true, trimmed = true),
        )
        assertEquals(
            ScreenVideoSizeAction.Drop,
            ScreenVideoRules.sizeGuardAction(cap + 1, reencoded = true, trimmed = true),
        )
    }

    @Test
    fun schedulerKeepsOneCopyInFlightAndDropsLateTicks() {
        val scheduler = ScreenVideoFrameScheduler()
        assertTrue(scheduler.tryBeginFrame())
        assertFalse(scheduler.tryBeginFrame())
        assertFalse(scheduler.finishFrame(success = true))
        assertTrue(scheduler.tryBeginFrame())
    }

    @Test
    fun schedulerStopsAfterThreeErrorsInARowAndASuccessResetsTheRun() {
        val scheduler = ScreenVideoFrameScheduler()
        assertTrue(scheduler.tryBeginFrame())
        assertFalse(scheduler.finishFrame(success = false))
        assertTrue(scheduler.tryBeginFrame())
        assertFalse(scheduler.finishFrame(success = false))
        assertTrue(scheduler.tryBeginFrame())
        assertTrue(scheduler.finishFrame(success = false))
        assertTrue(scheduler.isStopped)
        assertFalse(scheduler.tryBeginFrame())

        val recovered = ScreenVideoFrameScheduler()
        assertTrue(recovered.tryBeginFrame())
        assertFalse(recovered.finishFrame(success = false))
        assertTrue(recovered.tryBeginFrame())
        assertFalse(recovered.finishFrame(success = false))
        assertTrue(recovered.tryBeginFrame())
        assertFalse(recovered.finishFrame(success = true))
        assertEquals(0, recovered.errorRun)
        assertFalse(recovered.isStopped)
    }

    @Test
    fun ptsAlwaysIncreasesEvenForTwoCopiesInTheSameTick() {
        val tracker = ScreenVideoPtsTracker()
        assertNull(tracker.last)
        val first = tracker.start(5_000_000_000L)
        assertEquals(5_000_000_000L, first)
        val second = tracker.next(5_050_000_000L)
        assertTrue(second > first)
        val repeated = tracker.next(5_050_000_000L)
        assertTrue(repeated > second)
        val backwards = tracker.next(4_000_000_000L)
        assertTrue(backwards > repeated)
        assertEquals(backwards, tracker.last)
    }

    @Test
    fun longPressCancelThresholdIsSixDp() {
        val thresholdPx = 6f * 2.75f
        assertFalse(ScreenVideoEntryRules.shouldCancelLongPress(16f, thresholdPx))
        assertTrue(ScreenVideoEntryRules.shouldCancelLongPress(16.5f, thresholdPx))
        assertEquals(5f, ScreenVideoEntryRules.distancePx(0f, 0f, 3f, 4f))
        assertFalse(ScreenVideoEntryRules.shouldCancelLongPress(10f, 0f))
    }

    @Test
    fun recordScreenEntryNeedsOptionalPrivateRepoAndARecorder() {
        assertTrue(
            ScreenVideoEntryRules.canRecordScreen(
                videoMode = FeedbackDuckVideoMode.Optional,
                isPublicRepo = false,
                isAvailable = true,
            ),
        )
        assertFalse(
            ScreenVideoEntryRules.canRecordScreen(
                videoMode = FeedbackDuckVideoMode.Off,
                isPublicRepo = false,
                isAvailable = true,
            ),
        )
        assertFalse(
            ScreenVideoEntryRules.canRecordScreen(
                videoMode = FeedbackDuckVideoMode.Optional,
                isPublicRepo = true,
                isAvailable = true,
            ),
        )
        assertFalse(
            ScreenVideoEntryRules.canRecordScreen(
                videoMode = FeedbackDuckVideoMode.Optional,
                isPublicRepo = false,
                isAvailable = false,
            ),
        )
    }

    @Test
    fun derivedTitleFollowsTheWorkerRuleAndVoiceNoteWins() {
        assertEquals(
            "Bug: Screen video (0:24)",
            ScreenVideoTitleRules.derivedTitle(
                typeLabel = "Bug",
                message = "",
                voiceDurationMs = null,
                videoDurationMs = 24_000L,
                voiceLabel = "Voice note",
                videoLabel = "Screen video",
            ),
        )
        assertEquals(
            "Bug: Voice note (0:02)",
            ScreenVideoTitleRules.derivedTitle(
                typeLabel = "Bug",
                message = "   ",
                voiceDurationMs = 2_000,
                videoDurationMs = 24_000L,
                voiceLabel = "Voice note",
                videoLabel = "Screen video",
            ),
        )
        assertNull(
            ScreenVideoTitleRules.derivedTitle(
                typeLabel = "Bug",
                message = "The sync fails",
                voiceDurationMs = 2_000,
                videoDurationMs = 24_000L,
                voiceLabel = "Voice note",
                videoLabel = "Screen video",
            ),
        )
        assertNull(
            ScreenVideoTitleRules.derivedTitle(
                typeLabel = "Bug",
                message = "",
                voiceDurationMs = null,
                videoDurationMs = null,
                voiceLabel = "Voice note",
                videoLabel = "Screen video",
            ),
        )
    }
}