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
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.io.File
import java.io.IOException
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.locks.ReentrantLock
import kotlin.math.max
import kotlin.math.min

/** Recorder events. Each one runs on the main thread. */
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
    private val stopLatch = VoiceStopLatch()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var audioRecord: AudioRecord? = null

    @Volatile
    private var stopRequested: Boolean = false

    @Volatile
    private var cancelRequested: Boolean = false

    @Volatile
    private var isRunning: Boolean = false

    @Volatile
    private var released: Boolean = false

    private var sessionThread: Thread? = null

    private val transcriptSink = object : VoiceTranscriptSink {
        override fun onVoicePartial(text: String) {
            emit { it.onVoicePartial(text) }
        }

        override fun onVoiceFinal(text: String) {
            emit { it.onVoiceFinal(text) }
        }

        override fun onVoiceTranscriptUnavailable() {
            // Recording continues without text. There is nothing else to do.
        }
    }

    override fun start(): Boolean = synchronized(lock) {
        if (isRunning || released) return false
        isRunning = true
        stopRequested = false
        cancelRequested = false
        stopLatch.reset()
        val session = VoiceRecordingSession(clock)
        session.start()
        val thread = Thread({ runSession(session) }, RECORDING_THREAD_NAME).apply { isDaemon = true }
        sessionThread = thread
        thread.start()
        true
    }

    override fun stop(reason: VoiceStopReason) {
        if (!isRunning) return
        requestStop(reason)
    }

    override fun cancel() {
        if (!isRunning) return
        cancelRequested = true
        stopRequested = true
        runCatching { audioRecord?.stop() }
    }

    override fun release() {
        cancel()
        val thread = synchronized(lock) {
            released = true
            val current = sessionThread
            sessionThread = null
            current
        }
        if (thread != null && thread !== Thread.currentThread()) {
            runCatching { thread.join(RELEASE_JOIN_TIMEOUT_MS) }
        }
    }

    /** Keep the first stop reason. A user stop and the auto-stop can race. */
    private fun requestStop(reason: VoiceStopReason) {
        stopLatch.request(reason)
        stopRequested = true
        runCatching { audioRecord?.stop() }
    }

    /** Deliver one event on the main thread. No event can arrive after [release]. */
    private fun emit(action: (VoiceRecorderListener) -> Unit) {
        if (released) return
        val deliver = {
            if (!released) action(listener)
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            deliver()
        } else {
            mainHandler.post(deliver)
        }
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
            emit { it.onVoiceStarted() }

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
                    emit { it.onVoiceElapsed(min(elapsed, VoiceRecordingRules.AUTO_STOP_MS)) }
                }
                if (session.isAutoStopDue()) {
                    requestStop(VoiceStopReason.Auto)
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
            val reason = stopLatch.current()
            when {
                cancelled -> emit { it.onVoiceDiscarded(reason) }
                else -> when (VoiceRecordingRules.outcome(durationMs, byteCount)) {
                    VoiceRecordingOutcome.Keep -> {
                        val bytes = outputFile.readBytes()
                        emit {
                            it.onVoiceStopped(
                                VoiceRecordingResult(
                                    m4aBytes = bytes,
                                    durationMs = VoiceRecordingRules.clampedDurationMillis(durationMs),
                                ),
                                reason,
                            )
                        }
                    }
                    VoiceRecordingOutcome.TooLarge -> emit { it.onVoiceFailed(FeedbackProblem.AUDIO_TOO_LARGE) }
                    VoiceRecordingOutcome.TooShort, VoiceRecordingOutcome.Empty ->
                        emit { it.onVoiceDiscarded(reason) }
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
                emit { it.onVoiceFailed(FeedbackProblem.AUDIO_INVALID) }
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
        const val RECORDING_THREAD_NAME = "feedback-duck-recorder"
        const val RELEASE_JOIN_TIMEOUT_MS = 2_000L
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
    internal class AacM4aEncoder(private val outputFile: File) {
        private val codec: MediaCodec
        private val muxer: MediaMuxer
        private var trackIndex = -1
        private var muxerStarted = false
        private var muxerStopped = false
        private var finished = false
        private var presentationUs = 0L

        /** Test hook. The muxer must stop exactly once, and before the bytes are read. */
        internal var muxerStopCount: Int = 0
            private set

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
            var sink: MediaMuxer? = null
            try {
                sink = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                encoder.start()
            } catch (error: RuntimeException) {
                runCatching { encoder.release() }
                runCatching { sink?.release() }
                throw error
            } catch (error: IOException) {
                runCatching { encoder.release() }
                runCatching { sink?.release() }
                throw error
            }
            codec = encoder
            muxer = sink
        }

        fun write(pcm: ByteArray, length: Int) {
            var offset = 0
            val deadline = SystemClock.elapsedRealtime() + WRITE_TIMEOUT_MS
            while (offset < length) {
                if (SystemClock.elapsedRealtime() >= deadline) return
                val inputIndex = codec.dequeueInputBuffer(INPUT_TIMEOUT_US)
                if (inputIndex < 0) {
                    drain()
                    continue
                }
                val input = codec.getInputBuffer(inputIndex)
                if (input == null) {
                    drain()
                    continue
                }
                input.clear()
                val chunk = min(input.remaining(), length - offset)
                if (chunk <= 0) {
                    // A zero-size input buffer cannot take data. Give it back and retry.
                    codec.queueInputBuffer(inputIndex, 0, 0, presentationUs, 0)
                    drain()
                    continue
                }
                input.put(pcm, offset, chunk)
                codec.queueInputBuffer(inputIndex, 0, chunk, presentationUs, 0)
                presentationUs += chunk.toLong() * 1_000_000L /
                    (VoiceRecordingRules.SAMPLE_RATE_HZ.toLong() * BYTES_PER_SAMPLE)
                offset += chunk
                drain()
            }
        }

        /**
         * Queue the end of stream and drain the codec. On success the muxer is
         * stopped here, so the file holds its `moov` box before the caller reads
         * the bytes. [release] is safe to call after this.
         */
        fun finish(): Boolean {
            val deadline = SystemClock.elapsedRealtime() + FINISH_TIMEOUT_MS
            var endQueued = false
            while (!endQueued && SystemClock.elapsedRealtime() < deadline) {
                val inputIndex = codec.dequeueInputBuffer(INPUT_TIMEOUT_US)
                if (inputIndex >= 0) {
                    codec.queueInputBuffer(
                        inputIndex,
                        0,
                        0,
                        presentationUs,
                        MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                    )
                    endQueued = true
                } else {
                    drain()
                }
            }
            while (!finished && SystemClock.elapsedRealtime() < deadline) {
                val info = MediaCodec.BufferInfo()
                val index = codec.dequeueOutputBuffer(info, DRAIN_TIMEOUT_US)
                handleOutput(index, info)
            }
            val encoded = finished && muxerStarted
            if (!encoded) return false
            return stopMuxer()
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

        /** Stop the muxer once. The `moov` box is written here. */
        private fun stopMuxer(): Boolean {
            if (!muxerStarted || muxerStopped) return true
            muxerStopped = true
            muxerStopCount += 1
            return runCatching { muxer.stop() }.isSuccess
        }

        fun release() {
            runCatching { codec.stop() }
            runCatching { codec.release() }
            if (muxerStarted && !muxerStopped) stopMuxer()
            runCatching { muxer.release() }
        }

        private companion object {
            const val INPUT_TIMEOUT_US = 10_000L
            const val DRAIN_TIMEOUT_US = 10_000L
            const val FINISH_TIMEOUT_MS = 2_000L
            const val WRITE_TIMEOUT_MS = 2_000L
            const val BYTES_PER_SAMPLE = 2L
        }
    }
}