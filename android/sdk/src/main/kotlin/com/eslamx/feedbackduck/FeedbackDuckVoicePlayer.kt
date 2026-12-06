package com.eslamx.feedbackduck

import android.content.Context
import android.media.MediaPlayer
import java.io.File
import java.io.IOException

/**
 * Plays one voice note from its `.m4a` bytes through a cache file.
 *
 * The caller must call [release] when the row leaves composition. Playback
 * never changes another app's audio session.
 */
internal class VoiceNotePlayer(
    private val context: Context,
    private val cacheFileName: String = "feedback-duck-voice-preview.m4a",
) {
    private var player: MediaPlayer? = null

    val isPlaying: Boolean
        get() = player?.let { runCatching { it.isPlaying }.getOrDefault(false) } == true

    /** Start playback from the first byte. Returns false when the audio is invalid. */
    fun play(bytes: ByteArray, onCompleted: () -> Unit): Boolean {
        release()
        if (bytes.isEmpty()) return false
        return try {
            val file = File(context.cacheDir, cacheFileName)
            file.writeBytes(bytes)
            val created = MediaPlayer()
            created.setDataSource(file.absolutePath)
            created.setOnCompletionListener {
                runCatching { it.seekTo(0) }
                onCompleted()
            }
            created.setOnErrorListener { _, _, _ ->
                onCompleted()
                true
            }
            created.prepare()
            created.start()
            player = created
            true
        } catch (_: IOException) {
            release()
            false
        } catch (_: IllegalArgumentException) {
            release()
            false
        } catch (_: IllegalStateException) {
            release()
            false
        }
    }

    fun pause() {
        val current = player ?: return
        runCatching { if (current.isPlaying) current.pause() }
    }

    /** Pause when playing, resume from the start when paused. */
    fun toggle(bytes: ByteArray, onCompleted: () -> Unit): Boolean {
        val current = player
        if (current != null) {
            return if (isPlaying) {
                pause()
                false
            } else {
                val resumed = runCatching { current.start(); true }.getOrDefault(false)
                if (!resumed) play(bytes, onCompleted)
                resumed
            }
        }
        return play(bytes, onCompleted)
    }

    fun release() {
        val current = player
        player = null
        if (current == null) return
        runCatching { current.stop() }
        runCatching { current.release() }
    }
}