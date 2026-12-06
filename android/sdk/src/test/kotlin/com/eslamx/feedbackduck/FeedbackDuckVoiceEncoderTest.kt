package com.eslamx.feedbackduck

import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Encoder lifecycle. Robolectric cannot produce a real MP4 container, so the
 * test proves the muxer lifecycle instead of the `moov` box itself.
 */
@RunWith(RobolectricTestRunner::class)
class FeedbackDuckVoiceEncoderTest {
    private val context = ApplicationProvider.getApplicationContext<android.content.Context>()
    private var outputFile: File? = null

    @After
    fun tearDown() {
        outputFile?.delete()
    }

    @Test
    fun finishStopsTheMuxerOnceAndReleaseIsSafe() {
        val file = File(context.cacheDir, "feedback-duck-encoder-test.m4a").also { outputFile = it }
        val encoder = AndroidVoiceRecordingEngine.AacM4aEncoder(file)
        val pcm = ByteArray(VoiceRecordingRules.SAMPLE_RATE_HZ * 2 * 1_500 / 1_000)

        encoder.write(pcm, pcm.size)
        assertTrue(encoder.finish())
        assertEquals("The muxer must stop inside finish()", 1, encoder.muxerStopCount)

        // The bytes are read after finish(). A second release must not stop again.
        assertTrue(file.length() > 0)
        encoder.release()
        assertEquals(1, encoder.muxerStopCount)
    }
}