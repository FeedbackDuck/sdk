package com.eslamx.feedbackduck

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import java.io.IOException

/** Live transcript callbacks. They never carry audio. */
internal interface VoiceTranscriptSink {
    fun onVoicePartial(text: String)

    fun onVoiceFinal(text: String)

    /** The recognizer stopped. Recording continues without text. */
    fun onVoiceTranscriptUnavailable()
}

/** On-device transcription of the PCM stream. One instance handles one recording. */
internal interface Transcriber {
    /** Open the audio pipe and start the recognizer. False means record without text. */
    fun start(): Boolean

    /** Write one PCM chunk. The write never throws into the recorder. */
    fun acceptPcm(buffer: ByteArray, length: Int)

    /** Signal end of audio. The recognizer may still deliver a final result. */
    fun finish()

    /** Stop now and release. No more callbacks. */
    fun cancel()
}

/** Builds an on-device transcriber only when the platform and the device support it. */
internal object VoiceTranscriberFactory {
    fun create(context: Context, sink: VoiceTranscriptSink): Transcriber? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return null
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) return null
        return OnDeviceSpeechTranscriber(context.applicationContext, sink)
    }
}

/**
 * On-device speech recognition fed from our own 16 kHz PCM stream through
 * [RecognizerIntent.EXTRA_AUDIO_SOURCE]. Audio never leaves the device.
 */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal class OnDeviceSpeechTranscriber(
    private val context: Context,
    private val sink: VoiceTranscriptSink,
) : Transcriber {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val finalizeRunnable = Runnable { releaseRecognizer() }

    @Volatile
    private var writeStream: ParcelFileDescriptor.AutoCloseOutputStream? = null

    @Volatile
    private var recognizer: SpeechRecognizer? = null

    @Volatile
    private var isClosed = false

    override fun start(): Boolean {
        if (isClosed) return false
        val pipe = try {
            ParcelFileDescriptor.createPipe()
        } catch (_: IOException) {
            sink.onVoiceTranscriptUnavailable()
            return false
        }
        val readEnd = pipe[0]
        val writeEnd = pipe[1]
        writeStream = ParcelFileDescriptor.AutoCloseOutputStream(writeEnd)
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, readEnd)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, VoiceRecordingRules.CHANNEL_COUNT)
            putExtra(
                RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, VoiceRecordingRules.SAMPLE_RATE_HZ)
        }
        runOnMain { startRecognizer(intent, readEnd) }
        return true
    }

    private fun startRecognizer(intent: Intent, readEnd: ParcelFileDescriptor) {
        if (isClosed) {
            closeQuietly(readEnd)
            return
        }
        val created = try {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } catch (_: RuntimeException) {
            closeQuietly(readEnd)
            finishPipe()
            sink.onVoiceTranscriptUnavailable()
            return
        }
        recognizer = created
        created.setRecognitionListener(recognitionListener)
        try {
            created.startListening(intent)
        } catch (_: RuntimeException) {
            // The service never took the read end. Close it here.
            closeQuietly(readEnd)
            releaseRecognizer()
            finishPipe()
            sink.onVoiceTranscriptUnavailable()
        }
        // The service holds its own duplicate of the read end after the binder call.
        closeQuietly(readEnd)
    }

    override fun acceptPcm(buffer: ByteArray, length: Int) {
        if (isClosed || length <= 0) return
        val stream = writeStream ?: return
        try {
            stream.write(buffer, 0, length)
        } catch (_: IOException) {
            closeWriteStream()
            sink.onVoiceTranscriptUnavailable()
        }
    }

    override fun finish() {
        closeWriteStream()
        runOnMain {
            try {
                recognizer?.stopListening()
            } catch (_: RuntimeException) {
                // The recognizer is already gone. The final text is not required.
            }
        }
        mainHandler.removeCallbacks(finalizeRunnable)
        mainHandler.postDelayed(finalizeRunnable, FINALIZE_TIMEOUT_MS)
    }

    override fun cancel() {
        isClosed = true
        closeWriteStream()
        mainHandler.removeCallbacks(finalizeRunnable)
        runOnMain { releaseRecognizer() }
    }

    private fun finishPipe() {
        closeWriteStream()
    }

    private fun closeWriteStream() {
        val stream = writeStream ?: return
        writeStream = null
        try {
            stream.close()
        } catch (_: IOException) {
            // Closing a broken pipe is best effort.
        }
    }

    private fun releaseRecognizer() {
        val current = recognizer
        recognizer = null
        if (current == null) return
        try {
            current.setRecognitionListener(null)
            current.destroy()
        } catch (_: RuntimeException) {
            // destroy after a broken service call is best effort.
        }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun closeQuietly(descriptor: ParcelFileDescriptor) {
        try {
            descriptor.close()
        } catch (_: IOException) {
            // Best effort.
        }
    }

    private val recognitionListener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) = Unit

        override fun onBeginningOfSpeech() = Unit

        override fun onRmsChanged(rmsdB: Float) = Unit

        override fun onBufferReceived(buffer: ByteArray?) = Unit

        override fun onEndOfSpeech() = Unit

        override fun onError(error: Int) {
            // Keep recording. Typed text and audio are unaffected.
            closeWriteStream()
            sink.onVoiceTranscriptUnavailable()
        }

        override fun onResults(results: Bundle?) {
            firstTranscript(results)?.let(sink::onVoiceFinal)
        }

        override fun onPartialResults(partialResults: Bundle?) {
            firstTranscript(partialResults)?.let(sink::onVoicePartial)
        }

        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }

    private fun firstTranscript(results: Bundle?): String? =
        results
            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.firstOrNull()
            ?.takeIf { it.isNotBlank() }

    private companion object {
        const val FINALIZE_TIMEOUT_MS = 1_500L
    }
}