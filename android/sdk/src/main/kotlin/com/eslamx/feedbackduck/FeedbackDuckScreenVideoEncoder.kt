package com.eslamx.feedbackduck

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.GLES20
import android.opengl.GLUtils
import android.view.Surface
import androidx.core.graphics.scale
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.UUID
import kotlin.math.max

/**
 * One H.264 frame encoder for the screen video recorder (decision 15).
 *
 * Each composited bitmap becomes a GL texture, drawn into `MediaCodec.createInputSurface()`.
 * The call never uses `lockCanvas`.
 * https://developer.android.com/reference/android/media/MediaCodec#createInputSurface()
 */
internal interface ScreenVideoFrameEncoder {
    /** True when microphone audio capture is actively running on this encoder. */
    val isAudioActive: Boolean
        get() = false

    /** True when at least one encoded audio sample was written to the output MP4. */
    val hasAudioTrack: Boolean
        get() = false

    /** Prepare the codec, EGL, and the output file. False means the encoder is unusable. */
    fun start(): Boolean

    /** Render one composited frame and drain the codec. False means the frame was dropped. */
    fun encodeFrame(bitmap: Bitmap, ptsNanos: Long): Boolean

    /** Signal the end of the stream and write the `moov` box. False means no usable file. */
    fun finish(): Boolean

    /** Release EGL, codec, and muxer on every path. Safe to call twice. */
    fun release()
}

/** Creates the production encoder. Tests inject a fake recorder instead. */
internal fun interface ScreenVideoEncoderFactory {
    fun create(
        width: Int,
        height: Int,
        bitrateBps: Int,
        outputFile: File,
        includeAudio: Boolean,
    ): ScreenVideoFrameEncoder
}

/** The H.264 encoder used on devices. One instance per recording. */
@Suppress("TooManyFunctions")
internal class EglH264FrameEncoder(
    private val width: Int,
    private val height: Int,
    private val bitrateBps: Int,
    private val outputFile: File,
    private val includeAudio: Boolean = false,
    private val nanoClock: () -> Long = System::nanoTime,
    private val passthroughAudioFormat: MediaFormat? = null,
) : ScreenVideoFrameEncoder {
    private val muxerLock = Any()
    private var codec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var muxer: MediaMuxer? = null
    private var egl: EglWindow? = null
    private var micCapture: ScreenVideoMicCapture? = null
    private var trackIndex = -1
    private var audioTrackIndex = -1
    private var expectAudioTrack = false
    @Volatile
    private var audioDropped = false
    private var videoFormatAtNanos = 0L
    private var muxerStarted = false
    private var muxerStopped = false
    private var started = false
    private var released = false
    private var finished = false

    @Volatile
    private var wroteAudioSamples = false

    private val pendingVideoSamples = ArrayList<PendingMuxSample>()
    private val pendingAudioSamples = ArrayList<PendingMuxSample>()

    override val isAudioActive: Boolean
        get() = micCapture != null && !audioDropped

    override val hasAudioTrack: Boolean
        get() = wroteAudioSamples

    override fun start(): Boolean {
        if (started) return true
        val encoderInfo = runCatching {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.firstOrNull { candidate ->
                candidate.isEncoder && candidate.supportedTypes.contains(MediaFormat.MIMETYPE_VIDEO_AVC)
            }
        }.getOrNull()
        // Some codecs reject KEY_BITRATE_MODE. Ask before you set it.
        // https://developer.android.com/reference/android/media/MediaCodecInfo.EncoderCapabilities
        val cbr = encoderInfo != null && runCatching {
            encoderInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                .encoderCapabilities
                ?.isBitrateModeSupported(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR) == true
        }.getOrDefault(false)
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, bitrateBps)
            setInteger(MediaFormat.KEY_FRAME_RATE, ScreenVideoRules.FRAME_RATE)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, ScreenVideoRules.KEY_FRAME_INTERVAL_SECONDS)
            // CBR keeps the file size predictable. A codec without CBR uses its default mode.
            if (cbr) {
                setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
            }
        }
        return try {
            val encoder = if (encoderInfo != null) {
                runCatching { MediaCodec.createByCodecName(encoderInfo.name) }
                    .getOrElse { MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC) }
            } else {
                MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            }
            var sink: MediaMuxer? = null
            var surface: Surface? = null
            var window: EglWindow? = null
            try {
                sink = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                surface = encoder.createInputSurface()
                encoder.start()
                window = EglWindow(surface, width, height)
                check(window.makeCurrent()) { "EGL window is unavailable" }
                codec = encoder
                muxer = sink
                inputSurface = surface
                egl = window
                if (passthroughAudioFormat != null) {
                    synchronized(muxerLock) {
                        audioTrackIndex = sink.addTrack(passthroughAudioFormat)
                        expectAudioTrack = audioTrackIndex >= 0
                    }
                } else if (includeAudio) {
                    val capture = ScreenVideoMicCapture(
                        nanoClock = nanoClock,
                        onOutputFormat = ::onAudioFormatChanged,
                        onEncodedSample = ::writeAudioSample,
                        onAudioError = ::onAudioCaptureFailed,
                    )
                    if (capture.start()) {
                        micCapture = capture
                        expectAudioTrack = true
                    } else {
                        audioDropped = true
                    }
                }
                started = true
                true
            } catch (_: RuntimeException) {
                runCatching { window?.release() }
                runCatching { encoder.stop() }
                runCatching { encoder.release() }
                runCatching { surface?.release() }
                runCatching { sink?.release() }
                false
            } catch (_: IOException) {
                runCatching { window?.release() }
                runCatching { encoder.stop() }
                runCatching { encoder.release() }
                runCatching { surface?.release() }
                runCatching { sink?.release() }
                false
            }
        } catch (_: IOException) {
            false
        } catch (_: RuntimeException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    @Suppress("ReturnCount")
    override fun encodeFrame(bitmap: Bitmap, ptsNanos: Long): Boolean {
        val window = egl ?: return false
        if (!started || finished || released || bitmap.isRecycled) return false
        return try {
            window.draw(bitmap, ptsNanos)
            drain(endOfStream = false)
            true
        } catch (_: RuntimeException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    override fun finish(): Boolean {
        if (!started || released) return false
        finished = true
        micCapture?.stopAndJoin()
        val encoder = codec ?: return false
        return try {
            // The input surface needs an explicit end of stream before the drain.
            // https://developer.android.com/reference/android/media/MediaCodec#signalEndOfInputStream()
            encoder.signalEndOfInputStream()
            val deadlineNanos = nanoClock() + FINISH_TIMEOUT_MS * NANOS_PER_MILLIS
            while (!reachedEndOfStream() && nanoClock() < deadlineNanos) {
                drain(endOfStream = true)
            }
            stopMuxer()
        } catch (_: RuntimeException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    override fun release() {
        if (released) return
        released = true
        runCatching { micCapture?.release() }
        micCapture = null
        runCatching { egl?.release() }
        egl = null
        runCatching { codec?.stop() }
        runCatching { codec?.release() }
        codec = null
        runCatching { inputSurface?.release() }
        inputSurface = null
        if (!muxerStopped) stopMuxer()
        synchronized(muxerLock) {
            runCatching { muxer?.release() }
            muxer = null
        }
    }

    internal fun writePassthroughAudio(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
        writeAudioSample(buffer, info)
    }

    private var sawEndOfStream = false

    private fun reachedEndOfStream(): Boolean = sawEndOfStream

    private fun stopMuxer(): Boolean = synchronized(muxerLock) {
        if (!muxerStarted || muxerStopped) return muxerStarted
        muxerStopped = true
        runCatching { muxer?.stop() }.isSuccess
    }

    private fun onAudioFormatChanged(format: MediaFormat) = synchronized(muxerLock) {
        if (muxerStarted || audioDropped || audioTrackIndex >= 0) return
        audioTrackIndex = muxer?.addTrack(format) ?: -1
        tryStartMuxerLocked(forceVideoOnly = false)
    }

    private fun writeAudioSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) = synchronized(muxerLock) {
        if (muxerStopped || audioDropped || info.size <= 0) return
        if (!muxerStarted) {
            if (passthroughAudioFormat != null || (expectAudioTrack && pendingAudioSamples.size < MAX_PENDING_AUDIO)) {
                pendingAudioSamples += PendingMuxSample.copyOf(buffer, info)
            }
            return
        }
        if (audioTrackIndex < 0) return
        muxer?.writeSampleData(audioTrackIndex, buffer, info)
        wroteAudioSamples = true
    }

    private fun onAudioCaptureFailed() = synchronized(muxerLock) {
        audioDropped = true
        tryStartMuxerLocked(forceVideoOnly = true)
    }

    private fun tryStartMuxerLocked(forceVideoOnly: Boolean) {
        if (muxerStarted || trackIndex < 0) return
        if (expectAudioTrack && audioTrackIndex < 0 && !audioDropped) {
            val elapsedNanos = nanoClock() - videoFormatAtNanos
            if (!forceVideoOnly && elapsedNanos < ScreenVideoRules.MUXER_AUDIO_WAIT_MS * NANOS_PER_MILLIS) return
            // Audio did not arrive in time. Start video-only and permanently drop late audio.
            audioDropped = true
        }
        muxer?.start()
        muxerStarted = true
        flushPendingSamplesLocked()
    }

    private fun flushPendingSamplesLocked() {
        val activeMuxer = muxer ?: return
        for (sample in pendingVideoSamples) {
            activeMuxer.writeSampleData(trackIndex, sample.buffer, sample.info)
        }
        pendingVideoSamples.clear()
        if (!audioDropped && audioTrackIndex >= 0) {
            for (sample in pendingAudioSamples) {
                activeMuxer.writeSampleData(audioTrackIndex, sample.buffer, sample.info)
                wroteAudioSamples = true
            }
        }
        pendingAudioSamples.clear()
    }

    private fun drain(endOfStream: Boolean) {
        val encoder = codec ?: return
        val info = MediaCodec.BufferInfo()
        while (true) {
            val index = encoder.dequeueOutputBuffer(info, if (endOfStream) DRAIN_TIMEOUT_US else 0L)
            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    synchronized(muxerLock) { tryStartMuxerLocked(forceVideoOnly = endOfStream) }
                    return
                }
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    synchronized(muxerLock) {
                        if (!muxerStarted && trackIndex < 0) {
                            trackIndex = muxer?.addTrack(encoder.outputFormat) ?: -1
                            videoFormatAtNanos = nanoClock()
                            tryStartMuxerLocked(forceVideoOnly = endOfStream)
                        }
                    }
                }
                index >= 0 -> {
                    val buffer = encoder.getOutputBuffer(index)
                    synchronized(muxerLock) {
                        tryStartMuxerLocked(forceVideoOnly = endOfStream)
                        val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        if (buffer != null && info.size > 0 && !isConfig && !muxerStopped) {
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            if (muxerStarted) {
                                muxer?.writeSampleData(trackIndex, buffer, info)
                            } else if (pendingVideoSamples.size < MAX_PENDING_VIDEO) {
                                pendingVideoSamples += PendingMuxSample.copyOf(buffer, info)
                            }
                        }
                    }
                    encoder.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                        sawEndOfStream = true
                        return
                    }
                }
                else -> return
            }
        }
    }

    private class PendingMuxSample(
        val buffer: ByteBuffer,
        val info: MediaCodec.BufferInfo,
    ) {
        companion object {
            fun copyOf(source: ByteBuffer, info: MediaCodec.BufferInfo): PendingMuxSample {
                val copy = ByteArray(info.size)
                val slice = source.duplicate()
                slice.position(info.offset)
                slice.limit(info.offset + info.size)
                slice.get(copy)
                val clonedInfo = MediaCodec.BufferInfo().apply {
                    set(0, copy.size, info.presentationTimeUs, info.flags)
                }
                return PendingMuxSample(ByteBuffer.wrap(copy), clonedInfo)
            }
        }
    }

    private companion object {
        const val DRAIN_TIMEOUT_US = 10_000L
        const val FINISH_TIMEOUT_MS = 4_000L
        const val NANOS_PER_MILLIS = 1_000_000L
        const val MAX_PENDING_VIDEO = 30
        const val MAX_PENDING_AUDIO = 128
    }
}

/**
 * A small EGL window over the codec input surface with one full-screen textured quad.
 * https://developer.android.com/reference/android/opengl/EGLExt#eglPresentationTimeANDROID(android.opengl.EGLDisplay,%20android.opengl.EGLSurface,%20long)
 */
private class EglWindow(
    private val surface: Surface,
    private val width: Int,
    private val height: Int,
) {
    private var display = EGL14.EGL_NO_DISPLAY
    private var context = EGL14.EGL_NO_CONTEXT
    private var eglSurface = EGL14.EGL_NO_SURFACE
    private var program = 0
    private var texture = 0
    private var positionHandle = 0
    private var texCoordHandle = 0
    private var samplerHandle = 0
    private val positions: FloatBuffer
    private val texCoords: FloatBuffer

    init {
        // Triangle strip: bottom-left, bottom-right, top-left, top-right.
        positions = floatBuffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
        // The bitmap row 0 is the top of the image, so the texture V axis is flipped.
        texCoords = floatBuffer(floatArrayOf(0f, 1f, 1f, 1f, 0f, 0f, 1f, 0f))
    }

    @Suppress("ReturnCount")
    fun makeCurrent(): Boolean {
        fun fail(): Boolean {
            release()
            return false
        }
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (display == EGL14.EGL_NO_DISPLAY) return false
        val version = IntArray(2)
        if (!EGL14.eglInitialize(display, version, 0, version, 1)) {
            display = EGL14.EGL_NO_DISPLAY
            return false
        }

        val configAttributes = intArrayOf(
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGLExt.EGL_RECORDABLE_ANDROID, 1,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<android.opengl.EGLConfig>(1)
        val configCount = IntArray(1)
        if (!EGL14.eglChooseConfig(display, configAttributes, 0, configs, 0, 1, configCount, 0) ||
            configCount[0] <= 0
        ) {
            return fail()
        }
        val config = configs[0] ?: return fail()

        context = EGL14.eglCreateContext(
            display,
            config,
            EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE),
            0,
        )
        if (context == EGL14.EGL_NO_CONTEXT) return fail()
        eglSurface = EGL14.eglCreateWindowSurface(
            display,
            config,
            surface,
            intArrayOf(EGL14.EGL_NONE),
            0,
        )
        if (eglSurface == EGL14.EGL_NO_SURFACE) return fail()
        if (!EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)) return fail()

        program = buildProgram()
        if (program == 0) return fail()
        positionHandle = GLES20.glGetAttribLocation(program, "aPosition")
        texCoordHandle = GLES20.glGetAttribLocation(program, "aTexCoord")
        samplerHandle = GLES20.glGetUniformLocation(program, "sTexture")
        texture = createTexture()
        if (texture == 0) return fail()
        return true
    }

    fun draw(bitmap: Bitmap, ptsNanos: Long) {
        EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)
        GLES20.glViewport(0, 0, width, height)
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        GLES20.glUseProgram(program)

        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture)
        GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, bitmap, 0)
        GLES20.glUniform1i(samplerHandle, 0)

        positions.position(0)
        GLES20.glVertexAttribPointer(positionHandle, 2, GLES20.GL_FLOAT, false, 0, positions)
        GLES20.glEnableVertexAttribArray(positionHandle)
        texCoords.position(0)
        GLES20.glVertexAttribPointer(texCoordHandle, 2, GLES20.GL_FLOAT, false, 0, texCoords)
        GLES20.glEnableVertexAttribArray(texCoordHandle)

        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(positionHandle)
        GLES20.glDisableVertexAttribArray(texCoordHandle)

        EGLExt.eglPresentationTimeANDROID(display, eglSurface, ptsNanos)
        EGL14.eglSwapBuffers(display, eglSurface)
    }

    fun release() {
        // Delete the GL objects while the context is current, then tear EGL down.
        if (display != EGL14.EGL_NO_DISPLAY && eglSurface != EGL14.EGL_NO_SURFACE && context != EGL14.EGL_NO_CONTEXT) {
            EGL14.eglMakeCurrent(display, eglSurface, eglSurface, context)
            if (texture != 0) {
                runCatching { GLES20.glDeleteTextures(1, intArrayOf(texture), 0) }
                texture = 0
            }
            if (program != 0) {
                runCatching { GLES20.glDeleteProgram(program) }
                program = 0
            }
            EGL14.eglMakeCurrent(
                display,
                EGL14.EGL_NO_SURFACE,
                EGL14.EGL_NO_SURFACE,
                EGL14.EGL_NO_CONTEXT,
            )
        }
        if (display != EGL14.EGL_NO_DISPLAY) {
            if (eglSurface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, eglSurface)
            if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
            EGL14.eglTerminate(display)
        }
        display = EGL14.EGL_NO_DISPLAY
        context = EGL14.EGL_NO_CONTEXT
        eglSurface = EGL14.EGL_NO_SURFACE
    }

    @Suppress("ReturnCount")
    private fun buildProgram(): Int {
        val vertex = compileShader(GLES20.GL_VERTEX_SHADER, VERTEX_SHADER)
        val fragment = compileShader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
        if (vertex == 0 || fragment == 0) return 0
        val result = GLES20.glCreateProgram()
        if (result == 0) return 0
        GLES20.glAttachShader(result, vertex)
        GLES20.glAttachShader(result, fragment)
        GLES20.glLinkProgram(result)
        val status = IntArray(1)
        GLES20.glGetProgramiv(result, GLES20.GL_LINK_STATUS, status, 0)
        GLES20.glDeleteShader(vertex)
        GLES20.glDeleteShader(fragment)
        return if (status[0] == GLES20.GL_TRUE) result else 0
    }

    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES20.glCreateShader(type)
        if (shader == 0) return 0
        GLES20.glShaderSource(shader, source)
        GLES20.glCompileShader(shader)
        val status = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, status, 0)
        return if (status[0] == GLES20.GL_TRUE) shader else 0
    }

    private fun createTexture(): Int {
        val handles = IntArray(1)
        GLES20.glGenTextures(1, handles, 0)
        if (handles[0] == 0) return 0
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, handles[0])
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        return handles[0]
    }

    private companion object {
        const val VERTEX_SHADER = """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            varying vec2 vTexCoord;
            void main() {
                gl_Position = aPosition;
                vTexCoord = aTexCoord;
            }
        """

        const val FRAGMENT_SHADER = """
            precision mediump float;
            varying vec2 vTexCoord;
            uniform sampler2D sTexture;
            void main() {
                gl_FragColor = texture2D(sTexture, vTexCoord);
            }
        """

        fun floatBuffer(values: FloatArray): FloatBuffer =
            ByteBuffer.allocateDirect(values.size * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
                .apply {
                    put(values)
                    position(0)
                }
    }
}

/** The first frame of a clip. `getFrameAtTime(0)` returns the first sync frame. */
internal object AndroidScreenVideoThumbnails {
    fun load(clip: VideoClip): Bitmap? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(clip.file.absolutePath)
            retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        } catch (_: RuntimeException) {
            null
        } catch (_: IOException) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }
}

/**
 * The size guard encoder (decision 19). It samples the finished clip at 10 fps and writes a new
 * H.264 file at [bitrateBps]. A trim keeps only the tail of the clip.
 *
 * Frame sampling uses `MediaMetadataRetriever`, which needs the decoded frame, so this path runs
 * only after a clip is over 4 MiB.
 * https://developer.android.com/reference/android/media/MediaMetadataRetriever#getFrameAtTime(long,%20int)
 */
internal object AndroidScreenVideoReencoder {
    fun reencode(clip: VideoClip, bitrateBps: Int, trimToLastMillis: Long?): VideoClip? {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(clip.file.absolutePath)
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()
                ?.takeIf { it > 0L }
                ?: clip.durationMs
            val sourceWidth = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull()
                ?: return null
            val sourceHeight = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull()
                ?: return null
            val (width, height) = ScreenVideoRules.targetSize(sourceWidth, sourceHeight)
            if (width <= 0 || height <= 0) return null
            val startMs = if (trimToLastMillis != null) {
                max(0L, durationMs - trimToLastMillis)
            } else {
                0L
            }
            val output = File(clip.file.parentFile, "feedback-duck-video-${UUID.randomUUID()}.mp4")
            val sourceAudio = openSourceAudio(clip.file)
            val encoder = EglH264FrameEncoder(
                width = width,
                height = height,
                bitrateBps = bitrateBps,
                outputFile = output,
                passthroughAudioFormat = sourceAudio?.format,
            )
            if (!encoder.start()) {
                runCatching { sourceAudio?.extractor?.release() }
                return null
            }
            try {
                var timeMs = startMs
                var index = 0
                while (timeMs < durationMs) {
                    val frame = retriever.getFrameAtTime(timeMs * 1_000L, MediaMetadataRetriever.OPTION_CLOSEST)
                        ?: break
                    val scaled = if (frame.width != width || frame.height != height) {
                        frame.scale(width, height)
                    } else {
                        frame
                    }
                    // Use actual source offset so narration never drifts against dropped frames.
                    val ptsNanos = (timeMs - startMs).coerceAtLeast(0L) * 1_000_000L
                    encoder.encodeFrame(scaled, ptsNanos)
                    if (scaled !== frame) scaled.recycle()
                    frame.recycle()
                    index += 1
                    timeMs += ScreenVideoRules.FRAME_INTERVAL_MS
                }
                if (index <= 0) return null
                if (sourceAudio != null) {
                    copyAudioSamples(sourceAudio.extractor, encoder, startMs * 1_000L, durationMs * 1_000L)
                }
                if (!encoder.finish()) return null
                val size = output.length()
                if (size <= 0L) return null
                val spanMs = (durationMs - startMs).coerceAtLeast(1L)
                val encodedDurationMs = (index.toLong() * 1_000L / ScreenVideoRules.FRAME_RATE)
                    .coerceIn(1L, spanMs)
                return VideoClip(
                    file = output,
                    durationMs = encodedDurationMs,
                    sizeBytes = size,
                    hasAudio = encoder.hasAudioTrack,
                )
            } finally {
                runCatching { sourceAudio?.extractor?.release() }
                encoder.release()
            }
        } catch (_: RuntimeException) {
            return null
        } catch (_: IOException) {
            return null
        } catch (_: OutOfMemoryError) {
            return null
        } finally {
            runCatching { retriever.release() }
        }
    }

    private class SourceAudio(
        val extractor: MediaExtractor,
        val format: MediaFormat,
    )

    private fun openSourceAudio(file: File): SourceAudio? {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(file.absolutePath)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    extractor.selectTrack(i)
                    return SourceAudio(extractor, format)
                }
            }
            extractor.release()
            null
        } catch (_: IOException) {
            runCatching { extractor.release() }
            null
        } catch (_: RuntimeException) {
            runCatching { extractor.release() }
            null
        }
    }

    private fun copyAudioSamples(
        extractor: MediaExtractor,
        encoder: EglH264FrameEncoder,
        startUs: Long,
        endUs: Long,
    ) {
        if (startUs > 0L) {
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        }
        val buffer = ByteBuffer.allocate(AUDIO_COPY_BUFFER_BYTES)
        val info = MediaCodec.BufferInfo()
        while (true) {
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) break
            val sampleTimeUs = extractor.sampleTime
            if (sampleTimeUs > endUs) break
            if (sampleTimeUs >= startUs) {
                info.offset = 0
                info.size = size
                info.presentationTimeUs = (sampleTimeUs - startUs).coerceAtLeast(0L)
                info.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                buffer.position(0)
                buffer.limit(size)
                encoder.writePassthroughAudio(buffer, info)
            }
            extractor.advance()
        }
    }

    private const val AUDIO_COPY_BUFFER_BYTES = 65_536
}

