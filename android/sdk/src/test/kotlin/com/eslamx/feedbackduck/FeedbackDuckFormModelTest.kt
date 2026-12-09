package com.eslamx.feedbackduck

import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedbackDuckFormModelTest {
    private val fixedDiagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    private fun newModel(
        isPublicRepo: Boolean = false,
        voiceMode: FeedbackDuckVoiceMode = FeedbackDuckVoiceMode.Off,
        scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
        diagnosticsProvider: () -> FeedbackDiagnostics = { fixedDiagnostics },
        inFlightMutex: Mutex = Mutex(),
        inFlightIds: MutableSet<String> = mutableSetOf(),
        draftMutex: Mutex = Mutex(),
        storeOverride: FeedbackDuckDraftStore? = null,
        handler: suspend (FeedbackHttpRequest) -> FeedbackHttpResponse = { FeedbackHttpResponse(201, "{}") },
    ): Pair<FeedbackDuckFormModel, FeedbackDuckDraftStore> {
        val store = storeOverride ?: FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-form").toFile())
        val client = FeedbackDuckClient(
            transport = FeedbackTransport { request -> handler(request) },
            isPublicRepo = isPublicRepo,
            endpoint = TEST_ENDPOINT,
        )
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "demo-android",
                appName = "Demo",
                fields = FeedbackDuckFields(voice = voiceMode),
                publicRepo = if (isPublicRepo) FeedbackDuckPublicRepo("a/b") else null,
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = diagnosticsProvider,
            scope = scope,
            draftMutex = draftMutex,
            inFlightMutex = inFlightMutex,
            inFlightIds = inFlightIds,
        )
        return model to store
    }

    @Test
    fun previewDisabledUntilNonBlankMessageAndHintsAppearPerField() = runBlocking {
        val (model, _) = newModel()
        assertFalse(model.uiState.value.canPreview)

        model.onMessageChanged("   \n ")
        assertFalse(model.uiState.value.canPreview)
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertEquals(FeedbackFormFieldError.MESSAGE_EMPTY, model.uiState.value.messageError)

        model.onMessageChanged("Valid body")
        assertNull(model.uiState.value.messageError)
        assertTrue(model.uiState.value.canPreview)

        model.onTitleChanged("t".repeat(121))
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertEquals(FeedbackFormFieldError.TITLE_TOO_LONG, model.uiState.value.titleError)

        model.onTitleChanged("Short title")
        assertNull(model.uiState.value.titleError)

        model.onEmailChanged("bad-email")
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertEquals(FeedbackFormFieldError.EMAIL_INVALID, model.uiState.value.emailError)

        model.onEmailChanged("user@example.com")
        assertNull(model.uiState.value.emailError)
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
        assertEquals("Short title", model.uiState.value.preview?.title)
        assertEquals("user@example.com", model.uiState.value.preview?.email)
    }

    @Test
    fun deliveredSendSavesThenClearsMatchingDraft() = runBlocking {
        var sentBody = ""
        val (model, store) = newModel { request ->
            sentBody = reportJsonString(request)
            val reportId = FeedbackJson.textField(sentBody, "reportId")!!
            FeedbackHttpResponse(201, "{\"reportId\":\"$reportId\"}")
        }

        model.onTypeChanged(FeedbackType.IDEA)
        model.onTitleChanged("Add widget")
        model.onMessageChanged("Please add a home widget")
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)

        model.onSendTapped().join()

        val state = model.uiState.value
        assertEquals(FeedbackDuckScreen.Result, state.screen)
        assertTrue(state.result is FeedbackDuckResult.Delivered)
        assertFalse(state.hasWaitingDraft)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        assertTrue(sentBody.contains("\"type\":\"idea\""))
    }

    @Test
    fun retryResponseKeepsDraftAndSendNowClearsWhenRecovered() = runBlocking {
        var attempt = 0
        val (model, store) = newModel { request ->
            attempt += 1
            val reportId = FeedbackJson.textField(reportJsonString(request), "reportId")!!
            if (attempt == 1) {
                FeedbackHttpResponse(429, "", retryAfterSeconds = 30)
            } else {
                FeedbackHttpResponse(201, "{\"reportId\":\"$reportId\"}")
            }
        }

        model.onMessageChanged("Backup fails")
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val retryState = model.uiState.value
        assertEquals(FeedbackDuckScreen.Result, retryState.screen)
        assertEquals(FeedbackDuckResult.Retry(30), retryState.result)
        assertTrue(retryState.hasWaitingDraft)
        assertTrue(retryState.isDraftSaved)
        assertEquals("Backup fails", retryState.waitingDraftLabel)
        val stored = store.load()
        assertTrue(stored is FeedbackDuckDraftLoad.Found)
        assertTrue((stored as FeedbackDuckDraftLoad.Found).draft.shouldRetryOnLaunch())

        model.onSendWaitingDraftTapped().join()

        val deliveredState = model.uiState.value
        assertEquals(FeedbackDuckScreen.Result, deliveredState.screen)
        assertTrue(deliveredState.result is FeedbackDuckResult.Delivered)
        assertFalse(deliveredState.hasWaitingDraft)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun bodyReportIdIsIgnoredAndRequestReportIdClearsDraft() = runBlocking {
        var requestReportId = ""
        val (model, store) = newModel { request ->
            requestReportId = FeedbackJson.textField(reportJsonString(request), "reportId")!!
            FeedbackHttpResponse(201, "{\"reportId\":\"different-report-id\"}")
        }

        model.onMessageChanged("Clear using request id")
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val delivered = model.uiState.value.result as FeedbackDuckResult.Delivered
        assertEquals(requestReportId, delivered.reportId)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        assertFalse(model.uiState.value.hasWaitingDraft)
    }

    @Test
    fun discardAndEditFromRejectedBehavePerContract() = runBlocking {
        val (model, store) = newModel {
            FeedbackHttpResponse(400, "{\"error\":\"invalid:email\"}")
        }

        model.onMessageChanged("Cannot reach NAS")
        model.onEmailChanged("a@b.co")
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        assertEquals(FeedbackDuckResult.Rejected(400, "email"), model.uiState.value.result)
        assertTrue(model.uiState.value.hasWaitingDraft)

        model.onEditFromResult()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertEquals(FeedbackFormFieldError.EMAIL_INVALID, model.uiState.value.emailError)
        assertNull(model.uiState.value.titleError)
        assertNull(model.uiState.value.messageError)
        assertEquals("Cannot reach NAS", model.uiState.value.message)

        model.onDiscardWaitingDraftTapped().join()
        assertFalse(model.uiState.value.hasWaitingDraft)
        assertNull(model.uiState.value.waitingDraftLabel)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun rejectedFieldMappingCoversTitleEmailMessageAndUnknownOrNull() = runBlocking {
        var errorPayload = "{\"error\":\"invalid:title\"}"
        val (model, _) = newModel { FeedbackHttpResponse(400, errorPayload) }

        model.onTitleChanged("Title")
        model.onMessageChanged("Message body")
        model.onEmailChanged("a@b.co")
        model.onPreviewTapped().join()
        model.onSendTapped().join()
        model.onEditFromResult()
        assertEquals(FeedbackFormFieldError.TITLE_INVALID, model.uiState.value.titleError)
        assertNull(model.uiState.value.messageError)
        assertNull(model.uiState.value.emailError)

        errorPayload = "{\"error\":\"invalid:message\"}"
        model.onPreviewTapped().join()
        model.onSendTapped().join()
        model.onEditFromResult()
        assertEquals(FeedbackFormFieldError.MESSAGE_INVALID, model.uiState.value.messageError)
        assertNull(model.uiState.value.titleError)
        assertNull(model.uiState.value.emailError)

        errorPayload = "{\"error\":\"invalid:other_field\"}"
        model.onPreviewTapped().join()
        model.onSendTapped().join()
        model.onEditFromResult()
        assertNull(model.uiState.value.titleError)
        assertNull(model.uiState.value.messageError)
        assertNull(model.uiState.value.emailError)

        errorPayload = "{\"error\":\"bad_json\"}"
        model.onPreviewTapped().join()
        model.onSendTapped().join()
        model.onEditFromResult()
        assertNull(model.uiState.value.titleError)
        assertNull(model.uiState.value.messageError)
        assertNull(model.uiState.value.emailError)
    }

    @Test
    fun publicRepoIgnoresInvalidEmailAndOmitsFromPreview() = runBlocking {
        val (model, _) = newModel(isPublicRepo = true)
        model.onMessageChanged("Public report")
        model.onEmailChanged("not-an-email")
        model.onPreviewTapped().join()
        val preview = model.uiState.value.preview
        assertNotNull(preview)
        assertNull(preview?.email)
        assertTrue(preview?.isPublicRepo == true)
    }

    @Test
    fun inFlightGuardMakesSecondSendOfSameReportIdANoOp() = runBlocking {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-inflight").toFile())
        val report = store.newReport(
            appId = "demo-android",
            type = FeedbackType.BUG,
            message = "Waiting report",
            title = null,
            email = null,
            diagnostics = fixedDiagnostics,
        )
        store.save(FeedbackDuckDraft(report = report, createdAtMillis = 100L, attemptCount = 1, lastResultRetryable = true))

        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var transportCalls = 0
        val inFlightMutex = Mutex()
        val inFlightIds = mutableSetOf<String>()
        val draftMutex = Mutex()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        val executor = FeedbackSendExecutor(
            draftStore = store,
            client = FeedbackDuckClient(
                FeedbackTransport { _ ->
                    transportCalls += 1
                    started.complete(Unit)
                    release.await()
                    FeedbackHttpResponse(201, "{}")
                },
                endpoint = TEST_ENDPOINT,
            ),
            draftMutex = draftMutex,
            inFlightMutex = inFlightMutex,
            inFlightIds = inFlightIds,
        )

        val (model, _) = newModel(
            scope = scope,
            inFlightMutex = inFlightMutex,
            inFlightIds = inFlightIds,
            draftMutex = draftMutex,
            storeOverride = store,
        ) {
            transportCalls += 1
            FeedbackHttpResponse(201, "{}")
        }

        val firstJob = scope.launch { executor.executeSend(report, wasInitiallySaved = true) }
        started.await()

        model.refreshWaitingDraft().join()
        assertTrue(model.uiState.value.isSending)

        // Second send of the same reportId must be a no-op.
        model.onSendWaitingDraftTapped().join()
        assertEquals(1, transportCalls)

        release.complete(Unit)
        firstJob.join()
        assertEquals(1, transportCalls)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        scope.cancel()
    }

    @Test
    fun resultAppliesOnlyToMatchingReportIdWhenDraftChangesMidFlight() = runBlocking {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-match").toFile())
        val firstReport = store.newReport(
            appId = "demo-android",
            type = FeedbackType.BUG,
            message = "First report",
            title = null,
            email = null,
            diagnostics = fixedDiagnostics,
        )
        val secondReport = store.newReport(
            appId = "demo-android",
            type = FeedbackType.IDEA,
            message = "Second report",
            title = null,
            email = null,
            diagnostics = fixedDiagnostics,
        )
        store.save(FeedbackDuckDraft(report = firstReport, createdAtMillis = 100L))

        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val executor = FeedbackSendExecutor(
            draftStore = store,
            client = FeedbackDuckClient(
                FeedbackTransport { _ ->
                    started.complete(Unit)
                    release.await()
                    FeedbackHttpResponse(500, "")
                },
                endpoint = TEST_ENDPOINT,
            ),
            draftMutex = Mutex(),
            inFlightMutex = Mutex(),
            inFlightIds = mutableSetOf(),
        )

        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val sendJob = scope.launch { executor.executeSend(firstReport, wasInitiallySaved = true) }
        started.await()

        // Replace stored draft with secondReport while firstReport is in flight.
        val secondDraft = FeedbackDuckDraft(report = secondReport, createdAtMillis = 200L)
        store.save(secondDraft)

        release.complete(Unit)
        sendJob.join()

        val loaded = store.load() as FeedbackDuckDraftLoad.Found
        assertEquals(secondReport.reportId, loaded.draft.report.reportId)
        assertEquals(0, loaded.draft.attemptCount)
        scope.cancel()
    }

    @Test
    fun sendSurvivesCancellationOfCallerCollectingScope() = runBlocking {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-survive").toFile())
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val runtimeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        val (model, _) = newModel(
            scope = runtimeScope,
            storeOverride = store,
        ) {
            started.complete(Unit)
            release.await()
            FeedbackHttpResponse(201, "{}")
        }

        val collectingScope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val collectJob = collectingScope.launch {
            model.uiState.collect()
        }

        model.onMessageChanged("Survive UI close")
        model.onPreviewTapped().join()
        val sendJob = model.onSendTapped()
        started.await()
        assertTrue(model.uiState.value.isSending)

        // Simulate Activity / Compose scope cancellation while transport is suspended.
        collectJob.cancel()
        collectingScope.cancel()

        release.complete(Unit)
        sendJob.join()

        val finalState = model.uiState.value
        assertFalse(finalState.isSending)
        assertEquals(FeedbackDuckScreen.Result, finalState.screen)
        assertTrue(finalState.result is FeedbackDuckResult.Delivered)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        runtimeScope.cancel()
    }

    @Test
    fun preSendSaveFailureStillSendsAndExposesUnsavedMessageOnRetry() = runBlocking {
        val blockerFile = Files.createTempFile("feedback-duck-unwritable", ".tmp").toFile()
        val store = FeedbackDuckDraftStore(blockerFile)
        var calls = 0
        val (model, _) = newModel(storeOverride = store) {
            calls += 1
            if (calls == 1) FeedbackHttpResponse(503, "") else FeedbackHttpResponse(201, "{}")
        }

        model.onMessageChanged("Copy me before closing")
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val retryState = model.uiState.value
        assertEquals(FeedbackDuckScreen.Result, retryState.screen)
        assertEquals(FeedbackDuckResult.Retry(null), retryState.result)
        assertFalse(retryState.isDraftSaved)
        assertEquals("Copy me before closing", retryState.unsavedMessage)

        // Send now on Result still retries using the in-memory activeReport even without disk storage.
        model.onSendWaitingDraftTapped().join()
        assertEquals(2, calls)
        assertTrue(model.uiState.value.result is FeedbackDuckResult.Delivered)
    }

    @Test
    fun diagnosticsAndDraftStoreRunOffMainThread() = runBlocking {
        val callerThread = Thread.currentThread().name
        var diagThread: String? = null
        val runtimeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val (model, _) = newModel(
            scope = runtimeScope,
            diagnosticsProvider = {
                diagThread = Thread.currentThread().name
                fixedDiagnostics
            },
        )
        model.onMessageChanged("Thread check")
        model.onPreviewTapped().join()
        assertNotNull(diagThread)
        assertNotEquals(callerThread, diagThread)
        runtimeScope.cancel()
    }

    @Test
    fun voiceNoteAllowsEmptyMessageAndMapsInvalidAudioRejection() = runBlocking {
        val worker = FakeWorker(
            uploadsResponse = { FeedbackHttpResponse(400, "{\"error\":\"invalid:audio\"}") },
        )
        val (model, store) = newModel(voiceMode = FeedbackDuckVoiceMode.Optional) { request ->
            worker.execute(request)
        }

        val voice = VoiceNote(byteArrayOf(1, 2, 3, 4), durationMs = 3_200, dictated = true)
        assertFalse(model.uiState.value.canPreview)
        model.onVoiceNoteChanged(voice)
        assertTrue(model.uiState.value.canPreview)

        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
        model.onSendTapped().join()
        assertEquals(FeedbackDuckResult.Rejected(400, "audio"), model.uiState.value.result)

        // The 400 lands on the uploads call, so no report and no PUT go out.
        assertEquals(1, worker.uploadsCalls)
        assertEquals(0, worker.putCalls)
        assertTrue(worker.reportRequests().isEmpty())
        val uploadFile = uploadsFiles(worker.requests[0]).single()
        assertEquals("audio", uploadFile.getString("kind"))
        assertEquals(4, uploadFile.getInt("size"))
        assertEquals("audio/mp4", uploadFile.getString("type"))

        model.onEditFromResult()
        assertEquals(FeedbackFormFieldError.AUDIO_INVALID, model.uiState.value.voiceError)
        assertEquals(voice, model.uiState.value.voiceNote)

        worker.uploadsResponse = null
        model.onPreviewTapped().join()
        model.onSendTapped().join()
        assertTrue(model.uiState.value.result is FeedbackDuckResult.Delivered)
        assertNull(model.uiState.value.voiceNote)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        val reportJson = worker.lastReportJson()
        assertTrue(reportJson.getBoolean("dictated"))
        assertEquals(
            worker.issuedIds.last().getValue("audio"),
            reportJson.getJSONObject("media").getString("audio"),
        )
    }
}
