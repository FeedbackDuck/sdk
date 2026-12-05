package com.eslamx.feedbackduck

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ApplicationInfo
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class FeedbackDuckTriggerAndPrefsTest {
    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.getSharedPreferences(FeedbackDuckPrefs.PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .clear()
            .commit()
        File(context.noBackupFilesDir, "feedback-duck").deleteRecursively()
        FeedbackDuck.resetForTesting()
    }

    @After
    fun tearDown() {
        FeedbackDuck.resetForTesting()
    }

    @Test
    fun triggerDefaultsCoverFullMatrix() {
        // Off always stays false regardless of beta flag or user choice
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Off, isBetaBuild = false, userChoice = null))
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Off, isBetaBuild = true, userChoice = null))
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Off, isBetaBuild = true, userChoice = true))
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Off, isBetaBuild = false, userChoice = true))

        // Beta defaults to isBetaBuild, overridden by userChoice
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Beta, isBetaBuild = false, userChoice = null))
        assertTrue(resolveTriggerEnabled(FeedbackDuckTrigger.Beta, isBetaBuild = true, userChoice = null))
        assertTrue(resolveTriggerEnabled(FeedbackDuckTrigger.Beta, isBetaBuild = false, userChoice = true))
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.Beta, isBetaBuild = true, userChoice = false))

        // On defaults to true, overridden by userChoice
        assertTrue(resolveTriggerEnabled(FeedbackDuckTrigger.On, isBetaBuild = false, userChoice = null))
        assertTrue(resolveTriggerEnabled(FeedbackDuckTrigger.On, isBetaBuild = true, userChoice = null))
        assertFalse(resolveTriggerEnabled(FeedbackDuckTrigger.On, isBetaBuild = false, userChoice = false))
        assertTrue(resolveTriggerEnabled(FeedbackDuckTrigger.On, isBetaBuild = true, userChoice = true))
    }

    @Test
    fun offTriggerIgnoresSetters() = runBlocking {
        context.applicationInfo.flags = context.applicationInfo.flags or ApplicationInfo.FLAG_DEBUGGABLE
        val job = FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "test-app",
                appName = "Test App",
                bubble = FeedbackDuckTrigger.Off,
                shake = FeedbackDuckTrigger.Off,
            ),
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        )
        job.join()

        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)

        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(true)

        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)
    }

    @Test
    fun userChoicesPersistAcrossReconfigure() = runBlocking {
        context.applicationInfo.flags = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE.inv()
        val firstConfig = FeedbackDuckConfig(
            endpoint = TEST_ENDPOINT,
            appId = "test-app",
            appName = "Test App",
            bubble = FeedbackDuckTrigger.Beta,
            shake = FeedbackDuckTrigger.On,
        )
        FeedbackDuck.configureInternal(
            context = context,
            config = firstConfig,
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertTrue(FeedbackDuck.state.value.shakeEnabled)

        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(false)

        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)

        // Reconfigure and verify user choices win over defaults
        FeedbackDuck.configureInternal(
            context = context,
            config = firstConfig,
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)
    }

    @Test
    fun presentBeforeConfigureThrowsInDebugAndNoOpsInRelease() {
        context.applicationInfo.flags = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE.inv()
        FeedbackDuck.present(context) // release: no-op

        context.applicationInfo.flags = context.applicationInfo.flags or ApplicationInfo.FLAG_DEBUGGABLE
        var threw = false
        try {
            FeedbackDuck.present(context)
        } catch (_: IllegalStateException) {
            threw = true
        }
        assertTrue(threw)
    }

    @Test
    fun launchAutoRetryRunsOnceWhenDraftLastResultWasRetryable() = runBlocking {
        val store = FeedbackDuckDraftStore(File(context.noBackupFilesDir, "feedback-duck"))
        val report = store.newReport(
            appId = "test-app",
            type = FeedbackType.BUG,
            message = "Saved crash note",
            title = null,
            email = null,
            diagnostics = FeedbackDiagnostics("16", "1.0", "1", "en-US"),
        )
        store.save(
            FeedbackDuckDraft(
                report = report,
                createdAtMillis = 100L,
                attemptCount = 1,
                lastResultRetryable = true,
            ),
        )

        var calls = 0
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App"),
            transport = FeedbackTransport { _, _ ->
                calls += 1
                FeedbackHttpResponse(201, "{\"reportId\":\"${report.reportId}\"}")
            },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        assertEquals(1, calls)
        assertFalse(FeedbackDuck.state.value.hasWaitingDraft)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun launchDoesNotRetryNonRetryableDraft() = runBlocking {
        val store = FeedbackDuckDraftStore(File(context.noBackupFilesDir, "feedback-duck"))
        val report = store.newReport(
            appId = "test-app",
            type = FeedbackType.BUG,
            message = "Bad note",
            title = null,
            email = null,
            diagnostics = FeedbackDiagnostics("16", "1.0", "1", "en-US"),
        )
        store.save(
            FeedbackDuckDraft(
                report = report,
                createdAtMillis = 100L,
                attemptCount = 1,
                lastResultRetryable = false,
            ),
        )

        var calls = 0
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App"),
            transport = FeedbackTransport { _, _ ->
                calls += 1
                FeedbackHttpResponse(201, "{}")
            },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        assertEquals(0, calls)
        assertTrue(FeedbackDuck.state.value.hasWaitingDraft)
    }

    @Test
    fun reopenedFormShowsSendingStateForInFlightIdAndClearsOnCompletion() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0

        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App"),
            transport = FeedbackTransport { _, _ ->
                calls += 1
                started.complete(Unit)
                release.await()
                FeedbackHttpResponse(201, "{}")
            },
            ioDispatcher = Dispatchers.IO,
        ).join()

        val firstForm = FeedbackDuck.obtainFormModel()!!
        firstForm.onMessageChanged("In-flight report")
        firstForm.onPreviewTapped().join()
        val sendJob = firstForm.onSendTapped()
        started.await()
        assertTrue(firstForm.uiState.value.isSending)

        // Simulate Activity finishing while send is still in flight.
        FeedbackDuck.markPresented(false)

        // Reopen the form while the send is still in flight.
        val reopenedForm = FeedbackDuck.obtainFormModel()!!
        val reopenedState = withTimeout(2_000) {
            reopenedForm.uiState.first { it.hasWaitingDraft && it.isSending }
        }
        assertTrue(reopenedState.hasWaitingDraft)
        assertTrue(reopenedState.isSending)

        // Tapping Send now for the same in-flight reportId does not double-send.
        reopenedForm.onSendWaitingDraftTapped().join()
        assertEquals(1, calls)

        release.complete(Unit)
        sendJob.join()
        withTimeout(2_000) {
            reopenedForm.uiState.first { !it.isSending && !it.hasWaitingDraft }
        }

        assertFalse(reopenedForm.uiState.value.isSending)
        assertFalse(reopenedForm.uiState.value.hasWaitingDraft)
        assertFalse(FeedbackDuck.state.value.hasWaitingDraft)
    }

    @Test
    fun isPresentedTracksActivityStartAndFinishingDestroyAndNeverSticksOnLaunchFailure() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App"),
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        val failingContext = object : ContextWrapper(context) {
            override fun startActivity(intent: Intent) {
                throw ActivityNotFoundException("no activity")
            }
        }
        FeedbackDuck.present(failingContext)
        assertFalse(FeedbackDuck.state.value.isPresented)

        val controller = Robolectric.buildActivity(FeedbackDuckActivity::class.java).create()
        assertFalse(FeedbackDuck.state.value.isPresented)

        controller.start()
        assertTrue(FeedbackDuck.state.value.isPresented)

        // Non-finishing destroy (rotation) keeps isPresented true.
        controller.stop().destroy()
        assertTrue(FeedbackDuck.state.value.isPresented)

        // Finishing destroy resets isPresented to false.
        val finishingController = Robolectric.buildActivity(FeedbackDuckActivity::class.java).create().start()
        assertTrue(FeedbackDuck.state.value.isPresented)
        finishingController.get().finish()
        finishingController.stop().destroy()
        assertFalse(FeedbackDuck.state.value.isPresented)
    }

    @Test
    fun brandingDefaultsToTrueStringResolvesAndMarkVectorBuilds() {
        val defaultConfig = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App")
        assertTrue(defaultConfig.branding)

        assertEquals("Sent with Feedback Duck", context.getString(R.string.feedback_footer_brand))

        val mark = FeedbackDuckMarkVector
        assertEquals(512f, mark.viewportWidth)
        assertEquals(512f, mark.viewportHeight)
        assertEquals(1, mark.root.size)
        val vectorPath = mark.root[0] as VectorPath
        assertEquals(PathFillType.EvenOdd, vectorPath.pathFillType)
        assertTrue(vectorPath.pathData.isNotEmpty())
    }

    @Test
    fun brandingFalseHidesOnlyFooterAndKeepsBubbleEnabled() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "test-app",
                appName = "Test App",
                bubble = FeedbackDuckTrigger.On,
                branding = false,
            ),
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        assertFalse(FeedbackDuck.currentConfig()!!.branding)
        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
    }

    @Test
    fun endpointValidationRejectsInvalidValues() {
        assertFalse(isValidEndpoint(""))
        assertFalse(isValidEndpoint("http://example.com/v1/feedback"))
        assertFalse(isValidEndpoint("https://user:pass@host.example.com/v1"))
        assertFalse(isValidEndpoint(" https://example.com"))
        assertFalse(isValidEndpoint("https://example.com "))
        assertFalse(isValidEndpoint("https://example.com/a b"))
        assertFalse(isValidEndpoint("https:///path"))
        assertTrue(isValidEndpoint("HTTPS://example.com"))
        assertTrue(isValidEndpoint("https://127.0.0.1:8080/v1"))
        assertTrue(isValidEndpoint("https://feedback.example.com/v1/feedback"))
    }

    @Test
    fun invalidEndpointNeverReachesTransport() = runBlocking {
        for (endpoint in listOf(
            "",
            "http://example.com/v1/feedback",
            "https://user:pass@host.example.com/v1",
            " https://example.com",
            "https://example.com ",
            "https://example.com/a b",
            "https:///path",
            "not a url",
            "https://",
        )) {
            FeedbackDuck.resetForTesting()
            var calls = 0
            val transport = FeedbackTransport { _, _ ->
                calls += 1
                FeedbackHttpResponse(201, "{}")
            }
            val config = FeedbackDuckConfig(appId = "demo", appName = "Demo", endpoint = endpoint)
            FeedbackDuck.configureInternal(
                context = context,
                config = config,
                transport = transport,
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
            assertEquals(0, calls)
            assertNull(FeedbackDuck.currentConfig())
        }
    }

    @Test
    fun invalidReconfigureStopsSendsToPreviousEndpoint() = runBlocking {
        FeedbackDuck.resetForTesting()
        val store = FeedbackDuckDraftStore(File(context.noBackupFilesDir, "feedback-duck"))
        val report = FeedbackReport(
            appId = "demo",
            reportId = "3f0c9a5e-6b21-4c0d-9e77-2a4b8d1c5e90",
            installId = "kM3nQ7pR2sT8vW1xY4zA6B",
            type = FeedbackType.BUG,
            message = "Saved earlier",
            title = null,
            email = null,
            diagnostics = FeedbackDiagnostics(
                osVersion = "15",
                appVersion = "1.0",
                build = "1",
                locale = "en-US",
            ),
        )
        store.save(
            FeedbackDuckDraft(
                report = report,
                createdAtMillis = 0L,
                attemptCount = 1,
                lastResultRetryable = true,
            ),
        )

        var calls = 0
        val transport = FeedbackTransport { _, _ ->
            calls += 1
            FeedbackHttpResponse(500, "{}")
        }

        val validConfig = FeedbackDuckConfig(appId = "demo", appName = "Demo", endpoint = TEST_ENDPOINT)
        FeedbackDuck.configureInternal(
            context = context,
            config = validConfig,
            transport = transport,
            ioDispatcher = Dispatchers.Unconfined,
        ).join()
        assertEquals(1, calls)

        val invalidConfig = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = "http://example.com/v1/feedback",
        )
        FeedbackDuck.configureInternal(
            context = context,
            config = invalidConfig,
            transport = transport,
            ioDispatcher = Dispatchers.Unconfined,
        ).join()
        assertNull(FeedbackDuck.currentConfig())
        assertEquals(1, calls)
        // No "Send now" path is left: the form model needs a live runtime.
        assertNull(FeedbackDuck.obtainFormModel())
        // A later launch with the same bad config still sends nothing.
        FeedbackDuck.configureInternal(
            context = context,
            config = invalidConfig,
            transport = transport,
            ioDispatcher = Dispatchers.Unconfined,
        ).join()
        assertEquals(1, calls)
    }
}
