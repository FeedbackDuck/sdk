package com.eslamx.feedbackduck

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.os.SystemClock
import java.io.File
import java.io.IOException
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.locks.ReentrantLock
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Recorder events. Each one runs on the recording thread. */
internal interface VoiceRecorderListener {
    fun onVoiceStarted()

    fun onVoiceElapsed(millis: Long)

    fun onVoicePartial(text: String)

    fun onVoiceFinal(text: String)

    fun onVoiceStopped(result: VoiceRecordingResult, reason: VoiceStopReason)

    fun onVoiceDiscarded(reason: VoiceStopReason)

    fun onVoiceFailed(problem: FeedbackProblem)
}

/** One recording engine. The model owns exactly one for the open form. */
internal interface VoiceRecordingEngine {
    /** Start one recording. False means a session is already active. */
    fun start(): Boolean

    /** Stop and keep the audio when it is at least one second long. */
    fun stop(reason: VoiceStopReason)

    /** Stop and drop the audio. */
    fun cancel()

    /** Release the hardware. No more events after this call returns. */
    fun release()
}

/** Builds the production recorder for the given app context. */
internal object VoiceRecordingEngineFactory {
    fun create(context: Context, listener: VoiceRecorderListener): VoiceRecordingEngine =
        AndroidVoiceRecordingEngine(context.applicationContext, listener)
}

/**
 * Records 16 kHz mono PCM with [AudioRecord] and encodes AAC-LC into an `.m4a`
 * file with [MediaCodec] and [MediaMuxer]. The host app must hold
 * `RECORD_AUDIO`. The SDK manifest never declares it.
 *
 * The same PCM stream also feeds the optional on-device transcriber.
 */
@SuppressLint("MissingPermission")
internal class AndroidVoiceRecordingEngine(
    private val context: Context,
    private val listener: VoiceRecorderListener,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    private val transcriberProvider: (VoiceTranscriptSink) -> Transcriber? = { sink ->
        VoiceTranscriberFactory.create(context, sink)
    },
) : VoiceRecordingEngine {
    private val lock = Any()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Volatile
    private var audioRecord: AudioRecord? = null

    @Volatile
    private var stopRequested: Boolean = false

    @Volatile
    private var cancelRequested: Boolean = false

    @Volatile
    private var stopReason: VoiceStopReason = VoiceStopReason.User

    @Volatile
    private var isRunning: Boolean = false

    private var job: Job? = null

    private val transcriptSink = object : VoiceTranscriptSink {
        override fun onVoicePartial(text: String) {
            listener.onVoicePartial(text)
        }

        override fun onVoiceFinal(text: String) {
            listener.onVoiceFinal(text)
        }

        override fun onVoiceTranscriptUnavailable() {
            // Recording continues without text. There is nothing else to do.
        }
    }

    override fun start(): Boolean = synchronized(lock) {
        if (isRunning) return false
        isRunning = true
        stopRequested = false
        cancelRequested = false
        stopReason = VoiceStopReason.User
        val session = VoiceRecordingSession(clock)
        session.start()
        job = scope.launch { runSession(session) }
        true
    }

    override fun stop(reason: VoiceStopReason) {
        if (!isRunning) return
        stopReason = reason
        stopRequested = true
        runCatching { audioRecord?.stop() }
    }

    override fun cancel() {
        if (!isRunning) return
        cancelRequested = true
        stopRequested = true
        runCatching { audioRecord?.stop() }
    }

    override fun release() {
        cancel()
        job = null
        scope.cancel()
    }

    private fun runSession(session: VoiceRecordingSession) {
        var record: AudioRecord? = null
        var encoder: AacM4aEncoder? = null
        var transcriber: Transcriber? = null
        var pcmWriter: PcmWriter? = null
        var outputFile: File? = null
        var failed = false

        try {
            record = createAudioRecord()
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                throw IllegalStateException("AudioRecord is not initialized")
            }
            audioRecord = record
            transcriber = transcriberProvider(transcriptSink)?.takeIf { it.start() }
            pcmWriter = transcriber?.let { PcmWriter(it).also { writer -> writer.start() } }
            outputFile = File(context.cacheDir, "feedback-duck-voice-${UUID.randomUUID()}.m4a")
            encoder = AacM4aEncoder(outputFile)
            record.startRecording()
            listener.onVoiceStarted()

            val buffer = ByteArray(READ_BUFFER_BYTES)
            var lastElapsedPost = 0L
            while (!stopRequested) {
                val read = record.read(buffer, 0, buffer.size)
                if (read < 0) {
                    throw IllegalStateException("AudioRecord read failed")
                }
                if (read == 0) continue
                pcmWriter?.write(buffer, read)
                encoder.write(buffer, read)
                val elapsed = session.elapsedMs()
                if (elapsed - lastElapsedPost >= VoiceRecordingRules.ELAPSED_TICK_MS) {
                    lastElapsedPost = elapsed
                    listener.onVoiceElapsed(min(elapsed, VoiceRecordingRules.AUTO_STOP_MS))
                }
                if (session.isAutoStopDue()) {
                    stopReason = VoiceStopReason.Auto
                    stopRequested = true
                }
            }

            val durationMs = session.stop()
            isRunning = false
            runCatching { record.stop() }
            pcmWriter?.close()
            val encoded = encoder.finish()
            transcriber?.finish()
            val byteCount = if (encoded) outputFile.length().toInt() else 0
            val cancelled = cancelRequested
            val reason = stopReason
            when {
                cancelled -> listener.onVoiceDiscarded(reason)
                else -> when (VoiceRecordingRules.outcome(durationMs, byteCount)) {
                    VoiceRecordingOutcome.Keep -> {
                        val bytes = outputFile.readBytes()
                        listener.onVoiceStopped(
                            VoiceRecordingResult(
                                m4aBytes = bytes,
                                durationMs = VoiceRecordingRules.clampedDurationMillis(durationMs),
                            ),
                            reason,
                        )
                    }
                    VoiceRecordingOutcome.TooLarge -> listener.onVoiceFailed(FeedbackProblem.AUDIO_TOO_LARGE)
                    VoiceRecordingOutcome.TooShort, VoiceRecordingOutcome.Empty ->
                        listener.onVoiceDiscarded(reason)
                }
            }
        } catch (_: SecurityException) {
            failed = true
        } catch (_: IllegalStateException) {
            failed = true
        } catch (_: IOException) {
            failed = true
        } finally {
            session.cancel()
            isRunning = false
            runCatching { record?.stop() }
            runCatching { record?.release() }
            audioRecord = null
            pcmWriter?.close()
            runCatching { encoder?.release() }
            if (failed) {
                transcriber?.cancel()
                listener.onVoiceFailed(FeedbackProblem.AUDIO_INVALID)
            } else if (cancelRequested) {
                transcriber?.cancel()
            }
            outputFile?.delete()
        }
    }

    private fun createAudioRecord(): AudioRecord {
        val minBuffer = AudioRecord.getMinBufferSize(
            VoiceRecordingRules.SAMPLE_RATE_HZ,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuffer <= 0) {
            throw IllegalStateException("AudioRecord buffer size is unavailable")
        }
        val bufferSize = max(minBuffer, READ_BUFFER_BYTES)
        return AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            VoiceRecordingRules.SAMPLE_RATE_HZ,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            bufferSize,
        )
    }

    private companion object {
        const val READ_BUFFER_BYTES = 3_200 // 100 ms of 16 kHz mono PCM 16-bit
        const val MAX_INPUT_SIZE = 65_536
    }

    /**
     * Feeds PCM chunks to the recognizer on its own daemon thread, so a dead or
     * stalled recognizer can never block audio capture. The queue is bounded and
     * drops the oldest chunk on overflow. Recording always wins.
     */
    private class PcmWriter(private val transcriber: Transcriber) {
        private val lock = ReentrantLock()
        private val hasChunks = lock.newCondition()
        private val queue = ArrayDeque<ByteArray>()
        private var isClosed = false
        private val worker = Thread({ pump() }, "feedback-duck-transcript").apply { isDaemon = true }

        fun start() {
            worker.start()
        }

        fun write(buffer: ByteArray, length: Int) {
            lock.lock()
            try {
                if (isClosed) return
                if (queue.size >= MAX_QUEUED_CHUNKS) queue.removeFirst()
                queue.addLast(buffer.copyOf(length))
                hasChunks.signalAll()
            } finally {
                lock.unlock()
            }
        }

        fun close() {
            lock.lock()
            try {
                isClosed = true
                hasChunks.signalAll()
            } finally {
                lock.unlock()
            }
            worker.join(CLOSE_TIMEOUT_MS)
        }

        private fun pump() {
            while (true) {
                var chunk: ByteArray? = null
                lock.lock()
                try {
                    while (queue.isEmpty() && !isClosed) {
                        hasChunks.await()
                    }
                    chunk = queue.pollFirst()
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return
                } finally {
                    lock.unlock()
                }
                val data = chunk ?: return
                transcriber.acceptPcm(data, data.size)
            }
        }

        private companion object {
            const val MAX_QUEUED_CHUNKS = 100
            const val CLOSE_TIMEOUT_MS = 300L
        }
    }

    /** Synchronous AAC-LC encoder that writes one MPEG-4 file. */
    private class AacM4aEncoder(outputFile: File) {
        private val codec: MediaCodec
        private val muxer: MediaMuxer
        private var trackIndex = -1
        private var muxerStarted = false
        private var finished = false
        private var presentationUs = 0L

        init {
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                VoiceRecordingRules.SAMPLE_RATE_HZ,
                VoiceRecordingRules.CHANNEL_COUNT,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, VoiceRecordingRules.BIT_RATE_BPS)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_INPUT_SIZE)
            }
            val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            val sink: MediaMuxer
            try {
                sink = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                encoder.start()
            } catch (error: RuntimeException) {
                runCatching { encoder.release() }
                throw error
            } catch (error: IOException) {
                runCatching { encoder.release() }
                throw error
            }
            codec = encoder
            muxer = sink
        }

        fun write(pcm: ByteArray, length: Int) {
            var offset = 0
            while (offset < length) {
                val inputIndex = codec.dequeueInputBuffer(INPUT_TIMEOUT_US)
                if (inputIndex < 0) {
                    drain()
                    continue
                }
                val input = codec.getInputBuffer(inputIndex) ?: continue
                input.clear()
                val chunk = min(input.remaining(), length - offset)
                if (chunk <= 0) return
                input.put(pcm, offset, chunk)
                codec.queueInputBuffer(inputIndex, 0, chunk, presentationUs, 0)
                presentationUs += chunk.toLong() * 1_000_000L /
                    (VoiceRecordingRules.SAMPLE_RATE_HZ.toLong() * BYTES_PER_SAMPLE)
                offset += chunk
                drain()
            }
        }

        fun finish(): Boolean {
            val inputIndex = codec.dequeueInputBuffer(INPUT_TIMEOUT_US)
            if (inputIndex >= 0) {
                codec.queueInputBuffer(
                    inputIndex,
                    0,
                    0,
                    presentationUs,
                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                )
            }
            val deadline = SystemClock.elapsedRealtime() + FINISH_TIMEOUT_MS
            while (!finished && SystemClock.elapsedRealtime() < deadline) {
                val info = MediaCodec.BufferInfo()
                val index = codec.dequeueOutputBuffer(info, DRAIN_TIMEOUT_US)
                handleOutput(index, info)
            }
            return finished && muxerStarted
        }

        private fun drain() {
            val info = MediaCodec.BufferInfo()
            while (true) {
                val index = codec.dequeueOutputBuffer(info, 0L)
                if (!handleOutput(index, info)) return
            }
        }

        /** Handle one output buffer. Returns false when no more buffers are ready. */
        private fun handleOutput(index: Int, info: MediaCodec.BufferInfo): Boolean {
            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> return false
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (!muxerStarted) {
                        trackIndex = muxer.addTrack(codec.outputFormat)
                        muxer.start()
                        muxerStarted = true
                    }
                }
                index >= 0 -> {
                    if (info.size > 0 && muxerStarted) {
                        val buffer = codec.getOutputBuffer(index)
                        if (buffer != null) {
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            muxer.writeSampleData(trackIndex, buffer, info)
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                        finished = true
                        return false
                    }
                }
                else -> return false
            }
            return true
        }

        fun release() {
            runCatching { codec.stop() }
            runCatching { codec.release() }
            if (muxerStarted) {
                runCatching { muxer.stop() }
            }
            runCatching { muxer.release() }
        }

        private companion object {
            const val INPUT_TIMEOUT_US = 10_000L
            const val DRAIN_TIMEOUT_US = 10_000L
            const val FINISH_TIMEOUT_MS = 2_000L
            const val BYTES_PER_SAMPLE = 2L
        }
    }
}