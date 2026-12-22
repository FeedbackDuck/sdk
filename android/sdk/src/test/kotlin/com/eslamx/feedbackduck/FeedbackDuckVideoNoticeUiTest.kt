package com.eslamx.feedbackduck

import android.content.Context
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.sync.Mutex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/**
 * Form rendering for screen video notices (FeedbackDuck/sdk#20).
 * TooShort and CaptureFailed must render inline while no clip exists, matching iOS.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FeedbackDuckVideoNoticeUiTest {
    @get:Rule
    val composeRule = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()

    private val fixedDiagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    private val shortText: String
        get() = context.getString(R.string.feedback_form_video_notice_short)

    private val failedText: String
        get() = context.getString(R.string.feedback_form_video_notice_failed)

    private val largeText: String
        get() = context.getString(R.string.feedback_form_video_notice_large)

    private fun tempDirectory(): File = Files.createTempDirectory("feedback-duck-video-ui").toFile()

    private fun clipFile(bytes: Int = 64): File =
        File(tempDirectory(), "capture.mp4").apply { writeBytes(ByteArray(bytes) { 0x11 }) }

    private fun createModel(session: FakeScreenVideoSession): Pair<FeedbackDuckFormModel, FakeScreenVideoSession> {
        val store = FeedbackDuckDraftStore(tempDirectory())
        val client = FeedbackDuckClient(
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            isPublicRepo = false,
            endpoint = TEST_ENDPOINT,
        )
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "demo-android",
                appName = "Demo",
                fields = FeedbackDuckFields(video = FeedbackDuckVideoMode.Optional),
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
            draftMutex = Mutex(),
            inFlightMutex = Mutex(),
            inFlightIds = mutableSetOf(),
            screenVideoSession = session,
        )
        return model to session
    }

    private fun setFormContent(model: FeedbackDuckFormModel) {
        val strings = FeedbackDuckStrings(context.applicationContext, "Demo", emptyMap())
        composeRule.setContent {
            CompositionLocalProvider(LocalFeedbackDuckStrings provides strings) {
                FeedbackDuckFlow(
                    model = model,
                    theme = FeedbackDuckTheme.Default,
                    darkTheme = false,
                    onClose = {},
                )
            }
        }
        composeRule.waitForIdle()
    }

    @Test
    fun tooShortNoticeIsVisibleWithoutAClip() {
        val session = FakeScreenVideoSession()
        val (model, _) = createModel(session)
        setFormContent(model)

        assertTrue(model.beginScreenRecording())
        val file = clipFile(bytes = 8)
        session.finish(file, durationMs = 900L, sizeBytes = 8L, reason = ScreenVideoStopReason.User)
        composeRule.waitForIdle()

        assertNull(model.uiState.value.videoClip)
        assertEquals(ScreenVideoNotice.TooShort, model.uiState.value.videoNotice)
        assertFalse(file.exists())
        composeRule.onNodeWithTag("feedback.video.row").assertDoesNotExist()
        composeRule.onNodeWithTag("feedback.video.notice").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText(shortText).assertExists()
    }

    @Test
    fun captureFailedNoticeIsVisibleWithoutAClip() {
        val session = FakeScreenVideoSession()
        val (model, _) = createModel(session)
        setFormContent(model)

        assertTrue(model.beginScreenRecording())
        session.fail(FeedbackProblem.VIDEO_INVALID)
        composeRule.waitForIdle()

        assertNull(model.uiState.value.videoClip)
        assertEquals(ScreenVideoNotice.CaptureFailed, model.uiState.value.videoNotice)
        composeRule.onNodeWithTag("feedback.video.row").assertDoesNotExist()
        composeRule.onNodeWithTag("feedback.video.notice").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText(failedText).assertExists()
    }

    @Test
    fun clipCardNoticeBehaviorIsUnchangedWhenAClipExists() {
        val session = FakeScreenVideoSession()
        val (model, _) = createModel(session)
        setFormContent(model)

        assertTrue(model.beginScreenRecording())
        val file = clipFile(bytes = 32)
        session.finish(
            file,
            durationMs = 3_000L,
            sizeBytes = ScreenVideoRules.MAX_FILE_BYTES + 1L,
            reason = ScreenVideoStopReason.User,
        )
        composeRule.waitForIdle()

        assertNotNull(model.uiState.value.videoClip)
        assertEquals(ScreenVideoNotice.TooLarge, model.uiState.value.videoNotice)
        composeRule.onNodeWithTag("feedback.video.row").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithTag("feedback.video.notice").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText(largeText).assertExists()
    }

    @Test
    fun aVeryShortVideoShowsWhyPreviewIsOffUntilTheMessageHasText() {
        val session = FakeScreenVideoSession()
        val (model, _) = createModel(session)
        setFormContent(model)

        assertTrue(model.beginScreenRecording())
        session.finish(clipFile(), durationMs = 2_000L, sizeBytes = 64L, reason = ScreenVideoStopReason.User)
        model.onTitleChanged("Only a title")
        model.onMessageChanged("   ")
        composeRule.waitForIdle()

        val needsText = context.getString(R.string.feedback_form_video_notice_needs_text)
        composeRule.onNodeWithText(needsText).performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithTag("feedback.form.preview").assertIsNotEnabled()

        model.onMessageChanged("The list jumps")
        composeRule.waitForIdle()
        composeRule.onNodeWithText(needsText).assertDoesNotExist()
        composeRule.onNodeWithTag("feedback.form.preview").assertIsEnabled()
    }

    @Test
    fun startingANewRecordingClearsTheNotice() {
        val session = FakeScreenVideoSession()
        val (model, _) = createModel(session)
        setFormContent(model)

        assertTrue(model.beginScreenRecording())
        session.finish(clipFile(bytes = 8), durationMs = 900L, sizeBytes = 8L, reason = ScreenVideoStopReason.User)
        composeRule.waitForIdle()
        assertEquals(ScreenVideoNotice.TooShort, model.uiState.value.videoNotice)
        composeRule.onNodeWithTag("feedback.video.notice").performScrollTo().assertIsDisplayed()

        assertTrue(model.beginScreenRecording())
        assertNull(model.uiState.value.videoNotice)

        session.finish(clipFile(bytes = 64), durationMs = 6_000L, sizeBytes = 64L, reason = ScreenVideoStopReason.User)
        composeRule.waitForIdle()

        assertEquals(null, model.uiState.value.videoNotice)
        assertNotNull(model.uiState.value.videoClip)
        composeRule.onNodeWithTag("feedback.video.row").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithTag("feedback.video.notice").assertDoesNotExist()
    }

    private class FakeScreenVideoSession : ScreenVideoSession {
        private var listener: ScreenVideoSessionListener? = null
        private var active = false

        override val isActive: Boolean
            get() = active

        override fun start(listener: ScreenVideoSessionListener, includeAudio: Boolean): Boolean {
            this.listener = listener
            active = true
            listener.onScreenVideoStarted()
            return true
        }

        override fun stop(reason: ScreenVideoStopReason) = Unit

        override fun cancel() {
            active = false
            listener?.onScreenVideoDiscarded(ScreenVideoStopReason.User)
        }

        override fun onInterruption(reason: ScreenVideoStopReason) = Unit

        override fun detachListener() {
            listener = null
        }

        fun finish(
            file: File,
            durationMs: Long,
            sizeBytes: Long,
            reason: ScreenVideoStopReason,
            hasAudio: Boolean = false,
        ) {
            active = false
            listener?.onScreenVideoStopped(ScreenVideoResult(file, durationMs, sizeBytes, hasAudio), reason)
        }

        fun fail(problem: FeedbackProblem) {
            active = false
            listener?.onScreenVideoFailed(problem)
        }
    }
}
