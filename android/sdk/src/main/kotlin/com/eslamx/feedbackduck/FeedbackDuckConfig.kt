package com.eslamx.feedbackduck

import android.net.Uri
import android.util.Log
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.net.URI

/** Controls the default visibility and user override behavior of bubble or shake triggers. */
enum class FeedbackDuckTrigger {
    Off,
    Beta,
    On,
}

/** Controls whether one optional form field is hidden, optional, or required. */
enum class FeedbackDuckFieldMode {
    Off,
    Optional,
    Required,
}

/** Controls whether optional voice notes are off or optional. */
enum class FeedbackDuckVoiceMode {
    Off,
    Optional,
}

/** Controls whether the optional "Record screen" entry points are shown. */
enum class FeedbackDuckVideoMode {
    Off,
    Optional,
}

/** Visibility rules for the optional form fields. */
data class FeedbackDuckFields(
    val title: FeedbackDuckFieldMode = FeedbackDuckFieldMode.Optional,
    val email: FeedbackDuckFieldMode = FeedbackDuckFieldMode.Optional,
    val screenshot: FeedbackDuckFieldMode = FeedbackDuckFieldMode.Optional,
    val markup: Boolean = true,
    val voice: FeedbackDuckVoiceMode = FeedbackDuckVoiceMode.Off,
    /** Screen video recording. Private repos only. Default [FeedbackDuckVideoMode.Off]. */
    val video: FeedbackDuckVideoMode = FeedbackDuckVideoMode.Off,
    /**
     * Opt-in microphone narration inside screen video. Private repos only. Default `false`.
     * Host apps that enable this must declare `RECORD_AUDIO` in their own manifest.
     */
    val videoAudio: Boolean = false,
)

/** The wire feedback kinds. The server still receives `bug`, `idea`, or `other`. */
enum class FeedbackDuckTypeKind {
    Bug,
    Idea,
    Other,
}

/** One entry in the ordered type picker. The app can rename, reorder, hide, or set an icon. */
data class FeedbackDuckTypeOption(
    val kind: FeedbackDuckTypeKind,
    val label: String? = null,
    val icon: ImageVector? = null,
) {
    companion object {
        val Defaults: List<FeedbackDuckTypeOption> = listOf(
            FeedbackDuckTypeOption(FeedbackDuckTypeKind.Bug),
            FeedbackDuckTypeOption(FeedbackDuckTypeKind.Idea),
            FeedbackDuckTypeOption(FeedbackDuckTypeKind.Other),
        )

        /** Drops duplicate kinds. An empty result falls back to the default list. */
        fun normalized(options: List<FeedbackDuckTypeOption>): List<FeedbackDuckTypeOption> {
            val unique = options.distinctBy { it.kind }
            return unique.ifEmpty { Defaults }
        }

        @Volatile
        private var didLogEmptyFallback = false

        /** Logs the empty-list fallback one time per process. */
        internal fun logEmptyFallbackOnce() {
            if (didLogEmptyFallback) return
            didLogEmptyFallback = true
            Log.w("FeedbackDuck", "types is empty. Using the default Bug, Idea, Other list.")
        }
    }
}

/** Where the form shows its Preview button. */
enum class FeedbackDuckPreviewPlacement {
    /** The button sits at the end of the form and scrolls with it. Nothing is pinned above the keyboard. */
    Inline,

    /** The button sits in the top bar, opposite Close. It stays visible while the user types. */
    TopBar,
}

/** One sound source. A null sound turns that sound off. */
sealed interface FeedbackDuckSoundSource {
    /** The quack file inside the SDK resources. */
    data object Bundled : FeedbackDuckSoundSource

    /** An app resource id, for example `R.raw.my_quack`. */
    data class Resource(val resId: Int) : FeedbackDuckSoundSource

    /** An app content or file URI. */
    data class UriSource(val uri: Uri) : FeedbackDuckSoundSource
}

/** Quack sound options. */
data class FeedbackDuckSounds(
    val enabled: Boolean = true,
    val open: FeedbackDuckSoundSource? = FeedbackDuckSoundSource.Bundled,
    val sent: FeedbackDuckSoundSource? = FeedbackDuckSoundSource.Bundled,
)

/** A public GitHub repository target. The slug is `owner/name`. */
data class FeedbackDuckPublicRepo(val slug: String)

internal fun FeedbackDuckTypeKind.toFeedbackType(): FeedbackType = when (this) {
    FeedbackDuckTypeKind.Bug -> FeedbackType.BUG
    FeedbackDuckTypeKind.Idea -> FeedbackType.IDEA
    FeedbackDuckTypeKind.Other -> FeedbackType.OTHER
}

internal fun FeedbackType.toPublicKind(): FeedbackDuckTypeKind = when (this) {
    FeedbackType.BUG -> FeedbackDuckTypeKind.Bug
    FeedbackType.IDEA -> FeedbackDuckTypeKind.Idea
    FeedbackType.OTHER -> FeedbackDuckTypeKind.Other
}

/** Color tokens for one theme mode (light or dark). */
data class FeedbackDuckPalette(
    val background: Color,
    val surface: Color,
    val inset: Color,
    val ink: Color,
    val muted: Color,
    val line: Color,
    val accent: Color,
    val onAccent: Color,
    val danger: Color,
)

/** Visual identity tokens for Feedback Duck screens and the floating bubble. */
data class FeedbackDuckTheme(
    val light: FeedbackDuckPalette = DefaultLightPalette,
    val dark: FeedbackDuckPalette = DefaultDarkPalette,
    val cardRadius: Dp = 14.dp,
    val controlRadius: Dp = 12.dp,
    val titleFont: FontFamily = FontFamily.Default,
    val bodyFont: FontFamily = FontFamily.Default,
) {
    companion object {
        val DefaultLightPalette = FeedbackDuckPalette(
            background = Color(0xFFFFFFFF),
            surface = Color(0xFFFFFFFF),
            inset = Color(0xFFF4F5F7),
            ink = Color(0xFF22272F),
            muted = Color(0xFF5F6877),
            line = Color(0xFFE1E4E8),
            accent = Color(0xFF495464),
            onAccent = Color(0xFFFFFFFF),
            danger = Color(0xFFB3261E),
        )

        val DefaultDarkPalette = FeedbackDuckPalette(
            background = Color(0xFF14171C),
            surface = Color(0xFF1E222A),
            inset = Color(0xFF1A1E25),
            ink = Color(0xFFF4F4F2),
            muted = Color(0xFFA9B0BC),
            line = Color(0xFF2E343E),
            accent = Color(0xFFE8E8E8),
            onAccent = Color(0xFF14171C),
            danger = Color(0xFFF2B8B5),
        )

        val Default = FeedbackDuckTheme()
    }
}

/** Configuration passed once at launch to [FeedbackDuck.configure]. */
data class FeedbackDuckConfig(
    val appId: String,
    val appName: String,
    val endpoint: String,
    val publicRepo: FeedbackDuckPublicRepo? = null,
    val bubble: FeedbackDuckTrigger = FeedbackDuckTrigger.Beta,
    val shake: FeedbackDuckTrigger = FeedbackDuckTrigger.Beta,
    val bubbleBottomInset: Dp = 100.dp,
    val fields: FeedbackDuckFields = FeedbackDuckFields(),
    val types: List<FeedbackDuckTypeOption> = FeedbackDuckTypeOption.Defaults,
    val sounds: FeedbackDuckSounds = FeedbackDuckSounds(),
    val strings: Map<String, String> = emptyMap(),
    val theme: FeedbackDuckTheme = FeedbackDuckTheme.Default,
    val branding: Boolean = true,
    val previewPlacement: FeedbackDuckPreviewPlacement = FeedbackDuckPreviewPlacement.Inline,
) {
    /** True when the target repository is public. Only [publicRepo] selects it. */
    internal val isPublic: Boolean
        get() = publicRepo != null

    /** The field modes after the public-repo policy. Public repos hide email, screenshots, voice, and video. */
    internal val effectiveFields: FeedbackDuckFields
        get() = if (isPublic) {
            fields.copy(
                email = FeedbackDuckFieldMode.Off,
                screenshot = FeedbackDuckFieldMode.Off,
                markup = false,
                voice = FeedbackDuckVoiceMode.Off,
                video = FeedbackDuckVideoMode.Off,
                videoAudio = false,
            )
        } else {
            fields
        }

    /** The normalized type list. An empty list falls back to all three kinds. */
    internal val resolvedTypes: List<FeedbackDuckTypeOption>
        get() = FeedbackDuckTypeOption.normalized(types)

    /** True when a public repo slug is present for the own-account link. */
    internal val hasPublicRepoSlug: Boolean
        get() = publicRepo?.slug?.trim()?.isNotEmpty() == true
}

/** Returns true when the endpoint is a clean https URI with a non-empty host and no user info. */
internal fun isValidEndpoint(endpoint: String): Boolean {
    if (endpoint.any { it.isWhitespace() }) return false
    return try {
        val uri = URI.create(endpoint)
        uri.scheme != null &&
            uri.scheme.equals("https", ignoreCase = true) &&
            !uri.host.isNullOrBlank() &&
            uri.userInfo == null
    } catch (_: IllegalArgumentException) {
        false
    }
}

/** Observable SDK preferences and presentation state. */
data class FeedbackDuckState(
    val bubbleEnabled: Boolean = false,
    val shakeEnabled: Boolean = false,
    val hasWaitingDraft: Boolean = false,
    val isPresented: Boolean = false,
    /** True while a screen video records. The bubble hides so it is not in the clip. */
    val isRecordingScreen: Boolean = false,
)
