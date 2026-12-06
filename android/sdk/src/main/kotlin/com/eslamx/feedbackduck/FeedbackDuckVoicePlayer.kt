package com.eslamx.feedbackduck

import android.content.Context
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Plays one voice note from its `.m4a` bytes through a unique cache file.
 *
 * The file write runs on a background thread and the player prepares on the
 * main thread without a blocking wait. The caller must call [release] when the
 * row leaves composition. Playback never changes another app's audio session.
 */
internal class VoiceNotePlayer(
    private val context: Context,
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
) {
    private var player: MediaPlayer? = null
    private var cacheFile: File? = null
    private var ioExecutor: ExecutorService? = null
    private var isPreparing: Boolean = false
    private var isReleased: Boolean = false
    private var generation: Int = 0

    val isPlaying: Boolean
        get() = !isPreparing &&
            player?.let { runCatching { it.isPlaying }.getOrDefault(false) } == true

    /** Start playback from the first byte. False when the audio is empty or the player is released. */
    fun play(bytes: ByteArray, onCompleted: () -> Unit): Boolean {
        stop()
        if (bytes.isEmpty() || isReleased) return false
        val token = ++generation
        val file = File(context.cacheDir, "feedback-duck-voice-preview-${UUID.randomUUID()}.m4a")
        cacheFile = file
        isPreparing = true
        executor().execute {
            val written = runCatching { file.writeBytes(bytes) }.isSuccess
            mainHandler.post {
                if (token != generation || isReleased) {
                    file.delete()
                    return@post
                }
                if (!written) {
                    fail(token, onCompleted)
                } else {
                    startPrepared(file, token, onCompleted)
                }
            }
        }
        return true
    }

    fun pause() {
        val current = player ?: return
        if (isPreparing) return
        runCatching { if (current.isPlaying) current.pause() }
    }

    /** Pause when playing, resume from the start when paused. */
    fun toggle(bytes: ByteArray, onCompleted: () -> Unit): Boolean {
        val current = player
        if (current != null && !isPreparing) {
            return when {
                isPlaying -> {
                    pause()
                    false
                }
                runCatching { current.start() }.isSuccess -> true
                else -> play(bytes, onCompleted)
            }
        }
        return play(bytes, onCompleted)
    }

    fun release() {
        isReleased = true
        stop()
        ioExecutor?.shutdownNow()
        ioExecutor = null
    }

    /** Create the player only after the cache file exists, so the UI never waits. */
    private fun startPrepared(file: File, token: Int, onCompleted: () -> Unit) {
        val created = MediaPlayer()
        player = created
        created.setOnPreparedListener {
            if (token != generation || isReleased) return@setOnPreparedListener
            isPreparing = false
            if (runCatching { it.start() }.isFailure) fail(token, onCompleted)
        }
        created.setOnCompletionListener {
            runCatching { it.seekTo(0) }
            if (token == generation) onCompleted()
        }
        created.setOnErrorListener { _, _, _ ->
            if (token == generation) {
                isPreparing = false
                onCompleted()
            }
            true
        }
        try {
            created.setDataSource(file.absolutePath)
            created.prepareAsync()
        } catch (_: IOException) {
            fail(token, onCompleted)
        } catch (_: IllegalArgumentException) {
            fail(token, onCompleted)
        } catch (_: IllegalStateException) {
            fail(token, onCompleted)
        }
    }

    private fun fail(token: Int, onCompleted: () -> Unit) {
        if (token != generation) return
        isPreparing = false
        stop()
        onCompleted()
    }

    /** Stop the current player and delete its cache file. Keeps the generation guard valid. */
    private fun stop() {
        generation += 1
        isPreparing = false
        val current = player
        player = null
        if (current != null) {
            runCatching { current.stop() }
            runCatching { current.release() }
        }
        cacheFile?.delete()
        cacheFile = null
    }

    private fun executor(): ExecutorService = ioExecutor ?: Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "feedback-duck-audio").apply { isDaemon = true }
    }.also { ioExecutor = it }
}