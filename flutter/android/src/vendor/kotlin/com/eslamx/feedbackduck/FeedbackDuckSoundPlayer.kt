package com.eslamx.feedbackduck

import android.content.Context
import android.content.res.AssetFileDescriptor
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool

/** The seam for the two quacks. A test can count the calls without real audio. */
internal interface FeedbackDuckSoundPlaying {
    fun playOpen(sounds: FeedbackDuckSounds)

    fun playSent(sounds: FeedbackDuckSounds)

    fun release()
}

/** Pure sound gates. Android plays only when the ringer mode is normal. */
internal object FeedbackDuckSoundGate {
    fun shouldPlay(
        enabled: Boolean,
        source: FeedbackDuckSoundSource?,
        ringerMode: Int,
    ): Boolean = enabled && source != null && ringerMode == AudioManager.RINGER_MODE_NORMAL
}

/**
 * Plays one short quack with [SoundPool]. Loading is asynchronous and every failure is contained,
 * so the host app never waits on the audio thread and never sees an exception.
 */
internal class FeedbackDuckSoundPlayer(
    private val context: Context,
) : FeedbackDuckSoundPlaying {
    private val audioManager =
        context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    private val lock = Any()
    private val soundPool: SoundPool? = createPool()
    private val loadedIds = mutableMapOf<String, Int>()
    private val loadingKeys = mutableMapOf<Int, String>()
    private val openDescriptors = mutableMapOf<Int, AssetFileDescriptor>()
    private val failedKeys = mutableSetOf<String>()
    private val pendingKeys = mutableSetOf<String>()

    init {
        soundPool?.setOnLoadCompleteListener { pool, sampleId, status ->
            val key = synchronized(lock) {
                closeDescriptorLocked(sampleId)
                loadingKeys.remove(sampleId)
            }
            if (key == null) return@setOnLoadCompleteListener
            if (status != 0) {
                synchronized(lock) { failedKeys.add(key) }
                return@setOnLoadCompleteListener
            }
            val shouldPlayNow = synchronized(lock) {
                loadedIds[key] = sampleId
                pendingKeys.remove(key)
            }
            if (shouldPlayNow) playSample(pool, sampleId)
        }
        preload(keyForRes(R.raw.quack_open), R.raw.quack_open)
        preload(keyForRes(R.raw.quack_sent), R.raw.quack_sent)
    }

    override fun playOpen(sounds: FeedbackDuckSounds) {
        play(source = sounds.open, bundledResId = R.raw.quack_open, enabled = sounds.enabled)
    }

    override fun playSent(sounds: FeedbackDuckSounds) {
        play(source = sounds.sent, bundledResId = R.raw.quack_sent, enabled = sounds.enabled)
    }

    override fun release() {
        synchronized(lock) {
            soundPool?.release()
            loadedIds.clear()
            loadingKeys.clear()
            openDescriptors.keys.toList().forEach(::closeDescriptorLocked)
            failedKeys.clear()
            pendingKeys.clear()
        }
    }

    private fun play(source: FeedbackDuckSoundSource?, bundledResId: Int, enabled: Boolean) {
        val pool = soundPool ?: return
        val ringerMode = audioManager?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
        if (!FeedbackDuckSoundGate.shouldPlay(enabled, source, ringerMode)) return
        val key = when (source) {
            null -> return
            FeedbackDuckSoundSource.Bundled -> keyForRes(bundledResId)
            is FeedbackDuckSoundSource.Resource -> keyForRes(source.resId)
            is FeedbackDuckSoundSource.UriSource -> keyForUri(source.uri.toString())
        }
        val soundId = synchronized(lock) {
            loadedIds[key] ?: run {
                when (source) {
                    FeedbackDuckSoundSource.Bundled -> Unit
                    is FeedbackDuckSoundSource.Resource -> loadLocked(pool, key, source.resId)
                    is FeedbackDuckSoundSource.UriSource -> loadLocked(pool, key, source.uri)
                }
                null
            }
        }
        if (soundId != null) {
            playSample(pool, soundId)
        } else {
            synchronized(lock) { pendingKeys.add(key) }
        }
    }

    private fun preload(key: String, resId: Int) {
        val pool = soundPool ?: return
        synchronized(lock) { loadLocked(pool, key, resId) }
    }

    private fun loadLocked(pool: SoundPool, key: String, resId: Int) {
        if (key in loadedIds || key in failedKeys || key in loadingKeys.values) return
        val sampleId = runCatching { pool.load(context, resId, 1) }.getOrNull() ?: return run {
            failedKeys.add(key)
        }
        if (sampleId == 0) {
            failedKeys.add(key)
        } else {
            loadingKeys[sampleId] = key
        }
    }

    private fun loadLocked(pool: SoundPool, key: String, uri: android.net.Uri) {
        if (key in loadedIds || key in failedKeys || key in loadingKeys.values) return
        val descriptor = runCatching {
            context.contentResolver.openAssetFileDescriptor(uri, "r")
        }.getOrNull()
        if (descriptor == null) {
            failedKeys.add(key)
            return
        }
        val sampleId = runCatching { pool.load(descriptor, 1) }.getOrNull() ?: 0
        if (sampleId == 0) {
            runCatching { descriptor.close() }
            failedKeys.add(key)
        } else {
            openDescriptors[sampleId] = descriptor
            loadingKeys[sampleId] = key
        }
    }

    private fun closeDescriptorLocked(sampleId: Int) {
        openDescriptors.remove(sampleId)?.let { descriptor ->
            runCatching { descriptor.close() }
        }
    }

    private fun playSample(pool: SoundPool, soundId: Int) {
        val ringerMode = audioManager?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
        if (ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        runCatching { pool.play(soundId, 1f, 1f, 1, 0, 1f) }
    }

    private fun createPool(): SoundPool? = runCatching {
        SoundPool.Builder()
            .setMaxStreams(2)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .build()
    }.getOrNull()

    private fun keyForRes(resId: Int): String = "res:$resId"

    private fun keyForUri(uri: String): String = "uri:$uri"
}