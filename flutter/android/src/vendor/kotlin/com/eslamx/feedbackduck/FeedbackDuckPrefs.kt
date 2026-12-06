package com.eslamx.feedbackduck

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit

internal data class BubblePosition(
    val isTrailing: Boolean = true,
    val verticalFraction: Float = DEFAULT_VERTICAL_FRACTION,
) {
    companion object {
        const val DEFAULT_VERTICAL_FRACTION = 0.55f
    }
}

internal fun resolveTriggerEnabled(
    trigger: FeedbackDuckTrigger,
    isBetaBuild: Boolean,
    userChoice: Boolean?,
): Boolean = when (trigger) {
    FeedbackDuckTrigger.Off -> false
    FeedbackDuckTrigger.Beta -> userChoice ?: isBetaBuild
    FeedbackDuckTrigger.On -> userChoice ?: true
}

internal class FeedbackDuckPrefs(private val prefs: SharedPreferences) {
    fun bubbleUserChoice(): Boolean? =
        if (prefs.contains(KEY_BUBBLE_ENABLED)) prefs.getBoolean(KEY_BUBBLE_ENABLED, false) else null

    fun setBubbleUserChoice(enabled: Boolean) {
        prefs.edit { putBoolean(KEY_BUBBLE_ENABLED, enabled) }
    }

    fun shakeUserChoice(): Boolean? =
        if (prefs.contains(KEY_SHAKE_ENABLED)) prefs.getBoolean(KEY_SHAKE_ENABLED, false) else null

    fun setShakeUserChoice(enabled: Boolean) {
        prefs.edit { putBoolean(KEY_SHAKE_ENABLED, enabled) }
    }

    fun bubblePosition(): BubblePosition {
        val isTrailing = prefs.getBoolean(KEY_BUBBLE_IS_TRAILING, true)
        val fraction = prefs.getFloat(KEY_BUBBLE_VERTICAL_FRACTION, BubblePosition.DEFAULT_VERTICAL_FRACTION)
            .coerceIn(0f, 1f)
        return BubblePosition(isTrailing = isTrailing, verticalFraction = fraction)
    }

    fun setBubblePosition(position: BubblePosition) {
        prefs.edit {
            putBoolean(KEY_BUBBLE_IS_TRAILING, position.isTrailing)
            putFloat(KEY_BUBBLE_VERTICAL_FRACTION, position.verticalFraction.coerceIn(0f, 1f))
        }
    }

    companion object {
        const val PREFS_NAME = "feedback_duck"
        private const val KEY_BUBBLE_ENABLED = "bubble_enabled"
        private const val KEY_SHAKE_ENABLED = "shake_enabled"
        private const val KEY_BUBBLE_IS_TRAILING = "bubble_is_trailing"
        private const val KEY_BUBBLE_VERTICAL_FRACTION = "bubble_vertical_fraction"

        fun from(context: Context): FeedbackDuckPrefs =
            FeedbackDuckPrefs(context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE))
    }
}
