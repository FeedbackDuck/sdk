package com.eslamx.feedbackduck

import androidx.compose.ui.graphics.Color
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
    val isPublicRepo: Boolean = false,
    val bubble: FeedbackDuckTrigger = FeedbackDuckTrigger.Beta,
    val shake: FeedbackDuckTrigger = FeedbackDuckTrigger.Beta,
    val bubbleBottomInset: Dp = 100.dp,
    val theme: FeedbackDuckTheme = FeedbackDuckTheme.Default,
    val screenshots: Boolean = true,
    val branding: Boolean = true,
)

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
)
