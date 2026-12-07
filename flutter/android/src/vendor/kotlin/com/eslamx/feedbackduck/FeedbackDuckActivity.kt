package com.eslamx.feedbackduck

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.CompositionLocalProvider

/** Full-screen host Activity for the Form -> Preview -> Result feedback flow. */
class FeedbackDuckActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        val launchToken = launchTokenFrom(intent)
        if (FeedbackDuck.isStaleLaunch(launchToken)) {
            super.onCreate(savedInstanceState)
            finish()
            return
        }
        val config = FeedbackDuck.currentConfig()
        val formModel = FeedbackDuck.obtainFormModel()
        val strings = FeedbackDuck.currentStrings()
        if (config == null || formModel == null || strings == null) {
            super.onCreate(savedInstanceState)
            FeedbackDuck.markPresentationFailed(launchToken)
            finish()
            return
        }

        val darkTheme = FeedbackDuck.hostDarkTheme ?: isNightModeActive()
        val systemBarStyle = if (darkTheme) {
            SystemBarStyle.dark(Color.TRANSPARENT)
        } else {
            SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
        }
        enableEdgeToEdge(
            statusBarStyle = systemBarStyle,
            navigationBarStyle = systemBarStyle,
        )

        super.onCreate(savedInstanceState)

        setContent {
            CompositionLocalProvider(LocalFeedbackDuckStrings provides strings) {
                FeedbackDuckFlow(
                    model = formModel,
                    theme = config.theme,
                    darkTheme = darkTheme,
                    onClose = { finish() },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    override fun onStart() {
        super.onStart()
        FeedbackDuck.markPresented(true, launchTokenFrom(intent))
    }

    override fun onDestroy() {
        super.onDestroy()
        if (isFinishing) {
            FeedbackDuck.markPresented(false, launchTokenFrom(intent))
        }
    }

    private fun launchTokenFrom(sourceIntent: Intent?): Long =
        sourceIntent?.getLongExtra(FeedbackDuck.EXTRA_LAUNCH_TOKEN, FeedbackDuck.NO_LAUNCH_TOKEN)
            ?: FeedbackDuck.NO_LAUNCH_TOKEN

    private fun isNightModeActive(): Boolean {
        val mask = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return mask == Configuration.UI_MODE_NIGHT_YES
    }
}
