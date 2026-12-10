package com.eslamx.feedbackduck.flutter

import android.app.Activity
import android.content.Context
import android.graphics.Typeface
import android.net.Uri
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.eslamx.feedbackduck.FeedbackDuck
import com.eslamx.feedbackduck.FeedbackDuckConfig
import com.eslamx.feedbackduck.FeedbackDuckFieldMode
import com.eslamx.feedbackduck.FeedbackDuckFields
import com.eslamx.feedbackduck.FeedbackDuckPalette
import com.eslamx.feedbackduck.FeedbackDuckPreviewPlacement
import com.eslamx.feedbackduck.FeedbackDuckPublicRepo
import com.eslamx.feedbackduck.FeedbackDuckSoundSource
import com.eslamx.feedbackduck.FeedbackDuckSounds
import com.eslamx.feedbackduck.FeedbackDuckState
import com.eslamx.feedbackduck.FeedbackDuckTheme
import com.eslamx.feedbackduck.FeedbackDuckTrigger
import com.eslamx.feedbackduck.FeedbackDuckTypeKind
import com.eslamx.feedbackduck.FeedbackDuckTypeOption
import com.eslamx.feedbackduck.FeedbackDuckVideoMode
import com.eslamx.feedbackduck.FeedbackDuckVoiceMode
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Flutter plugin bridging Pigeon calls on the main thread to native `FeedbackDuck`. */
class FeedbackDuckPlugin : FlutterPlugin, FeedbackDuckHostApi, ActivityAware {
    private var applicationContext: Context? = null
    private var flutterAssets: FlutterPlugin.FlutterAssets? = null
    private var activity: Activity? = null
    private var flutterApi: FeedbackDuckFlutterApi? = null
    private var stateScope: CoroutineScope? = null
    private var stateJob: Job? = null
    private var shouldAttachOverlay: Boolean = false
    private var didAttachOverlay: Boolean = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        flutterAssets = binding.flutterAssets
        FeedbackDuckHostApi.setUp(binding.binaryMessenger, this)
        val api = FeedbackDuckFlutterApi(binding.binaryMessenger)
        flutterApi = api

        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        stateScope = scope
        stateJob = scope.launch {
            FeedbackDuck.state
                .collect { state ->
                    runCatching { api.onStateChanged(state.toWire()) }
                }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stateJob?.cancel()
        stateJob = null
        stateScope?.cancel()
        stateScope = null
        FeedbackDuckHostApi.setUp(binding.binaryMessenger, null)
        flutterApi = null
        flutterAssets = null
        applicationContext = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        if (shouldAttachOverlay) {
            FeedbackDuck.attachOverlay(binding.activity)
            didAttachOverlay = true
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        if (didAttachOverlay) {
            activity?.let { FeedbackDuck.detachOverlay(it) }
            didAttachOverlay = false
        }
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        if (shouldAttachOverlay) {
            FeedbackDuck.attachOverlay(binding.activity)
            didAttachOverlay = true
        }
    }

    override fun onDetachedFromActivity() {
        if (didAttachOverlay) {
            activity?.let { FeedbackDuck.detachOverlay(it) }
            didAttachOverlay = false
        }
        activity = null
    }

    override fun configure(config: WireConfig, attachOverlay: Boolean): WireState {
        val context = activity ?: applicationContext
            ?: throw FlutterError("NO_CONTEXT", "FeedbackDuckPlugin is not attached to a Context.", null)
        val nativeConfig = mapConfig(context, config)
        FeedbackDuck.configure(context, nativeConfig)
        shouldAttachOverlay = attachOverlay
        if (attachOverlay) {
            activity?.let {
                FeedbackDuck.attachOverlay(it)
                didAttachOverlay = true
            }
        } else if (didAttachOverlay) {
            activity?.let { FeedbackDuck.detachOverlay(it) }
            didAttachOverlay = false
        }
        return FeedbackDuck.state.value.toWire()
    }

    override fun present() {
        val context = activity ?: applicationContext
            ?: throw FlutterError("NO_CONTEXT", "FeedbackDuckPlugin is not attached to a Context.", null)
        FeedbackDuck.present(context)
    }

    override fun setBubbleEnabled(enabled: Boolean): WireState {
        FeedbackDuck.setBubbleEnabled(enabled)
        return FeedbackDuck.state.value.toWire()
    }

    override fun setShakeEnabled(enabled: Boolean): WireState {
        FeedbackDuck.setShakeEnabled(enabled)
        return FeedbackDuck.state.value.toWire()
    }

    override fun attachOverlay() {
        shouldAttachOverlay = true
        activity?.let {
            FeedbackDuck.attachOverlay(it)
            didAttachOverlay = true
        }
    }

    override fun detachOverlay() {
        shouldAttachOverlay = false
        activity?.let { FeedbackDuck.detachOverlay(it) }
        didAttachOverlay = false
    }

    override fun getState(): WireState = FeedbackDuck.state.value.toWire()

    private fun mapConfig(context: Context, config: WireConfig): FeedbackDuckConfig {
        return FeedbackDuckConfig(
            appId = config.appId,
            appName = config.appName,
            endpoint = config.endpoint,
            publicRepo = config.publicRepoSlug?.let { FeedbackDuckPublicRepo(it) },
            bubble = config.bubble.toNative(),
            shake = config.shake.toNative(),
            bubbleBottomInset = config.bubbleBottomInset.dp,
            fields = config.fields.toNative(),
            types = config.types.map { it.toNative() },
            sounds = config.sounds.toNative(context),
            strings = config.strings,
            theme = config.theme.toNative(),
            branding = config.branding,
            previewPlacement = config.previewPlacement.toNative(),
        )
    }

    private fun WireSounds.toNative(context: Context): FeedbackDuckSounds {
        return FeedbackDuckSounds(
            enabled = enabled,
            open = open.toNative(context),
            sent = sent.toNative(context),
        )
    }

    private fun WireSoundSource.toNative(context: Context): FeedbackDuckSoundSource? {
        return when (kind) {
            WireSoundSourceKind.NONE -> null
            WireSoundSourceKind.BUNDLED -> FeedbackDuckSoundSource.Bundled
            WireSoundSourceKind.ASSET -> {
                val path = assetPath?.takeIf { it.isNotBlank() } ?: return null
                if (path.startsWith("file://") || path.startsWith("content://")) {
                    return FeedbackDuckSoundSource.UriSource(Uri.parse(path))
                }
                val assetLookup = flutterAssets?.getAssetFilePathByName(path) ?: return null
                val cachedUri = cacheFlutterAssetToUri(context, assetLookup)
                if (cachedUri != null) {
                    FeedbackDuckSoundSource.UriSource(cachedUri)
                } else {
                    val missingDir = File(context.cacheDir, "missing")
                    val safeName = sanitizeAssetFileName(path)
                    FeedbackDuckSoundSource.UriSource(Uri.fromFile(File(missingDir, safeName)))
                }
            }
        }
    }

    private fun sanitizeAssetFileName(path: String): String =
        path.replace('/', '_').replace('\\', '_').replace("..", "_")

    private fun cacheFlutterAssetToUri(context: Context, assetPath: String): Uri? {
        return try {
            val safeName = sanitizeAssetFileName(assetPath)
            val outDir = File(context.cacheDir, "feedback_duck_sounds")
            if (!outDir.exists()) {
                outDir.mkdirs()
            }
            val outFile = File(outDir, safeName)
            context.assets.open(assetPath).use { input ->
                outFile.outputStream().use { output ->
                    input.copyTo(output)
                }
            }
            Uri.fromFile(outFile)
        } catch (_: IOException) {
            null
        }
    }
}

private fun FeedbackDuckState.toWire(): WireState = WireState(
    bubbleEnabled = bubbleEnabled,
    shakeEnabled = shakeEnabled,
    hasWaitingDraft = hasWaitingDraft,
    isPresented = isPresented,
)

private fun WireTrigger.toNative(): FeedbackDuckTrigger = when (this) {
    WireTrigger.OFF -> FeedbackDuckTrigger.Off
    WireTrigger.BETA -> FeedbackDuckTrigger.Beta
    WireTrigger.ON -> FeedbackDuckTrigger.On
}

private fun WireFieldMode.toNative(): FeedbackDuckFieldMode = when (this) {
    WireFieldMode.OFF -> FeedbackDuckFieldMode.Off
    WireFieldMode.OPTIONAL -> FeedbackDuckFieldMode.Optional
    WireFieldMode.REQUIRED -> FeedbackDuckFieldMode.Required
}

private fun WireVoiceMode.toNative(): FeedbackDuckVoiceMode = when (this) {
    WireVoiceMode.OFF -> FeedbackDuckVoiceMode.Off
    WireVoiceMode.OPTIONAL -> FeedbackDuckVoiceMode.Optional
}

private fun WireVideoMode.toNative(): FeedbackDuckVideoMode = when (this) {
    WireVideoMode.OFF -> FeedbackDuckVideoMode.Off
    WireVideoMode.OPTIONAL -> FeedbackDuckVideoMode.Optional
}

private fun WireFields.toNative(): FeedbackDuckFields = FeedbackDuckFields(
    title = title.toNative(),
    email = email.toNative(),
    screenshot = screenshot.toNative(),
    markup = markup,
    voice = voice.toNative(),
    video = video.toNative(),
    videoAudio = videoAudio,
)

private fun WireTypeKind.toNative(): FeedbackDuckTypeKind = when (this) {
    WireTypeKind.BUG -> FeedbackDuckTypeKind.Bug
    WireTypeKind.IDEA -> FeedbackDuckTypeKind.Idea
    WireTypeKind.OTHER -> FeedbackDuckTypeKind.Other
}

private fun WireTypeOption.toNative(): FeedbackDuckTypeOption = FeedbackDuckTypeOption(
    kind = kind.toNative(),
    label = label,
    icon = FeedbackDuckMaterialIcons.resolve(androidIcon),
)

private fun WirePreviewPlacement.toNative(): FeedbackDuckPreviewPlacement = when (this) {
    WirePreviewPlacement.INLINE -> FeedbackDuckPreviewPlacement.Inline
    WirePreviewPlacement.TOP_BAR -> FeedbackDuckPreviewPlacement.TopBar
}

private fun WirePalette.toNative(): FeedbackDuckPalette = FeedbackDuckPalette(
    background = Color(background.toInt()),
    surface = Color(surface.toInt()),
    inset = Color(inset.toInt()),
    ink = Color(ink.toInt()),
    muted = Color(muted.toInt()),
    line = Color(line.toInt()),
    accent = Color(accent.toInt()),
    onAccent = Color(onAccent.toInt()),
    danger = Color(danger.toInt()),
)

private fun WireTheme.toNative(): FeedbackDuckTheme = FeedbackDuckTheme(
    light = light.toNative(),
    dark = dark.toNative(),
    cardRadius = cardRadius.dp,
    controlRadius = controlRadius.dp,
    titleFont = fontFamilyOrDefault(titleFontFamily),
    bodyFont = fontFamilyOrDefault(bodyFontFamily),
)

private fun fontFamilyOrDefault(family: String?): FontFamily {
    val trimmed = family?.trim()?.takeIf { it.isNotEmpty() } ?: return FontFamily.Default
    return FontFamily(Typeface.create(trimmed, Typeface.NORMAL))
}
