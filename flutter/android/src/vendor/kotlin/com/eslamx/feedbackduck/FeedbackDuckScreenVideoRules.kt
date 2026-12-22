package com.eslamx.feedbackduck

import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong
import kotlin.math.sqrt

/** Why a screen recording stopped. Every reason keeps the clip, except an explicit cancel. */
internal enum class ScreenVideoStopReason {
    User,
    Auto,
    Background,
    ScreenOff,
    ConfigurationChange,
    CaptureFailed,
    HostDestroyed,
}

/** What to do with one finished recording. */
internal enum class ScreenVideoOutcome {
    Keep,
    TooShort,
    Empty,
}

/** The next step of the post-recording size guard (decision 19). */
internal enum class ScreenVideoSizeAction {
    /** The clip is inside the 4 MiB cap. */
    Keep,

    /** Re-encode once at the reduced bitrate. */
    Reencode,

    /** Offer "Trim to the last 20 s". */
    OfferTrim,

    /** The trim did not fit. Drop the clip. */
    Drop,
}

/** A one-line inline note under the video row. */
internal enum class ScreenVideoNotice {
    TooShort,
    CaptureFailed,
    TooLarge,
    MicMutedFallback,
    NeedsText,
}

/** One finished clip before it becomes a [VideoClip]. */
internal class ScreenVideoResult(
    val file: File,
    val durationMs: Long,
    val sizeBytes: Long,
    val hasAudio: Boolean = false,
)

/** Recorder events. Each one runs on the main thread. */
internal interface ScreenVideoSessionListener {
    fun onScreenVideoStarted()

    fun onScreenVideoElapsed(millis: Long)

    /** Recording stopped and the encoder/size-guard is finalizing the clip. */
    fun onScreenVideoFinalizing() = Unit

    fun onScreenVideoStopped(result: ScreenVideoResult, reason: ScreenVideoStopReason)

    fun onScreenVideoDiscarded(reason: ScreenVideoStopReason)

    fun onScreenVideoFailed(problem: FeedbackProblem)
}

/**
 * One screen recording session. The form model owns the state machine. A production session
 * drives the sampler, the encoder, and the stop pill. Tests use a fake.
 */
internal interface ScreenVideoSession {
    /** True while a recording runs. */
    val isActive: Boolean

    /** Start one recording. False means a recorder is unavailable or busy. */
    fun start(listener: ScreenVideoSessionListener, includeAudio: Boolean = false): Boolean

    /** Stop and keep the clip so far. */
    fun stop(reason: ScreenVideoStopReason)

    /** Stop and drop the clip. */
    fun cancel()

    /** The host left the screen: stop and keep the clip so far (decision 6). */
    fun onInterruption(reason: ScreenVideoStopReason)

    /** Stop receiving events. The session keeps no reference to the listener. */
    fun detachListener()
}

/**
 * Pure screen video rules. The same values feed the recorder, the form model, and the tests.
 *
 * Format (decision 18): H.264 `.mp4`, 720 px short side, 1 Mbps target, about 10 fps.
 * Sizes come from `MediaMuxer`, which writes `moov` at the end of the file on Android.
 */
internal object ScreenVideoRules {
    const val FRAME_RATE = 10
    const val FRAME_INTERVAL_MS = 1_000L / FRAME_RATE
    const val KEY_FRAME_INTERVAL_SECONDS = 1
    const val TARGET_SHORT_SIDE_PX = 720
    const val TARGET_BITRATE_BPS = 1_000_000
    const val REDUCED_BITRATE_BPS = 700_000
    const val MIN_DURATION_MS = 1_000L

    /** A shorter clip needs a text or a voice note. Store test robots send 2 to 3 second clips alone. */
    const val MIN_ALONE_DURATION_MS = 5_000L
    const val ELAPSED_TICK_MS = 200L
    const val MAX_CONSECUTIVE_FRAME_ERRORS = 3
    const val TRIM_WINDOW_MS = 20_000L
    const val AUDIO_BITRATE_BPS = 64_000
    const val AUDIO_CHANNEL_COUNT = 1
    const val MUXER_AUDIO_WAIT_MS = 500L
    val AUDIO_SAMPLE_RATES = intArrayOf(48_000, 44_100, 16_000)

    /** The contract cap. The recorder stops at this value. */
    val AUTO_STOP_MS: Long = FeedbackLimits.MAX_VIDEO_DURATION_MS.toLong()

    /** The contract cap for one file. */
    val MAX_FILE_BYTES: Long = FeedbackLimits.MAX_VIDEO_BYTES.toLong()

    /** True when the recording reached the contract cap. */
    fun shouldAutoStop(elapsedMs: Long): Boolean = elapsedMs >= AUTO_STOP_MS

    /** Decide the fate of one finished recording. */
    fun outcome(durationMs: Long, byteCount: Long): ScreenVideoOutcome = when {
        durationMs < MIN_DURATION_MS -> ScreenVideoOutcome.TooShort
        byteCount <= 0L -> ScreenVideoOutcome.Empty
        else -> ScreenVideoOutcome.Keep
    }

    /** Clamp a duration to the contract range before it becomes a wire value. */
    fun clampedDurationMillis(durationMs: Long): Long =
        max(0L, durationMs).coerceAtMost(AUTO_STOP_MS)

    /** A live M:SS timer value. Whole seconds only. */
    fun formatDuration(millis: Long): String {
        val totalSeconds = max(0L, millis) / 1_000L
        val minutes = totalSeconds / 60L
        val seconds = totalSeconds % 60L
        return "$minutes:${seconds.toString().padStart(2, '0')}"
    }

    /**
     * The encoder size for a captured window: 720 px on the short side, aspect kept, even sides.
     * A window that is already smaller is never upscaled.
     * https://developer.android.com/reference/android/media/MediaFormat
     */
    fun targetSize(width: Int, height: Int): Pair<Int, Int> {
        if (width <= 0 || height <= 0) return 0 to 0
        val shortSide = min(width, height)
        val scale = if (shortSide > TARGET_SHORT_SIDE_PX) {
            TARGET_SHORT_SIDE_PX.toFloat() / shortSide.toFloat()
        } else {
            1f
        }
        return evenDimension(width * scale) to evenDimension(height * scale)
    }

    /**
     * The size guard decision (decision 19). One re-encode at 700 kbps, then one trim to the
     * last 20 s. The caller records which steps already ran.
     */
    fun sizeGuardAction(sizeBytes: Long, reencoded: Boolean, trimmed: Boolean): ScreenVideoSizeAction = when {
        sizeBytes <= MAX_FILE_BYTES -> ScreenVideoSizeAction.Keep
        !reencoded -> ScreenVideoSizeAction.Reencode
        !trimmed -> ScreenVideoSizeAction.OfferTrim
        else -> ScreenVideoSizeAction.Drop
    }

    private fun evenDimension(value: Float): Int {
        val rounded = value.roundToLong().coerceIn(2L, Int.MAX_VALUE.toLong()).toInt()
        return rounded - (rounded and 1)
    }
}

/**
 * One copy in flight at a time, and a stop after
 * [ScreenVideoRules.MAX_CONSECUTIVE_FRAME_ERRORS] failed copies in a row (decisions 14 and 6).
 *
 * A tick that arrives while a copy is in flight is dropped, never queued. A successful copy
 * clears the error run.
 */
internal class ScreenVideoFrameScheduler(
    private val maxConsecutiveErrors: Int = ScreenVideoRules.MAX_CONSECUTIVE_FRAME_ERRORS,
) {
    @Volatile
    private var inFlight: Boolean = false

    @Volatile
    private var consecutiveErrors: Int = 0

    /** True once the error run reached the limit. The caller must stop and keep the clip. */
    @Volatile
    var isStopped: Boolean = false
        private set

    /** True while a copy is in flight. */
    val isBusy: Boolean
        get() = inFlight

    /** The current run of failed copies. */
    val errorRun: Int
        get() = consecutiveErrors

    /** Take the right to start one copy. False means a copy is in flight or the run is over. */
    @Synchronized
    fun tryBeginFrame(): Boolean {
        if (isStopped || inFlight) return false
        inFlight = true
        return true
    }

    /** Finish the in-flight copy. Returns true when the recording must stop. */
    @Synchronized
    fun finishFrame(success: Boolean): Boolean {
        inFlight = false
        if (isStopped) return true
        if (success) {
            consecutiveErrors = 0
            return false
        }
        consecutiveErrors += 1
        if (consecutiveErrors >= maxConsecutiveErrors) {
            isStopped = true
            return true
        }
        return false
    }
}

/**
 * Presentation timestamps for one recording (decision 15). The value comes from
 * `System.nanoTime()` at copy time and always increases, even when two copies share a tick.
 * https://developer.android.com/reference/android/opengl/EGLExt#eglPresentationTimeANDROID(android.opengl.EGLDisplay,%20android.opengl.EGLSurface,%20long)
 */
internal class ScreenVideoPtsTracker(
    private val minStepNanos: Long = 1_000_000_000L / ScreenVideoRules.FRAME_RATE,
) {
    private var lastNanos: Long? = null

    /** The last value this tracker returned, or null before the first frame. */
    val last: Long?
        get() = lastNanos

    /** The first value. It sets the zero point of the track. */
    fun start(copyNanos: Long): Long {
        lastNanos = copyNanos
        return copyNanos
    }

    /** The next value. It is always greater than the previous one. */
    fun next(copyNanos: Long): Long {
        val previous = lastNanos ?: return start(copyNanos)
        val pts = if (copyNanos > previous) copyNanos else previous + minStepNanos
        lastNanos = pts
        return pts
    }
}

/** The entry points for screen video (decision 3). */
internal object ScreenVideoEntryRules {
    /** A move of 6 dp or more cancels the long-press timer and keeps the drag. */
    const val MOVE_CANCEL_DP = 6f

    /** A long-press that holds still starts a recording. */
    const val LONG_PRESS_MS = 500L

    /** True when the form shows "Record screen": optional, private repo, recorder available. */
    fun canRecordScreen(
        videoMode: FeedbackDuckVideoMode,
        isPublicRepo: Boolean,
        isAvailable: Boolean,
    ): Boolean = videoMode == FeedbackDuckVideoMode.Optional && !isPublicRepo && isAvailable

    /** True when opt-in mic audio should be captured alongside screen video. */
    fun wantsMicAudio(
        videoMode: FeedbackDuckVideoMode,
        videoAudio: Boolean,
        isPublicRepo: Boolean,
    ): Boolean = videoMode == FeedbackDuckVideoMode.Optional && videoAudio && !isPublicRepo

    /** True when a press moved far enough to cancel the long-press timer. */
    fun shouldCancelLongPress(distancePx: Float, thresholdPx: Float): Boolean =
        thresholdPx > 0f && distancePx >= thresholdPx

    /** The distance between two points in pixels. */
    fun distancePx(startX: Float, startY: Float, x: Float, y: Float): Float {
        val dx = x - startX
        val dy = y - startY
        return sqrt(dx * dx + dy * dy)
    }
}

/**
 * The title rules for a report without a message (decision 8).
 *
 * The Worker builds the issue title from the report. This rule mirrors it for the local
 * draft label: `<Type>: Screen video (0:24)`. A voice note wins when both media exist.
 * https://github.com/FeedbackDuck/worker/blob/main/src/issue/format.ts
 */
internal object ScreenVideoTitleRules {
    /** The derived title, or null when the message itself decides the title. */
    fun derivedTitle(
        typeLabel: String,
        message: String,
        voiceDurationMs: Int?,
        videoDurationMs: Long?,
        voiceLabel: String,
        videoLabel: String,
    ): String? {
        if (message.trimFeedbackEdges().isNotEmpty()) return null
        val media = when {
            voiceDurationMs != null ->
                "$voiceLabel (${ScreenVideoRules.formatDuration(voiceDurationMs.toLong())})"
            videoDurationMs != null ->
                "$videoLabel (${ScreenVideoRules.formatDuration(videoDurationMs)})"
            else -> null
        } ?: return null
        return "$typeLabel: $media"
    }
}