package com.eslamx.feedbackduck

import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The screen video state machine of the form model. A fake session replaces capture and EGL. */
class FeedbackDuckScreenVideoTest {
    private val fixedDiagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    private fun tempDirectory(): File = Files.createTempDirectory("feedback-duck-video-model").toFile()

    private fun clipFile(bytes: Int = 64): File =
        File(tempDirectory(), "capture.mp4").apply { writeBytes(ByteArray(bytes) { 0x11 }) }

    private fun newModel(
        videoMode: FeedbackDuckVideoMode = FeedbackDuckVideoMode.Optional,
        videoAudio: Boolean = false,
        hostDeclaresRecordAudio: Boolean = false,
        isPublicRepo: Boolean = false,
        session: FakeScreenVideoSession? = FakeScreenVideoSession(),
        storeOverride: FeedbackDuckDraftStore? = null,
        videoTrimmer: ((VideoClip, Long) -> VideoClip?)? = null,
        onScreenRecordingActive: (Boolean) -> Unit = {},
        onScreenRecordingFinished: (() -> Unit)? = null,
        handler: suspend (FeedbackHttpRequest) -> FeedbackHttpResponse = { FeedbackHttpResponse(201, "{}") },
    ): Triple<FeedbackDuckFormModel, FeedbackDuckDraftStore, FakeScreenVideoSession?> {
        val store = storeOverride ?: FeedbackDuckDraftStore(tempDirectory())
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
                fields = FeedbackDuckFields(video = videoMode, videoAudio = videoAudio),
                publicRepo = if (isPublicRepo) FeedbackDuckPublicRepo("a/b") else null,
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
            draftMutex = Mutex(),
            inFlightMutex = Mutex(),
            inFlightIds = mutableSetOf(),
            hostDeclaresRecordAudio = hostDeclaresRecordAudio,
            screenVideoSession = session,
            videoTrimmer = videoTrimmer,
            onScreenRecordingActive = onScreenRecordingActive,
            onScreenRecordingFinished = onScreenRecordingFinished,
        )
        return Triple(model, store, session)
    }

    @Test
    fun recordScreenIsOfferedOnlyForOptionalPrivateReposWithARecorder() {
        val (optional, _, _) = newModel()
        assertTrue(optional.uiState.value.canRecordScreen)

        val (off, _, _) = newModel(videoMode = FeedbackDuckVideoMode.Off)
        assertFalse(off.uiState.value.canRecordScreen)

        val (publicRepo, _, _) = newModel(isPublicRepo = true)
        assertFalse(publicRepo.uiState.value.canRecordScreen)

        val (noRecorder, _, _) = newModel(session = null)
        assertFalse(noRecorder.uiState.value.canRecordScreen)
        assertFalse(noRecorder.beginScreenRecording())
    }

    @Test
    fun startHidesTheFormAndStopBringsItBackWithAClip() {
        val (model, _, session) = newModel()
        val file = clipFile()

        assertTrue(model.beginScreenRecording())
        assertTrue(model.uiState.value.isRecordingScreen)
        assertEquals(1, session!!.startCount)

        model.stopScreenRecording(ScreenVideoStopReason.User)
        assertEquals(listOf(ScreenVideoStopReason.User), session.stopReasons)
        session.finish(file, durationMs = 6_000L, sizeBytes = 64L, reason = ScreenVideoStopReason.User)

        val state = model.uiState.value
        assertFalse(state.isRecordingScreen)
        assertEquals(file, state.videoClip!!.file)
        assertEquals(6_000L, state.videoClip!!.durationMs)
        assertEquals(6_000L, state.screenRecordingElapsedMs)
        assertTrue(state.canPreview)
        assertNull(state.videoNotice)
    }

    @Test
    fun autoStopAtThirtySecondsKeepsTheClipAndCountsForTheHaptic() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())

        session!!.elapsed(29_800L)
        assertEquals(29_800L, model.uiState.value.screenRecordingElapsedMs)
        assertTrue(session.stopReasons.isEmpty())

        session.elapsed(30_000L)
        assertEquals(listOf(ScreenVideoStopReason.Auto), session.stopReasons)

        session.finish(clipFile(), durationMs = 30_000L, sizeBytes = 128L, reason = ScreenVideoStopReason.Auto)
        val state = model.uiState.value
        assertFalse(state.isRecordingScreen)
        assertEquals(1, state.screenRecordingAutoStopCount)
        assertEquals(30_000L, state.videoClip!!.durationMs)
    }

    @Test
    fun everyInterruptionStopsAndKeepsTheClip() {
        val reasons = listOf(
            ScreenVideoStopReason.Background,
            ScreenVideoStopReason.ScreenOff,
            ScreenVideoStopReason.ConfigurationChange,
            ScreenVideoStopReason.HostDestroyed,
        )
        for (reason in reasons) {
            val (model, _, session) = newModel()
            assertTrue(model.beginScreenRecording())
            model.stopScreenRecording(reason)
            session!!.finish(clipFile(), durationMs = 10_000L, sizeBytes = 96L, reason = reason)
            assertEquals(reason, session.stopReasons.single())
            assertNotNull(model.uiState.value.videoClip)
        }
    }

    @Test
    fun hostStopIsABackgroundInterruption() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        model.onHostStopped()
        assertEquals(listOf(ScreenVideoStopReason.Background), session!!.stopReasons)
    }

    @Test
    fun clipUnderOneSecondIsDroppedWithAnInlineNotice() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        val file = clipFile(bytes = 8)
        session!!.finish(file, durationMs = 900L, sizeBytes = 8L, reason = ScreenVideoStopReason.User)

        val state = model.uiState.value
        assertNull(state.videoClip)
        assertEquals(ScreenVideoNotice.TooShort, state.videoNotice)
        assertFalse(file.exists())
    }

    @Test
    fun threeCaptureErrorsSurfaceAsAnInlineNoticeAndKeepTheEarlierClip() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(), durationMs = 3_000L, sizeBytes = 32L, reason = ScreenVideoStopReason.User)
        val kept = model.uiState.value.videoClip

        assertTrue(model.beginScreenRecording())
        session.fail(FeedbackProblem.VIDEO_INVALID)

        val state = model.uiState.value
        assertFalse(state.isRecordingScreen)
        assertEquals(ScreenVideoNotice.CaptureFailed, state.videoNotice)
        assertEquals(kept, state.videoClip)
    }

    @Test
    fun aVeryShortVideoAloneNeedsAText() = runBlocking {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(), durationMs = 4_999L, sizeBytes = 32L, reason = ScreenVideoStopReason.User)

        assertFalse(model.uiState.value.canPreview)
        assertEquals(ScreenVideoNotice.NeedsText, model.uiState.value.visibleVideoNotice)
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)

        model.onMessageChanged("The list jumps")
        assertTrue(model.uiState.value.canPreview)
        assertNull(model.uiState.value.visibleVideoNotice)
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
    }

    @Test
    fun aVeryShortVideoIsNotSentWhenTheTextGoesAwayAfterPreview() = runBlocking {
        var requests = 0
        val worker = FakeWorker()
        val (model, _, session) = newModel(
            handler = { request ->
                requests += 1
                worker.execute(request)
            },
        )
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(), durationMs = 2_000L, sizeBytes = 32L, reason = ScreenVideoStopReason.User)
        model.onMessageChanged("The list jumps")
        model.onPreviewTapped().join()

        model.onMessageChanged("")
        model.onSendTapped().join()

        val state = model.uiState.value
        assertEquals(FeedbackDuckScreen.Form, state.screen)
        assertFalse(state.isSending)
        assertNotNull(state.videoClip)
        assertEquals(0, requests)
    }

    @Test
    fun aVideoOfFiveSecondsCanGoAlone() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(), durationMs = 5_000L, sizeBytes = 32L, reason = ScreenVideoStopReason.User)

        assertTrue(model.uiState.value.canPreview)
        assertNull(model.uiState.value.visibleVideoNotice)
    }

    @Test
    fun aVoiceNoteIsEnoughForAVeryShortVideo() {
        val clip = VideoClip(file = clipFile(), durationMs = 2_000L, sizeBytes = 64L)
        val voice = VoiceNote(byteArrayOf(1, 2, 3, 4), durationMs = 3_200, dictated = false)

        assertTrue(FeedbackDuckUiState(videoClip = clip, voiceNote = voice).canPreview)
        assertFalse(FeedbackDuckUiState(videoClip = clip).canPreview)
    }

    @Test
    fun anEmptyMessageIsAllowedWithAVideoAndTheVoiceNoteTitleStillWins() = runBlocking {
        val (model, _, session) = newModel()
        assertFalse(model.uiState.value.canPreview)
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(), durationMs = 6_000L, sizeBytes = 32L, reason = ScreenVideoStopReason.User)

        assertTrue(model.uiState.value.canPreview)
        model.onPreviewTapped().join()

        val preview = model.uiState.value.preview
        assertNotNull(preview)
        assertEquals("", preview!!.message)
        assertNotNull(preview.videoClip)
        assertTrue(preview.hasVideo)
        // The SDK never invents a wire title. The Worker builds `<Type>: Screen video (0:06)`.
        assertNull(preview.title)
    }

    @Test
    fun sendUploadsTheClipAndDeletesTheSidecarWhenDelivered() = runBlocking {
        val worker = FakeWorker()
        val store = FeedbackDuckDraftStore(tempDirectory())
        val (model, _, session) = newModel(
            storeOverride = store,
            handler = { request -> worker.execute(request) },
        )
        assertTrue(model.beginScreenRecording())
        val file = clipFile(bytes = 48)
        session!!.finish(file, durationMs = 5_000L, sizeBytes = 48L, reason = ScreenVideoStopReason.User)

        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val state = model.uiState.value
        assertEquals(FeedbackDuckScreen.Result, state.screen)
        assertTrue(state.result is FeedbackDuckResult.Delivered)
        assertNull(state.videoClip)
        // The clip moved into the draft folder, so the original cache file is gone.
        assertFalse(file.exists())
        val put = worker.putRequestsFor("video").single()
        assertEquals(48L, put.bodySizeBytes)
        val media = worker.lastReportJson().getJSONObject("media")
        assertTrue(media.has("video"))
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun retryKeepsTheAdoptedClipInTheDraftFolderUntilTheUserDeletesIt() = runBlocking {
        var attempt = 0
        val worker = FakeWorker(
            reportResponse = {
                attempt += 1
                if (attempt == 1) FeedbackHttpResponse(0) else FeedbackHttpResponse(201, "{}")
            },
        )
        val store = FeedbackDuckDraftStore(tempDirectory())
        val (model, _, session) = newModel(
            storeOverride = store,
            handler = { request -> worker.execute(request) },
        )
        assertTrue(model.beginScreenRecording())
        session!!.finish(clipFile(bytes = 40), durationMs = 6_000L, sizeBytes = 40L, reason = ScreenVideoStopReason.User)
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val loaded = store.load() as FeedbackDuckDraftLoad.Found
        val draftClip = loaded.draft.report.videoClip
        assertNotNull(draftClip)
        assertTrue(draftClip!!.file.isFile)
        assertEquals(40L, draftClip.sizeBytes)
        assertFalse(draftClip.hasAudio)

        model.onVideoDeleted()
        assertFalse(draftClip.file.exists())
    }

    @Test
    fun draftRoundTripPreservesVideoHasAudioFlag() = runBlocking {
        val worker = FakeWorker(reportResponse = { FeedbackHttpResponse(0) })
        val dir = tempDirectory()
        val store = FeedbackDuckDraftStore(dir)
        val (model, _, session) = newModel(
            videoAudio = true,
            hostDeclaresRecordAudio = true,
            storeOverride = store,
            handler = { request -> worker.execute(request) },
        )
        assertTrue(model.beginScreenRecording(micPermissionGranted = true))
        session!!.finish(
            file = clipFile(bytes = 40),
            durationMs = 6_000L,
            sizeBytes = 40L,
            reason = ScreenVideoStopReason.User,
            hasAudio = true,
        )
        model.onPreviewTapped().join()
        model.onSendTapped().join()

        val reopened = FeedbackDuckDraftStore(dir)
        val loaded = reopened.load() as FeedbackDuckDraftLoad.Found
        assertTrue(loaded.draft.report.videoClip!!.hasAudio)
    }

    @Test
    fun overCapClipOffersTrimAndPreviewsOnlyAfterItFits() = runBlocking {
        val cap = FeedbackLimits.MAX_VIDEO_BYTES.toLong()
        val trimmed = VideoClip(file = clipFile(bytes = 24), durationMs = 20_000L, sizeBytes = 24L)
        val (model, _, session) = newModel(videoTrimmer = { _, _ -> trimmed })
        assertTrue(model.beginScreenRecording())
        val bigFile = File(tempDirectory(), "big.mp4").apply { writeBytes(ByteArray(16) { 0x22 }) }
        session!!.finish(bigFile, durationMs = 30_000L, sizeBytes = cap + 1, reason = ScreenVideoStopReason.User)

        val over = model.uiState.value
        assertTrue(over.videoTrimAvailable)
        assertEquals(ScreenVideoNotice.TooLarge, over.videoNotice)
        assertFalse(over.canPreview)

        model.onScreenVideoTrimTapped().join()

        val state = model.uiState.value
        assertEquals(trimmed, state.videoClip)
        assertFalse(state.videoTrimAvailable)
        assertNull(state.videoNotice)
        assertTrue(state.canPreview)
        assertFalse(bigFile.exists())
    }

    @Test
    fun deleteRemovesTheFileFromDisk() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        val file = clipFile()
        session!!.finish(file, durationMs = 2_000L, sizeBytes = 64L, reason = ScreenVideoStopReason.User)
        assertTrue(file.exists())

        model.onVideoDeleted()

        assertNull(model.uiState.value.videoClip)
        assertFalse(file.exists())
    }

    @Test
    fun cancelWhileRecordingDropsTheClip() {
        val (model, _, session) = newModel()
        assertTrue(model.beginScreenRecording())
        model.cancelScreenRecording()
        assertTrue(session!!.cancelled)
        assertFalse(model.uiState.value.isRecordingScreen)
    }

    @Test
    fun bubbleStartOpensTheFormAfterStop() {
        var opened = 0
        val (model, _, session) = newModel(onScreenRecordingFinished = { opened += 1 })
        assertTrue(model.beginScreenRecording(openFormAfterStop = true))
        session!!.finish(clipFile(), durationMs = 7_000L, sizeBytes = 64L, reason = ScreenVideoStopReason.User)

        assertEquals(1, opened)
        assertNotNull(model.uiState.value.videoClip)
    }

    @Test
    fun anEmptyMessageIsValidWithAVideoAndAPublicRepoDropsIt() {
        val clip = VideoClip(file = clipFile(), durationMs = 4_000L, sizeBytes = 64L)
        val report = FeedbackReport(
            appId = "demo-android",
            reportId = "3f0c9a5e-6b21-4c0d-9e77-2a4b8d1c5e90",
            installId = "kM3nQ7pR2sT8vW1xY4zA6B",
            type = FeedbackType.BUG,
            message = "",
            diagnostics = fixedDiagnostics,
            videoClip = clip,
        )
        assertNull(report.validationProblem(isPublicRepo = false))
        assertEquals(clip, report.forRepo(isPublicRepo = false).videoClip)
        assertNull(report.forRepo(isPublicRepo = true).videoClip)
        assertEquals(FeedbackProblem.EMPTY_MESSAGE, report.copy(videoClip = null).validationProblem())
    }

    @Test
    fun videoAudioDefaultsOffAndPublicReposForceItOff() {
        val (defaultModel, _, defaultSession) = newModel(hostDeclaresRecordAudio = true)
        assertFalse(defaultModel.uiState.value.canRecordVideoAudio)
        assertTrue(defaultModel.beginScreenRecording(micPermissionGranted = true))
        assertEquals(listOf(false), defaultSession!!.includeAudioRequests)

        val (publicModel, _, publicSession) = newModel(
            videoAudio = true,
            hostDeclaresRecordAudio = true,
            isPublicRepo = true,
        )
        assertFalse(publicModel.uiState.value.canRecordVideoAudio)
        assertFalse(publicModel.beginScreenRecording(micPermissionGranted = true))
        assertTrue(publicSession!!.includeAudioRequests.isEmpty())
    }

    @Test
    fun videoAudioWithoutHostManifestPermissionFallsBackMutedWithoutCrashing() {
        val (model, _, session) = newModel(videoAudio = true, hostDeclaresRecordAudio = false)
        assertFalse(model.uiState.value.canRecordVideoAudio)
        assertTrue(model.beginScreenRecording(micPermissionGranted = true))
        assertEquals(listOf(false), session!!.includeAudioRequests)
        session.finish(clipFile(), durationMs = 3_000L, sizeBytes = 48L, reason = ScreenVideoStopReason.User)
        assertFalse(model.uiState.value.videoClip!!.hasAudio)
        assertNull(model.uiState.value.videoNotice)
    }

    @Test
    fun videoAudioWithPermissionRecordsWithAudioAndMarksPreviewClip() = runBlocking {
        val (model, _, session) = newModel(videoAudio = true, hostDeclaresRecordAudio = true)
        assertTrue(model.uiState.value.canRecordVideoAudio)
        assertTrue(model.beginScreenRecording(micPermissionGranted = true))
        assertEquals(listOf(true), session!!.includeAudioRequests)

        session.finish(
            file = clipFile(),
            durationMs = 6_000L,
            sizeBytes = 64L,
            reason = ScreenVideoStopReason.User,
            hasAudio = true,
        )
        val state = model.uiState.value
        assertTrue(state.videoClip!!.hasAudio)
        assertNull(state.videoNotice)

        model.onPreviewTapped().join()
        assertTrue(model.uiState.value.preview!!.videoClip!!.hasAudio)
    }

    @Test
    fun videoAudioDeniedOrDroppedShowsMutedFallbackNotice() {
        val (deniedModel, _, deniedSession) = newModel(videoAudio = true, hostDeclaresRecordAudio = true)
        assertTrue(
            deniedModel.beginScreenRecording(
                micPermissionGranted = false,
                micPermissionDeniedFallback = true,
            ),
        )
        assertEquals(listOf(false), deniedSession!!.includeAudioRequests)
        deniedSession.finish(clipFile(), durationMs = 3_000L, sizeBytes = 48L, reason = ScreenVideoStopReason.User)
        assertEquals(ScreenVideoNotice.MicMutedFallback, deniedModel.uiState.value.videoNotice)
        assertFalse(deniedModel.uiState.value.videoClip!!.hasAudio)

        val (droppedModel, _, droppedSession) = newModel(videoAudio = true, hostDeclaresRecordAudio = true)
        assertTrue(droppedModel.beginScreenRecording(micPermissionGranted = true))
        assertEquals(listOf(true), droppedSession!!.includeAudioRequests)
        droppedSession.finish(
            file = clipFile(),
            durationMs = 3_000L,
            sizeBytes = 48L,
            reason = ScreenVideoStopReason.User,
            hasAudio = false,
        )
        assertEquals(ScreenVideoNotice.MicMutedFallback, droppedModel.uiState.value.videoNotice)
        assertFalse(droppedModel.uiState.value.videoClip!!.hasAudio)
    }

    private class FakeScreenVideoSession : ScreenVideoSession {
        private var listener: ScreenVideoSessionListener? = null
        private var active = false

        var startCount = 0
            private set
        val includeAudioRequests = mutableListOf<Boolean>()
        val stopReasons = mutableListOf<ScreenVideoStopReason>()
        var cancelled = false
            private set

        override val isActive: Boolean
            get() = active

        override fun start(listener: ScreenVideoSessionListener, includeAudio: Boolean): Boolean {
            this.listener = listener
            startCount += 1
            includeAudioRequests += includeAudio
            active = true
            listener.onScreenVideoStarted()
            return true
        }

        override fun stop(reason: ScreenVideoStopReason) {
            stopReasons += reason
        }

        override fun cancel() {
            cancelled = true
            active = false
            listener?.onScreenVideoDiscarded(ScreenVideoStopReason.User)
        }

        override fun onInterruption(reason: ScreenVideoStopReason) {
            stop(reason)
        }

        override fun detachListener() {
            listener = null
        }

        fun elapsed(millis: Long) {
            listener?.onScreenVideoElapsed(millis)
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

        fun finalizing() {
            active = false
            listener?.onScreenVideoFinalizing()
        }

        fun fail(problem: FeedbackProblem) {
            active = false
            listener?.onScreenVideoFailed(problem)
        }
    }

    @Test
    fun finalizingRestoresFormWindowAndBlocksActionsUntilClipDelivered() {
        var activeFlag = false
        val (model, _, session) = newModel(
            onScreenRecordingActive = { activeFlag = it },
        )
        assertTrue(model.beginScreenRecording())
        assertTrue(activeFlag)
        assertTrue(model.uiState.value.isRecordingScreen)

        session!!.finalizing()
        assertFalse(activeFlag)
        assertFalse(model.uiState.value.isRecordingScreen)
        assertTrue(model.uiState.value.isFinalizingScreenVideo)
        assertFalse(model.uiState.value.canPreview)
        assertFalse(model.beginScreenRecording())

        val clip = clipFile(4096)
        session.finish(clip, durationMs = 5_000L, sizeBytes = 4096L, reason = ScreenVideoStopReason.User)
        assertFalse(model.uiState.value.isFinalizingScreenVideo)
        assertEquals(clip, model.uiState.value.videoClip?.file)
    }
}
