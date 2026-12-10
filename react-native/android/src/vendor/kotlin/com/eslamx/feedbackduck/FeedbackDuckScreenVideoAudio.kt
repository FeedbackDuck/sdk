package com.eslamx.feedbackduck

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaRecorder
import java.io.IOException
import java.nio.ByteBuffer
import kotlin.math.max

/**
 * Dedicated microphone PCM-16 -> AAC-LC capture worker for opt-in screen video audio
 * (change 010, decision 11).
 *
 * Probes sample rates `48000 -> 44100 -> 16000` Hz (48 kHz is CTS-guaranteed), anchors
 * `nanoClock()` once at `AudioRecord.startRecording()`, and derives every buffer PTS from
 * cumulative frame count to avoid thread-scheduling drift.
 */
internal class ScreenVideoMicCapture(
    private val nanoClock: () -> Long,
    private val onOutputFormat: (MediaFormat) -> Unit,
    private val onEncodedSample: (ByteBuffer, MediaCodec.BufferInfo) -> Unit,
    private val onAudioError: () -> Unit = {},
) {
    @Volatile
    private var running: Boolean = false

    @Volatile
    private var workerFinished: Boolean = false

    private var audioRecord: AudioRecord? = null
    private var codec: MediaCodec? = null
    private var worker: Thread? = null
    private var workerStarted: Boolean = false
    private var sampleRate: Int = 0
    private var bufferSizeBytes: Int = 0

    @SuppressLint("MissingPermission")
    @Suppress("ReturnCount")
    fun start(): Boolean {
        val candidate = probeAudioRecord() ?: return false
        val aac = createAacEncoder(candidate.sampleRate) ?: run {
            runCatching { candidate.record.release() }
            return false
        }
        audioRecord = candidate.record
        codec = aac
        sampleRate = candidate.sampleRate
        bufferSizeBytes = candidate.bufferSize
        running = true
        workerFinished = false
        workerStarted = false
        val started = runCatching {
            candidate.record.startRecording()
            candidate.record.recordingState == AudioRecord.RECORDSTATE_RECORDING
        }.getOrDefault(false)
        if (!started) {
            release()
            return false
        }
        val anchorNanos = nanoClock()
        workerStarted = true
        worker = Thread({ captureLoop(anchorNanos) }, "feedback-duck-video-audio").apply {
            isDaemon = true
            start()
        }
        return true
    }

    fun stopAndJoin() {
        running = false
        runCatching { audioRecord?.stop() }
        runCatching { worker?.join(JOIN_TIMEOUT_MS) }
    }

    fun release() {
        stopAndJoin()
        val activeWorker = worker
        worker = null
        // Release AudioRecord only after the worker stopped (or if it never started).
        // When the worker thread owns the MediaCodec, it releases the codec in its own finally
        // block so two threads never touch MediaCodec concurrently.
        if (!workerStarted || workerFinished || activeWorker?.isAlive != true) {
            runCatching { audioRecord?.release() }
            audioRecord = null
            releaseCodecLocked()
        }
    }

    private fun releaseCodecLocked() {
        val activeCodec = codec ?: return
        codec = null
        runCatching { activeCodec.stop() }
        runCatching { activeCodec.release() }
    }

    private fun captureLoop(anchorNanos: Long) {
        val record = audioRecord ?: return
        val encoder = codec ?: return
        val pcmChunk = ByteArray(max(PCM_READ_BYTES, bufferSizeBytes / 2))
        var totalFrames = 0L
        var consecutiveReadErrors = 0
        try {
            while (running) {
                val read = record.read(pcmChunk, 0, pcmChunk.size)
                if (read > 0) {
                    consecutiveReadErrors = 0
                    val ptsUs = (anchorNanos + totalFrames * NANOS_PER_SECOND / sampleRate) / NANOS_PER_MICROS
                    queuePcm(encoder, pcmChunk, read, ptsUs, endOfStream = false)
                    totalFrames += read / BYTES_PER_MONO_FRAME
                } else if (read < 0) {
                    consecutiveReadErrors += 1
                    if (consecutiveReadErrors >= MAX_CONSECUTIVE_READ_ERRORS) {
                        onAudioError()
                        break
                    }
                }
                drainEncoder(encoder, endOfStream = false)
            }
            val endPtsUs = (anchorNanos + totalFrames * NANOS_PER_SECOND / sampleRate) / NANOS_PER_MICROS
            queuePcm(encoder, pcmChunk, 0, endPtsUs, endOfStream = true)
            drainEncoder(encoder, endOfStream = true)
        } catch (_: RuntimeException) {
            // Audio failure never aborts video capture; encoder finishes video-only.
            onAudioError()
        } finally {
            workerFinished = true
            runCatching { record.stop() }
            runCatching { record.release() }
            audioRecord = null
            releaseCodecLocked()
        }
    }

    private fun queuePcm(
        encoder: MediaCodec,
        bytes: ByteArray,
        length: Int,
        ptsUs: Long,
        endOfStream: Boolean,
    ) {
        var offset = 0
        val eosDeadlineNanos = if (endOfStream) nanoClock() + DRAIN_FINISH_MS * NANOS_PER_MILLIS else 0L
        do {
            val inputIndex = encoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
            if (inputIndex < 0) {
                drainEncoder(encoder, endOfStream = false)
                if (endOfStream && nanoClock() >= eosDeadlineNanos) break
                continue
            }
            val inputBuffer = encoder.getInputBuffer(inputIndex) ?: break
            inputBuffer.clear()
            val toWrite = minOf(length - offset, inputBuffer.remaining())
            if (toWrite > 0) {
                inputBuffer.put(bytes, offset, toWrite)
                offset += toWrite
            }
            val flags = if (endOfStream && offset >= length) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
            encoder.queueInputBuffer(inputIndex, 0, toWrite, ptsUs, flags)
            if (endOfStream && offset >= length) break
        } while ((offset < length && running) || (endOfStream && nanoClock() < eosDeadlineNanos))
    }

    private fun drainEncoder(encoder: MediaCodec, endOfStream: Boolean) {
        val info = MediaCodec.BufferInfo()
        val deadlineNanos = nanoClock() + DRAIN_FINISH_MS * NANOS_PER_MILLIS
        while (true) {
            val index = encoder.dequeueOutputBuffer(info, if (endOfStream) CODEC_TIMEOUT_US else 0L)
            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream || nanoClock() >= deadlineNanos) return
                }
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    onOutputFormat(encoder.outputFormat)
                }
                index >= 0 -> {
                    val buffer = encoder.getOutputBuffer(index)
                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                    if (buffer != null && info.size > 0 && !isConfig) {
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        onEncodedSample(buffer, info)
                    }
                    encoder.releaseOutputBuffer(index, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return
                }
                else -> return
            }
        }
    }

    private class ProbedRecord(
        val record: AudioRecord,
        val sampleRate: Int,
        val bufferSize: Int,
    )

    @SuppressLint("MissingPermission")
    private fun probeAudioRecord(): ProbedRecord? {
        for (rate in ScreenVideoRules.AUDIO_SAMPLE_RATES) {
            val minBytes = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBytes <= 0) continue
            val bufSize = max(minBytes * 2, PCM_READ_BYTES * 2)
            val record = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    rate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufSize,
                )
            } catch (_: SecurityException) {
                return null
            } catch (_: IllegalArgumentException) {
                continue
            }
            if (record.state == AudioRecord.STATE_INITIALIZED) {
                return ProbedRecord(record, rate, bufSize)
            }
            runCatching { record.release() }
        }
        return null
    }

    private fun createAacEncoder(rate: Int): MediaCodec? = try {
        val format = MediaFormat.createAudioFormat(
            MediaFormat.MIMETYPE_AUDIO_AAC,
            rate,
            ScreenVideoRules.AUDIO_CHANNEL_COUNT,
        ).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, ScreenVideoRules.AUDIO_BITRATE_BPS)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, PCM_READ_BYTES * 2)
        }
        MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
            configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            start()
        }
    } catch (_: IOException) {
        null
    } catch (_: RuntimeException) {
        null
    }

    private companion object {
        const val PCM_READ_BYTES = 4096
        const val BYTES_PER_MONO_FRAME = 2L
        const val NANOS_PER_SECOND = 1_000_000_000L
        const val NANOS_PER_MILLIS = 1_000_000L
        const val NANOS_PER_MICROS = 1_000L
        const val CODEC_TIMEOUT_US = 10_000L
        const val JOIN_TIMEOUT_MS = 2_000L
        const val DRAIN_FINISH_MS = 1_500L
        const val MAX_CONSECUTIVE_READ_ERRORS = 5
    }
}
