package com.eslamx.feedbackduck.reactnative

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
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
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import expo.modules.kotlin.records.Field
import expo.modules.kotlin.records.Record
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

private class RgbaColorRecord : Record {
  @Field var r: Double = 0.0
  @Field var g: Double = 0.0
  @Field var b: Double = 0.0
  @Field var a: Double = 1.0
}

private class PaletteRecord : Record {
  @Field var background: RgbaColorRecord? = null
  @Field var surface: RgbaColorRecord? = null
  @Field var inset: RgbaColorRecord? = null
  @Field var ink: RgbaColorRecord? = null
  @Field var muted: RgbaColorRecord? = null
  @Field var line: RgbaColorRecord? = null
  @Field var accent: RgbaColorRecord? = null
  @Field var onAccent: RgbaColorRecord? = null
  @Field var danger: RgbaColorRecord? = null
}

private class ThemeRecord : Record {
  @Field var light: PaletteRecord? = null
  @Field var dark: PaletteRecord? = null
  @Field var cardRadius: Double? = null
  @Field var controlRadius: Double? = null
  @Field var bodyFontFamily: String? = null
  @Field var titleFontFamily: String? = null
}

private class FieldsRecord : Record {
  @Field var title: String = "optional"
  @Field var email: String = "optional"
  @Field var screenshot: String = "optional"
  @Field var markup: Boolean = true
  @Field var voice: String = "off"
  @Field var video: String = "off"
  @Field var videoAudio: Boolean = false
}

private class TypeOptionRecord : Record {
  @Field var kind: String = "bug"
  @Field var label: String? = null
  @Field var androidIcon: String? = null
}

private class SoundSourceRecord : Record {
  @Field var kind: String = "bundled"
  @Field var uri: String? = null
}

private class SoundsRecord : Record {
  @Field var enabled: Boolean = true
  @Field var open: SoundSourceRecord? = null
  @Field var sent: SoundSourceRecord? = null
}

private class ConfigRecord : Record {
  @Field var appId: String = ""
  @Field var appName: String = ""
  @Field var endpoint: String = ""
  @Field var publicRepoSlug: String? = null
  @Field var bubble: String = "beta"
  @Field var shake: String = "beta"
  @Field var bubbleBottomInset: Double = 100.0
  @Field var fields: FieldsRecord? = null
  @Field var types: List<TypeOptionRecord>? = null
  @Field var sounds: SoundsRecord? = null
  @Field var strings: Map<String, String>? = null
  @Field var theme: ThemeRecord? = null
  @Field var branding: Boolean = true
  @Field var previewPlacement: String = "inline"
  @Field var attachOverlay: Boolean = true
}

class FeedbackDuckModule : Module() {
  private val mainHandler = Handler(Looper.getMainLooper())
  private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
  private var stateJob: Job? = null

  @Volatile private var shouldAttachOverlay = true
  @Volatile private var isConfigured = false

  override fun definition() = ModuleDefinition {
    Name("FeedbackDuckReactNative")

    Events("onStateChange")

    Function("configure") { record: ConfigRecord ->
      val context = appContext.reactContext ?: appContext.currentActivity
      if (context == null) {
        Log.e(TAG, "Cannot configure FeedbackDuck without an Android Context.")
      } else {
        val config = record.toNativeConfig(context)
        shouldAttachOverlay = record.attachOverlay
        isConfigured = true
        FeedbackDuck.configure(context, config)
        val activity = appContext.currentActivity
        if (activity != null) {
          if (shouldAttachOverlay) {
            FeedbackDuck.attachOverlay(activity)
          } else {
            FeedbackDuck.detachOverlay(activity)
          }
        }
      }
    }

    Function("disable") {
      val context = appContext.reactContext ?: appContext.currentActivity
      if (context != null) {
        shouldAttachOverlay = false
        isConfigured = false
        val invalidConfig = FeedbackDuckConfig(
          appId = "disabled",
          appName = "",
          endpoint = "invalid://disabled",
        )
        FeedbackDuck.configure(context, invalidConfig)
        val activity = appContext.currentActivity
        if (activity != null) {
          FeedbackDuck.detachOverlay(activity)
        }
      }
    }

    Function("present") {
      val target = appContext.currentActivity ?: appContext.reactContext
      if (target == null) {
        Log.w(TAG, "FeedbackDuck.present() ignored because no Android Context is available.")
      } else {
        mainHandler.post {
          FeedbackDuck.present(target)
        }
      }
    }

    Function("setBubbleEnabled") { enabled: Boolean ->
      mainHandler.post {
        FeedbackDuck.setBubbleEnabled(enabled)
      }
      Unit
    }

    Function("setShakeEnabled") { enabled: Boolean ->
      mainHandler.post {
        FeedbackDuck.setShakeEnabled(enabled)
      }
      Unit
    }

    Function("attachOverlay") {
      shouldAttachOverlay = true
      val activity = appContext.currentActivity
      if (activity != null) {
        FeedbackDuck.attachOverlay(activity)
      }
    }

    Function("detachOverlay") {
      shouldAttachOverlay = false
      val activity = appContext.currentActivity
      if (activity != null) {
        FeedbackDuck.detachOverlay(activity)
      }
    }

    Function("getState") {
      FeedbackDuck.state.value.toMap()
    }

    OnStartObserving("onStateChange") {
      startObservingState()
    }

    OnStopObserving("onStateChange") {
      stopObservingState()
    }

    OnActivityEntersForeground {
      if (isConfigured && shouldAttachOverlay) {
        appContext.currentActivity?.let { FeedbackDuck.attachOverlay(it) }
      }
    }

    OnActivityDestroys {
      appContext.currentActivity?.let { FeedbackDuck.detachOverlay(it) }
    }

    OnDestroy {
      stopObservingState()
      scope.cancel()
    }
  }

  private fun startObservingState() {
    if (stateJob != null) return
    stateJob = scope.launch {
      FeedbackDuck.state
        .collect { state ->
          sendEvent("onStateChange", state.toMap())
        }
    }
  }

  private fun stopObservingState() {
    stateJob?.cancel()
    stateJob = null
  }

  private fun FeedbackDuckState.toMap(): Map<String, Boolean> = mapOf(
    "bubbleEnabled" to bubbleEnabled,
    "shakeEnabled" to shakeEnabled,
    "hasWaitingDraft" to hasWaitingDraft,
    "isPresented" to isPresented,
  )

  private fun ConfigRecord.toNativeConfig(context: Context): FeedbackDuckConfig {
    val fieldsRecord = fields ?: FieldsRecord()
    val soundsRecord = sounds ?: SoundsRecord()
    return FeedbackDuckConfig(
      appId = appId,
      appName = appName,
      endpoint = endpoint,
      publicRepo = publicRepoSlug?.let { FeedbackDuckPublicRepo(it) },
      bubble = parseTrigger(bubble),
      shake = parseTrigger(shake),
      bubbleBottomInset = bubbleBottomInset.dp,
      fields = FeedbackDuckFields(
        title = parseFieldMode(fieldsRecord.title),
        email = parseFieldMode(fieldsRecord.email),
        screenshot = parseFieldMode(fieldsRecord.screenshot),
        markup = fieldsRecord.markup,
        voice = parseVoiceMode(fieldsRecord.voice),
        video = parseVideoMode(fieldsRecord.video),
        videoAudio = fieldsRecord.videoAudio,
      ),
      types = types?.mapNotNull { it.toNativeOption() } ?: FeedbackDuckTypeOption.Defaults,
      sounds = FeedbackDuckSounds(
        enabled = soundsRecord.enabled,
        open = soundsRecord.open.toNativeSound(context),
        sent = soundsRecord.sent.toNativeSound(context),
      ),
      strings = strings ?: emptyMap(),
      theme = theme?.toNativeTheme() ?: FeedbackDuckTheme.Default,
      branding = branding,
      previewPlacement = parsePreviewPlacement(previewPlacement),
    )
  }

  private fun TypeOptionRecord.toNativeOption(): FeedbackDuckTypeOption? {
    val parsedKind = when (kind) {
      "bug" -> FeedbackDuckTypeKind.Bug
      "idea" -> FeedbackDuckTypeKind.Idea
      "other" -> FeedbackDuckTypeKind.Other
      else -> return null
    }
    return FeedbackDuckTypeOption(
      kind = parsedKind,
      label = label,
      icon = MaterialIconsMap.resolve(androidIcon),
    )
  }

  private fun SoundSourceRecord?.toNativeSound(context: Context): FeedbackDuckSoundSource? {
    if (this == null) return FeedbackDuckSoundSource.Bundled
    return when (kind) {
      "none" -> null
      "uri" -> {
        val raw = uri?.trim().orEmpty()
        if (raw.isEmpty()) return null
        val parsed = Uri.parse(raw)
        if (parsed.scheme.isNullOrEmpty()) {
          val resName = raw.substringBeforeLast('.')
          val rawId = context.resources.getIdentifier(resName, "raw", context.packageName)
          if (rawId != 0) {
            FeedbackDuckSoundSource.Resource(rawId)
          } else {
            val drawableId = context.resources.getIdentifier(resName, "drawable", context.packageName)
            if (drawableId != 0) {
              FeedbackDuckSoundSource.Resource(drawableId)
            } else {
              FeedbackDuckSoundSource.UriSource(parsed)
            }
          }
        } else {
          FeedbackDuckSoundSource.UriSource(parsed)
        }
      }
      else -> FeedbackDuckSoundSource.Bundled
    }
  }

  private fun ThemeRecord.toNativeTheme(): FeedbackDuckTheme = FeedbackDuckTheme(
    light = light?.merged(FeedbackDuckTheme.DefaultLightPalette)
      ?: FeedbackDuckTheme.DefaultLightPalette,
    dark = dark?.merged(FeedbackDuckTheme.DefaultDarkPalette)
      ?: FeedbackDuckTheme.DefaultDarkPalette,
    cardRadius = (cardRadius ?: 14.0).dp,
    controlRadius = (controlRadius ?: 12.0).dp,
    titleFont = parseFontFamily(titleFontFamily),
    bodyFont = parseFontFamily(bodyFontFamily),
  )

  private fun PaletteRecord.merged(base: FeedbackDuckPalette): FeedbackDuckPalette =
    FeedbackDuckPalette(
      background = background?.toComposeColor() ?: base.background,
      surface = surface?.toComposeColor() ?: base.surface,
      inset = inset?.toComposeColor() ?: base.inset,
      ink = ink?.toComposeColor() ?: base.ink,
      muted = muted?.toComposeColor() ?: base.muted,
      line = line?.toComposeColor() ?: base.line,
      accent = accent?.toComposeColor() ?: base.accent,
      onAccent = onAccent?.toComposeColor() ?: base.onAccent,
      danger = danger?.toComposeColor() ?: base.danger,
    )

  private fun RgbaColorRecord.toComposeColor(): Color {
    val red = r.coerceIn(0.0, 255.0).toInt()
    val green = g.coerceIn(0.0, 255.0).toInt()
    val blue = b.coerceIn(0.0, 255.0).toInt()
    val alpha = (a.coerceIn(0.0, 1.0) * 255.0).toInt()
    return Color(red = red, green = green, blue = blue, alpha = alpha)
  }

  private fun parseFontFamily(name: String?): FontFamily = when (name?.trim()?.lowercase()) {
    "serif" -> FontFamily.Serif
    "sans-serif", "sans" -> FontFamily.SansSerif
    "monospace", "mono" -> FontFamily.Monospace
    "cursive" -> FontFamily.Cursive
    else -> FontFamily.Default
  }

  private fun parseTrigger(value: String): FeedbackDuckTrigger = when (value) {
    "off" -> FeedbackDuckTrigger.Off
    "on" -> FeedbackDuckTrigger.On
    else -> FeedbackDuckTrigger.Beta
  }

  private fun parseFieldMode(value: String): FeedbackDuckFieldMode = when (value) {
    "off" -> FeedbackDuckFieldMode.Off
    "required" -> FeedbackDuckFieldMode.Required
    else -> FeedbackDuckFieldMode.Optional
  }

  private fun parseVoiceMode(value: String): FeedbackDuckVoiceMode = when (value) {
    "optional" -> FeedbackDuckVoiceMode.Optional
    else -> FeedbackDuckVoiceMode.Off
  }

  private fun parseVideoMode(value: String): FeedbackDuckVideoMode = when (value) {
    "optional" -> FeedbackDuckVideoMode.Optional
    else -> FeedbackDuckVideoMode.Off
  }

  private fun parsePreviewPlacement(value: String): FeedbackDuckPreviewPlacement = when (value) {
    "topBar" -> FeedbackDuckPreviewPlacement.TopBar
    else -> FeedbackDuckPreviewPlacement.Inline
  }

  private companion object {
    const val TAG = "FeedbackDuckRN"
  }
}
