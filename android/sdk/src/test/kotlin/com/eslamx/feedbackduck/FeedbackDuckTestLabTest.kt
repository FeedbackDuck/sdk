package com.eslamx.feedbackduck

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Google Play pre-launch reports run on Firebase Test Lab devices. The robot crawler taps the
 * bubble and sends empty reports. On those devices the SDK hides every entry point.
 */
@RunWith(RobolectricTestRunner::class)
class FeedbackDuckTestLabTest {
    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.getSharedPreferences(FeedbackDuckPrefs.PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .clear()
            .commit()
        File(context.noBackupFilesDir, "feedback-duck").deleteRecursively()
        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, null)
        FeedbackDuck.resetForTesting()
    }

    @After
    fun tearDown() {
        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, null)
        FeedbackDuck.resetForTesting()
    }

    @Test
    fun detectsTestLabOnlyWhenSettingIsTrue() {
        assertFalse(isFirebaseTestLabDevice(context))

        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, "false")
        assertFalse(isFirebaseTestLabDevice(context))

        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, "true")
        assertTrue(isFirebaseTestLabDevice(context))
    }

    @Test
    fun testLabDeviceTurnsOffBubbleAndShakeEvenWhenOn() = runBlocking {
        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, "true")
        configureWithTriggersOn()

        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)

        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(true)

        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)
        // The test device never stores a choice that a real device could read later.
        val prefs = FeedbackDuckPrefs.from(context)
        assertEquals(null, prefs.bubbleUserChoice())
        assertEquals(null, prefs.shakeUserChoice())
    }

    @Test
    fun normalDeviceKeepsTriggersOn() = runBlocking {
        configureWithTriggersOn()

        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
        assertTrue(FeedbackDuck.state.value.shakeEnabled)
    }

    @Test
    fun testLabDeviceIgnoresProgrammaticPresent() = runBlocking {
        Settings.System.putString(context.contentResolver, TEST_LAB_SETTING, "true")
        configureWithTriggersOn()
        val recording = RecordingContext(context)

        FeedbackDuck.present(recording)

        assertEquals(0, recording.started.size)
        assertFalse(FeedbackDuck.state.value.isPresented)
    }

    @Test
    fun normalDevicePresentStartsTheForm() = runBlocking {
        configureWithTriggersOn()
        val recording = RecordingContext(context)

        FeedbackDuck.present(recording)

        assertEquals(1, recording.started.size)
    }

    private suspend fun configureWithTriggersOn() {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "test-app",
                appName = "Test App",
                bubble = FeedbackDuckTrigger.On,
                shake = FeedbackDuckTrigger.On,
            ),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()
    }

    private class RecordingContext(base: Context) : ContextWrapper(base) {
        val started = mutableListOf<Intent>()

        override fun startActivity(intent: Intent) {
            started += intent
        }
    }

    private companion object {
        const val TEST_LAB_SETTING = "firebase.test.lab"
    }
}
