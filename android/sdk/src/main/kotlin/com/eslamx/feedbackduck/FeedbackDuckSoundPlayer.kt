package com.eslamx.feedbackduck

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import androidx.core.net.toUri

/** Pure sound gates. Android plays only when the ringer mode is normal. */
internal object FeedbackDuckSoundGate {
    fun shouldPlay(
        enabled: Boolean,
        source: FeedbackDuckSoundSource?,
        ringerMode: Int,
    ): Boolean = enabled && source != null && ringerMode == AudioManager.RINGER_MODE_NORMAL
}

/** Plays one short quack. It never throws into the host app. */
internal class FeedbackDuckSoundPlayer(private val context: Context) {
    private val audioManager =
        context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    fun playOpen(sounds: FeedbackDuckSounds) {
        play(source = sounds.open, bundledResId = R.raw.quack_open, enabled = sounds.enabled)
    }

    fun playSent(sounds: FeedbackDuckSounds) {
        play(source = sounds.sent, bundledResId = R.raw.quack_sent, enabled = sounds.enabled)
    }

    private fun play(source: FeedbackDuckSoundSource?, bundledResId: Int, enabled: Boolean) {
        val ringerMode = audioManager?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
        if (!FeedbackDuckSoundGate.shouldPlay(enabled, source, ringerMode)) return
        val uri = when (source) {
            null -> return
            FeedbackDuckSoundSource.Bundled ->
                "android.resource://${context.packageName}/$bundledResId".toUri()
            is FeedbackDuckSoundSource.Resource ->
                "android.resource://${context.packageName}/${source.resId}".toUri()
            is FeedbackDuckSoundSource.UriSource -> source.uri
        }
        try {
            val player = MediaPlayer()
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            player.setDataSource(context, uri)
            player.setOnCompletionListener { it.release() }
            player.setOnErrorListener { failed, _, _ ->
                failed.release()
                true
            }
            player.prepare()
            player.start()
        } catch (_: Exception) {
            // A missing or broken sound never crashes the host app.
        }
    }
}