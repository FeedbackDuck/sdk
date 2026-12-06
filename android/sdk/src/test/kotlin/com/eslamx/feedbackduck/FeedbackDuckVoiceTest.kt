package com.eslamx.feedbackduck

import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pure voice rules plus the form-model voice flow with a fake engine. */
class FeedbackDuckVoiceTest {
    private val fixedDiagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    @Test
    fun recordingAutoStopsAtTwoMinutes() {
        var now = 1_000L
        val session = VoiceRecordingSession { now }
        assertTrue(session.start())

        now = 1_000L + 119_999L
        assertFalse(session.isAutoStopDue())
        assertEquals(119_999L, session.elapsedMs())

        now = 1_000L + 120_000L
        assertTrue(session.isAutoStopDue())
        assertEquals(120_000L, session.stop())
        assertFalse(session.isActive)
    }

    @Test
    fun recordingDropsAudioUnderOneSecond() {
        assertEquals(
            VoiceRecordingOutcome.TooShort,
            VoiceRecordingRules.outcome(durationMs = 999L, byteCount = 4_000),
        )
        assertEquals(
            VoiceRecordingOutcome.Keep,
            VoiceRecordingRules.outcome(durationMs = 1_000L, byteCount = 4_000),
        )
        assertEquals(
            VoiceRecordingOutcome.Keep,
            VoiceRecordingRules.outcome(durationMs = 120_000L, byteCount = 360_000),
        )
    }

    @Test
    fun recordingRejectsEmptyAndOversizedAudio() {
        assertEquals(
            VoiceRecordingOutcome.Empty,
            VoiceRecordingRules.outcome(durationMs = 2_000L, byteCount = 0),
        )
        assertEquals(
            VoiceRecordingOutcome.TooLarge,
            VoiceRecordingRules.outcome(
                durationMs = 2_000L,
                byteCount = FeedbackLimits.MAX_AUDIO_BYTES + 1,
            ),
        )
    }

    @Test
    fun durationFormatsAsMinuteSecond() {
        assertEquals("0:00", VoiceRecordingRules.formatDuration(0L))
        assertEquals("0:01", VoiceRecordingRules.formatDuration(1_000L))
        assertEquals("0:59", VoiceRecordingRules.formatDuration(59_999L))
        assertEquals("1:00", VoiceRecordingRules.formatDuration(60_000L))
        assertEquals("2:00", VoiceRecordingRules.formatDuration(120_000L))
    }

    @Test
    fun durationClampsToTheContractCap() {
        assertEquals(120_000, VoiceRecordingRules.clampedDurationMillis(125_000L))
        assertEquals(0, VoiceRecordingRules.clampedDurationMillis(-5L))
    }

    @Test
    fun transcriptMergesIntoExistingText() {
        assertEquals(
            "The save button crashes when I tap it",
            VoiceTranscript.merge("The save button", "crashes when I tap it"),
        )
        assertEquals(
            "The save button crashes",
            VoiceTranscript.merge("The save button ", "crashes"),
        )
        assertEquals(
            "The save button\ncrashes",
            VoiceTranscript.merge("The save button\n", "crashes"),
        )
        assertEquals("Crashes on start", VoiceTranscript.merge("", "Crashes on start"))
        assertEquals("Typed text stays", VoiceTranscript.merge("Typed text stays", "   "))
        assertEquals("  Typed text stays  ", VoiceTranscript.merge("  Typed text stays  ", ""))
    }

    @Test
    fun micShowsOnlyForOptionalPrivateRepoWithHostPermission() {
        assertTrue(
            VoiceMicRules.shouldShowMic(
                voiceMode = FeedbackDuckVoiceMode.Optional,
                isPublicRepo = false,
                hostDeclaresRecordAudio = true,
            ),
        )
        assertFalse(
            VoiceMicRules.shouldShowMic(
                voiceMode = FeedbackDuckVoiceMode.Off,
                isPublicRepo = false,
                hostDeclaresRecordAudio = true,
            ),
        )
        assertFalse(
            VoiceMicRules.shouldShowMic(
                voiceMode = FeedbackDuckVoiceMode.Optional,
                isPublicRepo = true,
                hostDeclaresRecordAudio = true,
            ),
        )
        assertFalse(
            VoiceMicRules.shouldShowMic(
                voiceMode = FeedbackDuckVoiceMode.Optional,
                isPublicRepo = false,
                hostDeclaresRecordAudio = false,
            ),
        )
    }

    @Test
    fun sendNeedsAMessageOrAnAttachedNote() {
        assertFalse(VoiceSendRules.hasUsableContent("   ", voiceAttached = false))
        assertTrue(VoiceSendRules.hasUsableContent("A message", voiceAttached = false))
        assertTrue(VoiceSendRules.hasUsableContent("", voiceAttached = true))
    }

    @Test
    fun recordedNoteStaysDetachedUntilTheToggleIsOn() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        assertTrue(model.beginVoiceRecording())
        assertTrue(model.uiState.value.isRecordingVoice)

        engine.finish(durationMs = 2_400L)

        val state = model.uiState.value
        assertFalse(state.isRecordingVoice)
        assertNotNull(state.pendingVoiceNote)
        assertNull(state.voiceNote)
        assertFalse(state.canPreview)

        model.onVoiceAttachToggled(true)
        assertNotNull(model.uiState.value.voiceNote)
        assertTrue(model.uiState.value.canPreview)
        assertEquals("", model.uiState.value.message)

        model.onVoiceAttachToggled(false)
        assertNull(model.uiState.value.voiceNote)
        assertNotNull(model.uiState.value.pendingVoiceNote)
        assertFalse(model.uiState.value.canPreview)
    }

    @Test
    fun deleteRemovesTheNoteAndKeepsTheTypedText() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.onMessageChanged("Save is slow")
        model.beginVoiceRecording()
        engine.finish(durationMs = 3_000L)
        model.onVoiceAttachToggled(true)
        model.onVoiceNoteDeleted()

        val state = model.uiState.value
        assertNull(state.voiceNote)
        assertNull(state.pendingVoiceNote)
        assertEquals("Save is slow", state.message)
        assertTrue(state.canPreview)
    }

    @Test
    fun liveTranscriptAppendsToTypedTextAndSetsDictated() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.onMessageChanged("Save is slow")
        model.beginVoiceRecording()
        engine.partial("when I tap save")
        assertEquals("Save is slow when I tap save", model.uiState.value.message)
        assertTrue(model.uiState.value.dictated)

        engine.partial("when I tap save twice")
        assertEquals("Save is slow when I tap save twice", model.uiState.value.message)

        engine.finish(durationMs = 4_100L)
        assertTrue(model.uiState.value.pendingVoiceNote?.dictated == true)
        assertTrue(model.uiState.value.dictated)
    }

    @Test
    fun finalTranscriptUpdatesANoteThatStoppedFirst() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.finish(durationMs = 2_000L)
        assertFalse(model.uiState.value.pendingVoiceNote?.dictated == true)

        engine.finalTranscript("first words")
        assertEquals("first words", model.uiState.value.message)
        assertTrue(model.uiState.value.pendingVoiceNote?.dictated == true)
        assertTrue(model.uiState.value.dictated)
    }

    @Test
    fun autoStopRaisesTheHapticCounter() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.finish(durationMs = 120_000L, reason = VoiceStopReason.Auto)

        val state = model.uiState.value
        assertEquals(1, state.voiceAutoStopCount)
        assertEquals(120_000L, state.voiceRecordingElapsedMs)
        assertNotNull(state.pendingVoiceNote)
    }

    @Test
    fun userStopDoesNotRaiseTheHapticCounter() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        model.stopVoiceRecording()
        engine.finish(durationMs = 5_000L, reason = VoiceStopReason.User)

        assertEquals(0, model.uiState.value.voiceAutoStopCount)
    }

    @Test
    fun disposeAfterStopDoesNotDiscardTheNote() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.deferStop = true
        model.stopVoiceRecording()
        model.cancelVoiceRecording()

        engine.finish(durationMs = 3_200L)

        assertNotNull(model.uiState.value.pendingVoiceNote)
        assertFalse(model.uiState.value.isRecordingVoice)
    }

    @Test
    fun deleteWhileStoppingKeepsTheNoteDeleted() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.deferStop = true
        model.stopVoiceRecording()
        model.onVoiceNoteDeleted()
        engine.finish(durationMs = 2_800L)

        assertNull(model.uiState.value.pendingVoiceNote)
        assertNull(model.uiState.value.voiceNote)
        assertFalse(model.uiState.value.isRecordingVoice)
    }

    @Test
    fun discardedRecordingLeavesNoNoteAndNoError() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.discard()

        val state = model.uiState.value
        assertFalse(state.isRecordingVoice)
        assertNull(state.pendingVoiceNote)
        assertNull(state.voiceError)
    }

    @Test
    fun failedRecordingShowsTheAudioError() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.fail(FeedbackProblem.AUDIO_INVALID)

        val state = model.uiState.value
        assertFalse(state.isRecordingVoice)
        assertEquals(FeedbackFormFieldError.AUDIO_INVALID, state.voiceError)
    }

    @Test
    fun permissionDeniedBlocksRecordingAndShowsTheNoteState() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.onVoicePermissionRequested()
        model.onVoicePermissionResult(granted = false)
        assertFalse(model.beginVoiceRecording())
        assertTrue(model.uiState.value.voicePermissionDenied)
        assertFalse(engine.started)
    }

    @Test
    fun publicRepoHidesTheMicAndDropsTheNote() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine, isPublicRepo = true, voiceMode = FeedbackDuckVoiceMode.Optional)

        assertFalse(model.uiState.value.canRecordVoice)
        assertFalse(model.beginVoiceRecording())

        model.onVoiceNoteChanged(VoiceNote(byteArrayOf(1, 2, 3), durationMs = 2_000, dictated = false))
        assertNull(model.uiState.value.voiceNote)
        assertNull(model.uiState.value.pendingVoiceNote)
    }

    @Test
    fun voiceOffKeepsTheMicHidden() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine, voiceMode = FeedbackDuckVoiceMode.Off)

        assertFalse(model.uiState.value.canRecordVoice)
        assertFalse(model.beginVoiceRecording())
    }

    @Test
    fun missingHostPermissionKeepsTheMicHidden() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine, hostDeclaresRecordAudio = false)

        assertFalse(model.uiState.value.canRecordVoice)
        assertFalse(model.beginVoiceRecording())
        assertFalse(engine.started)
    }

    @Test
    fun previewCarriesTheAttachedNoteForTheRetentionRow() = kotlinx.coroutines.runBlocking {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.beginVoiceRecording()
        engine.finish(durationMs = 2_500L)
        model.onVoiceAttachToggled(true)
        model.onPreviewTapped().join()

        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
        val note = model.uiState.value.preview?.voiceNote
        assertNotNull(note)
        assertEquals(2_500, note?.durationMs)

        model.onPreviewVoiceNoteDeleted()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertNull(model.uiState.value.voiceNote)
        assertNull(model.uiState.value.pendingVoiceNote)
    }

    @Test
    fun typedEditDuringRecordingReplacesOnlyTheDictation() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.onMessageChanged("Save is slow")
        assertTrue(model.beginVoiceRecording())
        engine.partial("when I tap save")
        assertEquals("Save is slow when I tap save", model.uiState.value.message)

        // The user adds punctuation at the end while the recording continues.
        model.onMessageChanged("Save is slow when I tap save!")
        engine.partial("when I tap save now")

        assertEquals("Save is slow! when I tap save now", model.uiState.value.message)
    }

    @Test
    fun userEditThatRemovesTheDictationKeepsTheTypedText() {
        val engine = FakeVoiceEngine()
        val model = newModel(engine = engine)

        model.onMessageChanged("Save is slow")
        model.beginVoiceRecording()
        engine.partial("when I tap save")
        model.onMessageChanged("Save is very slow")
        engine.partial("when I tap save now")

        assertEquals("Save is very slow when I tap save now", model.uiState.value.message)
    }

    @Test
    fun firstStopReasonWinsTheRace() {
        val latch = VoiceStopLatch()

        assertEquals(VoiceStopReason.Auto, latch.request(VoiceStopReason.Auto))
        assertNull(latch.request(VoiceStopReason.User))
        assertEquals(VoiceStopReason.Auto, latch.current())

        latch.reset()
        assertEquals(VoiceStopReason.User, latch.request(VoiceStopReason.User))
        assertNull(latch.request(VoiceStopReason.Auto))
        assertEquals(VoiceStopReason.User, latch.current())
    }

    @Test
    fun onlyOneConcurrentStopReasonIsAccepted() {
        repeat(50) {
            val latch = VoiceStopLatch()
            val accepted = java.util.concurrent.atomic.AtomicInteger(0)
            val barrier = java.util.concurrent.CyclicBarrier(2)
            val first = Thread {
                barrier.await()
                if (latch.request(VoiceStopReason.Auto) != null) accepted.incrementAndGet()
            }
            val second = Thread {
                barrier.await()
                if (latch.request(VoiceStopReason.User) != null) accepted.incrementAndGet()
            }
            first.start()
            second.start()
            first.join()
            second.join()

            assertEquals(1, accepted.get())
        }
    }

    @Test
    fun aPermissionGrantedInSettingsStartsTheRecording() {
        val engine = FakeVoiceEngine()
        var granted = false
        val model = newModel(engine = engine, recordAudioPermission = { granted })

        model.onVoicePermissionResult(granted = false)
        assertFalse(model.beginVoiceRecording())
        assertTrue(model.uiState.value.voicePermissionDenied)
        assertFalse(engine.started)

        granted = true
        assertTrue(model.beginVoiceRecording())
        assertFalse(model.uiState.value.voicePermissionDenied)
        assertTrue(model.uiState.value.isRecordingVoice)
    }

    private fun newModel(
        engine: FakeVoiceEngine,
        voiceMode: FeedbackDuckVoiceMode = FeedbackDuckVoiceMode.Optional,
        isPublicRepo: Boolean = false,
        hostDeclaresRecordAudio: Boolean = true,
        recordAudioPermission: (() -> Boolean)? = null,
    ): FeedbackDuckFormModel {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-voice").toFile())
        val client = FeedbackDuckClient(
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            isPublicRepo = isPublicRepo,
            endpoint = TEST_ENDPOINT,
        )
        return FeedbackDuckFormModel(
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "demo-android",
                appName = "Demo",
                fields = FeedbackDuckFields(voice = voiceMode),
                publicRepo = if (isPublicRepo) FeedbackDuckPublicRepo("a/b") else null,
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
            hostDeclaresRecordAudio = hostDeclaresRecordAudio,
            recordAudioPermission = recordAudioPermission,
            voiceEngineFactory = { listener -> engine.also { it.listener = listener } },
        )
    }

    private class FakeVoiceEngine : VoiceRecordingEngine {
        lateinit var listener: VoiceRecorderListener
        var started: Boolean = false
        var deferStop: Boolean = false

        override fun start(): Boolean {
            started = true
            listener.onVoiceStarted()
            return true
        }

        override fun stop(reason: VoiceStopReason) {
            if (!deferStop) {
                finish(durationMs = 2_000L, reason = reason)
            }
        }

        override fun cancel() {
            listener.onVoiceDiscarded(VoiceStopReason.ScreenClosed)
        }

        override fun release() = Unit

        fun partial(text: String) {
            listener.onVoicePartial(text)
        }

        fun finalTranscript(text: String) {
            listener.onVoiceFinal(text)
        }

        fun finish(durationMs: Long, reason: VoiceStopReason = VoiceStopReason.User) {
            listener.onVoiceStopped(
                VoiceRecordingResult(
                    m4aBytes = byteArrayOf(1, 2, 3, 4),
                    durationMs = VoiceRecordingRules.clampedDurationMillis(durationMs),
                ),
                reason,
            )
        }

        fun discard() {
            listener.onVoiceDiscarded(VoiceStopReason.User)
        }

        fun fail(problem: FeedbackProblem) {
            listener.onVoiceFailed(problem)
        }
    }
}