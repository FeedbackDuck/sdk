package com.eslamx.feedbackduck

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.Drawable
import android.os.Bundle
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.core.graphics.drawable.toDrawable
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** Full-screen host Activity for the Form -> Preview -> Result feedback flow. */
class FeedbackDuckActivity : ComponentActivity() {
    private var originalDecorBackground: Drawable? = null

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
        FeedbackDuck.registerFormActivity(this)
        originalDecorBackground = window?.decorView?.background

        setContent {
            val uiState by formModel.uiState.collectAsStateWithLifecycle()
            // The form hides while recording: a transparent, passive window lets the sampler
            // copy the host window underneath it (decisions 4 and 16).
            LaunchedEffect(uiState.isRecordingScreen) {
                applyScreenRecordingWindow(uiState.isRecordingScreen)
            }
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
        FeedbackDuck.unregisterFormActivity(this)
        super.onDestroy()
        if (isFinishing) {
            FeedbackDuck.markPresented(false, launchTokenFrom(intent))
        }
    }

    private fun applyScreenRecordingWindow(recording: Boolean) {
        val currentWindow = window ?: return
        if (recording) {
            val imm = getSystemService(InputMethodManager::class.java)
            imm?.hideSoftInputFromWindow(currentWindow.decorView.windowToken, 0)
            currentWindow.addFlags(
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            )
            currentWindow.setBackgroundDrawable(Color.TRANSPARENT.toDrawable())
            currentWindow.decorView.setBackgroundColor(Color.TRANSPARENT)
        } else {
            currentWindow.clearFlags(
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            )
            // The theme keeps a transparent window background, so only the hide timer flag and
            // the decor background need to come back.
            currentWindow.setBackgroundDrawable(Color.TRANSPARENT.toDrawable())
            currentWindow.decorView.background = originalDecorBackground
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
