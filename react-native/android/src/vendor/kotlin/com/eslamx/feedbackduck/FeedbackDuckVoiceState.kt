package com.eslamx.feedbackduck

import kotlin.math.max

/** Why a recording stopped. A user stop and an automatic stop both keep the audio. */
internal enum class VoiceStopReason {
    User,
    Auto,
    Background,
    ScreenClosed,
}

/** What to do with one finished recording. */
internal enum class VoiceRecordingOutcome {
    Keep,
    TooShort,
    TooLarge,
    Empty,
}

/** Pure recording rules. The same values feed the recorder and the tests. */
internal object VoiceRecordingRules {
    const val SAMPLE_RATE_HZ = 16_000
    const val CHANNEL_COUNT = 1
    const val BIT_RATE_BPS = 24_000
    const val MIN_DURATION_MS = 1_000L
    const val ELAPSED_TICK_MS = 200L

    /** The contract cap. The recorder stops at this value. */
    val AUTO_STOP_MS: Long = FeedbackLimits.MAX_AUDIO_DURATION_MS.toLong()

    /** True when the recording reached the contract cap. */
    fun shouldAutoStop(elapsedMs: Long): Boolean = elapsedMs >= AUTO_STOP_MS

    /** Decide the fate of one finished recording. */
    fun outcome(durationMs: Long, byteCount: Int): VoiceRecordingOutcome = when {
        durationMs < MIN_DURATION_MS -> VoiceRecordingOutcome.TooShort
        byteCount <= 0 -> VoiceRecordingOutcome.Empty
        byteCount > FeedbackLimits.MAX_AUDIO_BYTES -> VoiceRecordingOutcome.TooLarge
        else -> VoiceRecordingOutcome.Keep
    }

    /** Clamp a duration to the contract range before it becomes a wire value. */
    fun clampedDurationMillis(durationMs: Long): Int =
        max(0L, durationMs).coerceAtMost(AUTO_STOP_MS).toInt()

    /** A live M:SS timer value. Whole seconds only. */
    fun formatDuration(millis: Long): String {
        val totalSeconds = max(0L, millis) / 1_000L
        val minutes = totalSeconds / 60L
        val seconds = totalSeconds % 60L
        return "$minutes:${seconds.toString().padStart(2, '0')}"
    }
}

/**
 * One recording session with an injectable clock. The recorder owns the audio
 * hardware. This class only tracks time, so tests can drive it with a fake clock.
 */
internal class VoiceRecordingSession(
    private val clock: () -> Long,
) {
    private var startedAtMillis: Long? = null

    val isActive: Boolean
        get() = startedAtMillis != null

    /** Start a session. A second start returns false and changes nothing. */
    fun start(): Boolean {
        if (startedAtMillis != null) return false
        startedAtMillis = clock()
        return true
    }

    fun elapsedMs(): Long {
        val start = startedAtMillis ?: return 0L
        return max(0L, clock() - start)
    }

    fun isAutoStopDue(): Boolean = isActive && VoiceRecordingRules.shouldAutoStop(elapsedMs())

    /** End the session and return the measured duration. */
    fun stop(): Long {
        val duration = elapsedMs()
        startedAtMillis = null
        return duration
    }

    fun cancel() {
        startedAtMillis = null
    }
}

/**
 * Keeps the first stop reason. A user stop and the 120 s auto-stop can race,
 * and the first reason wins. Every method is safe on any thread.
 */
internal class VoiceStopLatch {
    private val lock = Any()
    private var reason: VoiceStopReason = VoiceStopReason.User
    private var latched: Boolean = false

    /** Clear the latch for a new recording. */
    fun reset() {
        synchronized(lock) {
            reason = VoiceStopReason.User
            latched = false
        }
    }

    /**
     * Take the stop reason. Returns the accepted reason, or null when another
     * caller already took it.
     */
    fun request(candidate: VoiceStopReason): VoiceStopReason? = synchronized(lock) {
        if (latched) return null
        latched = true
        reason = candidate
        candidate
    }

    /** The stop reason. [VoiceStopReason.User] until a caller takes one. */
    fun current(): VoiceStopReason = synchronized(lock) { reason }
}

/** Text merge rules for live dictation. The typed text never disappears. */
internal object VoiceTranscript {
    /**
     * Append one transcript to the text the user typed before recording.
     * A blank transcript keeps the text unchanged.
     */
    fun merge(baseText: String, transcript: String): String {
        val clean = transcript.trimFeedbackEdges()
        if (clean.isEmpty()) return baseText
        if (baseText.trimFeedbackEdges().isEmpty()) return clean
        if (baseText.last().isWhitespace()) return baseText + clean
        return "$baseText $clean"
    }

    /**
     * Remove the last dictated text from [text] and keep the text the user owns.
     * The user may type during recording, so the dictation is not always the
     * tail of the text. The next transcript replaces the dictation only.
     */
    fun rebase(text: String, dictated: String): String {
        if (dictated.isBlank()) return text
        val index = text.lastIndexOf(dictated)
        if (index < 0) return text
        val before = text.substring(0, index)
        val after = text.substring(index + dictated.length)
        return joinNatural(before, after)
    }

    private fun joinNatural(before: String, after: String): String {
        val head = before.trimEnd()
        val tail = after.trimStart()
        return when {
            head.isEmpty() -> tail
            tail.isEmpty() -> head
            !tail.first().isLetterOrDigit() -> head + tail
            else -> "$head $tail"
        }
    }
}

/** Mic button visibility rules. */
internal object VoiceMicRules {
    /** Show the mic only for an optional voice field on a private repo with the host permission. */
    fun shouldShowMic(
        voiceMode: FeedbackDuckVoiceMode,
        isPublicRepo: Boolean,
        hostDeclaresRecordAudio: Boolean,
    ): Boolean = voiceMode == FeedbackDuckVoiceMode.Optional &&
        !isPublicRepo &&
        hostDeclaresRecordAudio
}

/** Rules for the Preview and Send buttons. */
internal object VoiceSendRules {
    /** An empty message is valid only when a voice note or a screen video is attached. */
    fun hasUsableContent(
        message: String,
        voiceAttached: Boolean,
        videoAttached: Boolean = false,
    ): Boolean = voiceAttached || videoAttached || message.trimFeedbackEdges().isNotEmpty()
}

/** One finished recording before it becomes a [VoiceNote]. */
internal class VoiceRecordingResult(
    val m4aBytes: ByteArray,
    val durationMs: Int,
)