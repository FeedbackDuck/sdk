package com.eslamx.feedbackduck

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal enum class FeedbackDuckScreen {
    Form,
    Editor,
    Preview,
    Result,
}

internal enum class FeedbackFormFieldError {
    MESSAGE_EMPTY,
    MESSAGE_TOO_LONG,
    TITLE_TOO_LONG,
    EMAIL_INVALID,
    TOO_LARGE,
    TITLE_INVALID,
    MESSAGE_INVALID,
    SCREENSHOT_INVALID,
    SCREENSHOT_TOO_LARGE,
    AUDIO_INVALID,
    AUDIO_TOO_LARGE,
    AUDIO_TOO_LONG,
    REQUIRED,
    REJECTED,
}

internal data class FeedbackDuckPreviewUi(
    val type: FeedbackType,
    val typeLabel: String,
    val title: String?,
    val message: String,
    val email: String?,
    val diagnostics: FeedbackDiagnostics,
    val isPublicRepo: Boolean,
    val prefilledIssueUrl: String? = null,
    val screenshotBitmap: Bitmap? = null,
    val voiceNote: VoiceNote? = null,
) {
    val hasScreenshot: Boolean get() = screenshotBitmap != null
    val hasVoiceNote: Boolean get() = voiceNote != null
}

internal data class FeedbackDuckUiState(
    val screen: FeedbackDuckScreen = FeedbackDuckScreen.Form,
    val type: FeedbackType = FeedbackType.BUG,
    val typeOptions: List<FeedbackDuckTypeOption> = FeedbackDuckTypeOption.Defaults,
    val fields: FeedbackDuckFields = FeedbackDuckFields(),
    val canMarkupScreenshot: Boolean = true,
    val title: String = "",
    val message: String = "",
    val email: String = "",
    val titleError: FeedbackFormFieldError? = null,
    val messageError: FeedbackFormFieldError? = null,
    val emailError: FeedbackFormFieldError? = null,
    val screenshotError: FeedbackFormFieldError? = null,
    val voiceError: FeedbackFormFieldError? = null,
    val isPublicRepo: Boolean = false,
    val branding: Boolean = true,
    val previewPlacement: FeedbackDuckPreviewPlacement = FeedbackDuckPreviewPlacement.Inline,
    val appName: String = "",
    val hasWaitingDraft: Boolean = false,
    val waitingDraftLabel: String? = null,
    val waitingDraftReportId: String? = null,
    val isSending: Boolean = false,
    val isDraftSaved: Boolean = true,
    val unsavedMessage: String? = null,
    val voiceNote: VoiceNote? = null,
    val dictated: Boolean = false,
    val canRecordVoice: Boolean = false,
    val isRecordingVoice: Boolean = false,
    val voiceRecordingElapsedMs: Long = 0L,
    val voicePermissionRequested: Boolean = false,
    val voicePermissionDenied: Boolean = false,
    val voiceAutoStopCount: Int = 0,
    val pendingVoiceNote: VoiceNote? = null,
    val hasScreenshotCapture: Boolean = false,
    val isScreenshotAttached: Boolean = false,
    val screenshotThumbnail: Bitmap? = null,
    val editorSourceBitmap: Bitmap? = null,
    val editorMarks: List<ScreenshotMark> = emptyList(),
    val editorTool: EditorTool = EditorTool.PEN,
    val editorError: FeedbackFormFieldError? = null,
    val isEncodingScreenshot: Boolean = false,
    val preview: FeedbackDuckPreviewUi? = null,
    val result: FeedbackDuckResult? = null,
) {
    val canPreview: Boolean
        get() {
            val hasVoice = !isPublicRepo && voiceNote != null
            if (!VoiceSendRules.hasUsableContent(message, hasVoice)) return false
            if (fields.title == FeedbackDuckFieldMode.Required && title.trimFeedbackEdges().isEmpty()) {
                return false
            }
            if (fields.email == FeedbackDuckFieldMode.Required && email.trimFeedbackEdges().isEmpty()) {
                return false
            }
            if (
                fields.screenshot == FeedbackDuckFieldMode.Required &&
                hasScreenshotCapture &&
                !isScreenshotAttached
            ) {
                return false
            }
            return true
        }
}

internal data class FeedbackSendOutcome(
    val report: FeedbackReport,
    val result: FeedbackDuckResult,
    val loadedAfter: FeedbackDuckDraftLoad,
    val isDraftSaved: Boolean,
)

internal class FeedbackSendExecutor(
    private val draftStore: FeedbackDuckDraftStore,
    private val client: FeedbackDuckClient,
    private val draftMutex: Mutex,
    private val inFlightMutex: Mutex,
    private val inFlightIds: MutableSet<String>,
    private val onDraftStateChanged: (Boolean) -> Unit = {},
    private val onInFlightStarted: (String) -> Unit = {},
    private val onInFlightFinished: (String) -> Unit = {},
) {
    suspend fun executeSend(
        report: FeedbackReport,
        wasInitiallySaved: Boolean,
    ): FeedbackSendOutcome? {
        val requestId = report.reportId
        val acquired = inFlightMutex.withLock {
            inFlightIds.add(requestId)
        }
        if (!acquired) return null
        onInFlightStarted(requestId)

        return try {
            val result = client.send(report)
            val (loadedAfter, isDraftSaved) = draftMutex.withLock {
                if (result is FeedbackDuckResult.Delivered) {
                    draftStore.clearDraft(requestId)
                    val after = draftStore.load()
                    after to false
                } else {
                    val savedOnDisk = draftStore.recordAttemptIfMatching(
                        reportId = requestId,
                        retryable = result.isRetryable,
                    )
                    val after = draftStore.load()
                    after to (savedOnDisk && wasInitiallySaved)
                }
            }
            when (loadedAfter) {
                is FeedbackDuckDraftLoad.Found -> onDraftStateChanged(true)
                FeedbackDuckDraftLoad.Missing -> onDraftStateChanged(false)
                FeedbackDuckDraftLoad.Unknown -> Unit
            }
            FeedbackSendOutcome(
                report = report,
                result = result,
                loadedAfter = loadedAfter,
                isDraftSaved = isDraftSaved,
            )
        } finally {
            withContext(NonCancellable) {
                inFlightMutex.withLock {
                    inFlightIds.remove(requestId)
                }
                onInFlightFinished(requestId)
            }
        }
    }
}

@Suppress("LongParameterList", "TooManyFunctions")
internal class FeedbackDuckFormModel(
    private val config: FeedbackDuckConfig,
    private val strings: FeedbackDuckStrings? = null,
    private val types: List<FeedbackDuckTypeOption> = FeedbackDuckTypeOption.Defaults,
    private val draftStore: FeedbackDuckDraftStore,
    private val client: FeedbackDuckClient,
    private val diagnosticsProvider: () -> FeedbackDiagnostics,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    private val defaultDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val clock: () -> Long = System::currentTimeMillis,
    private val draftMutex: Mutex = Mutex(),
    private val inFlightMutex: Mutex = Mutex(),
    private val inFlightIds: MutableSet<String> = mutableSetOf(),
    private val onDraftStateChanged: (Boolean) -> Unit = {},
    private val onClearCapture: () -> Unit = {},
    private val onDelivered: () -> Unit = {},
    private val hostDeclaresRecordAudio: Boolean = false,
    private val recordAudioPermission: (() -> Boolean)? = null,
    private val voiceEngineFactory: ((VoiceRecorderListener) -> VoiceRecordingEngine)? = null,
    initialCapture: Bitmap? = null,
    private val screenshotEncoder: (Bitmap, List<ScreenshotMark>) -> EncodedScreenshot? = { bitmap, marks ->
        ScreenshotBitmapCodec.burnAndEncode(bitmap, marks)
    },
    private val sendExecutor: FeedbackSendExecutor = FeedbackSendExecutor(
        draftStore = draftStore,
        client = client,
        draftMutex = draftMutex,
        inFlightMutex = inFlightMutex,
        inFlightIds = inFlightIds,
        onDraftStateChanged = onDraftStateChanged,
    ),
) {
    private val fields = config.effectiveFields
    private val isPublic = config.isPublic
    private val screenshotsEnabled = fields.screenshot != FeedbackDuckFieldMode.Off
    private val canRecordVoice = VoiceMicRules.shouldShowMic(
        voiceMode = fields.voice,
        isPublicRepo = isPublic,
        hostDeclaresRecordAudio = hostDeclaresRecordAudio,
    )
    private val captureLock = Any()

    // Voice dictation state. Every writer runs on the main thread.
    private var voiceBaseText: String = ""
    private var voiceDictatedText: String = ""
    private var voiceLastMergedMessage: String? = null
    private var voiceStopRequested: Boolean = false
    private var voiceDiscardNextResult: Boolean = false

    @Volatile
    private var voiceEngine: VoiceRecordingEngine? = null

    private val voiceListener = object : VoiceRecorderListener {
        override fun onVoiceStarted() = Unit

        override fun onVoiceElapsed(millis: Long) {
            _uiState.update { state ->
                if (state.isRecordingVoice) {
                    state.copy(voiceRecordingElapsedMs = millis)
                } else {
                    state
                }
            }
        }

        override fun onVoicePartial(text: String) {
            applyVoiceTranscript(text)
        }

        override fun onVoiceFinal(text: String) {
            applyVoiceTranscript(text)
        }

        override fun onVoiceStopped(result: VoiceRecordingResult, reason: VoiceStopReason) {
            voiceStopRequested = false
            if (voiceDiscardNextResult) {
                voiceDiscardNextResult = false
                _uiState.update {
                    it.copy(isRecordingVoice = false, voiceRecordingElapsedMs = 0L)
                }
                return
            }
            applyVoiceStopped(result, reason)
        }

        override fun onVoiceDiscarded(reason: VoiceStopReason) {
            voiceStopRequested = false
            voiceDiscardNextResult = false
            _uiState.update {
                it.copy(isRecordingVoice = false, voiceRecordingElapsedMs = 0L)
            }
        }

        override fun onVoiceFailed(problem: FeedbackProblem) {
            voiceStopRequested = false
            voiceDiscardNextResult = false
            val fieldError = when (problem) {
                FeedbackProblem.AUDIO_TOO_LARGE -> FeedbackFormFieldError.AUDIO_TOO_LARGE
                FeedbackProblem.AUDIO_TOO_LONG -> FeedbackFormFieldError.AUDIO_TOO_LONG
                else -> FeedbackFormFieldError.AUDIO_INVALID
            }
            _uiState.update { state ->
                state.copy(
                    isRecordingVoice = false,
                    voiceRecordingElapsedMs = 0L,
                    voiceError = fieldError,
                )
            }
        }
    }

    @Volatile
    private var formClosed: Boolean = false

    @Volatile
    private var sendCompleted: Boolean = false

    @Volatile
    private var originalCapture: Bitmap? = if (screenshotsEnabled) initialCapture else null

    @Volatile
    private var editBaseBitmap: Bitmap? = null

    @Volatile
    private var editBaseBitmapSourceBytes: ByteArray? = null

    @Volatile
    private var committedMarks: List<ScreenshotMark> = emptyList()

    @Volatile
    private var attachedScreenshotBytes: ByteArray? = null

    @Volatile
    private var attachedThumbnailBitmap: Bitmap? = null

    private val _uiState = MutableStateFlow(
        FeedbackDuckUiState(
            type = types.firstOrNull()?.kind?.toFeedbackType() ?: FeedbackType.BUG,
            typeOptions = types,
            fields = fields,
            isPublicRepo = isPublic,
            branding = config.branding,
            previewPlacement = config.previewPlacement,
            appName = config.appName,
            canRecordVoice = canRecordVoice,
            hasScreenshotCapture = originalCapture != null,
            isScreenshotAttached = fields.screenshot == FeedbackDuckFieldMode.Required &&
                originalCapture != null,
            canMarkupScreenshot = fields.markup,
            screenshotThumbnail = originalCapture,
            editorSourceBitmap = originalCapture,
        ),
    )
    val uiState: StateFlow<FeedbackDuckUiState> = _uiState.asStateFlow()

    @Volatile
    private var activeReport: FeedbackReport? = null

    @Volatile
    private var localSending: Boolean = false

    fun refreshWaitingDraft(): Job = scope.launch {
        val loaded = draftMutex.withLock { draftStore.load() }
        val inFlight = inFlightMutex.withLock { inFlightIds.toSet() }
        applyDraftLoad(loaded, inFlight)
    }

    internal fun onExternalSendStarted(reportId: String) {
        if (localSending) return
        if (_uiState.value.waitingDraftReportId == reportId) {
            _uiState.update { it.copy(isSending = true) }
        }
    }

    internal fun onExternalSendFinished() {
        if (localSending) return
        refreshWaitingDraft()
    }

    internal fun markClosed() {
        synchronized(captureLock) {
            formClosed = true
        }
        runCatching { voiceEngine?.release() }
        voiceEngine = null
    }

    internal fun canAcceptLateCapture(): Boolean = synchronized(captureLock) {
        canAcceptLateCaptureLocked()
    }

    internal fun attachLateCapture(bitmap: Bitmap): Boolean {
        synchronized(captureLock) {
            if (!canAcceptLateCaptureLocked()) {
                return false
            }
            originalCapture = bitmap
            _uiState.update { state ->
                state.copy(
                    hasScreenshotCapture = true,
                    isScreenshotAttached = false,
                    canMarkupScreenshot = fields.markup,
                    screenshotThumbnail = bitmap,
                    editorSourceBitmap = if (state.screen == FeedbackDuckScreen.Editor) {
                        state.editorSourceBitmap
                    } else {
                        bitmap
                    },
                )
            }
            return true
        }
    }

    private fun canAcceptLateCaptureLocked(): Boolean {
        if (!screenshotsEnabled || formClosed || sendCompleted || localSending) return false
        val state = _uiState.value
        if (state.isSending || state.screen == FeedbackDuckScreen.Result) return false
        return originalCapture == null &&
            attachedScreenshotBytes == null &&
            !state.hasScreenshotCapture
    }

    fun onTypeChanged(type: FeedbackType) {
        if (types.none { it.kind.toFeedbackType() == type }) return
        _uiState.update { it.copy(type = type) }
    }

    fun onTitleChanged(title: String) {
        if (fields.title == FeedbackDuckFieldMode.Off) return
        _uiState.update { it.copy(title = title, titleError = null) }
    }

    fun onMessageChanged(message: String) {
        if (_uiState.value.isRecordingVoice) {
            // A user edit during recording. Keep the typed text and drop the dictation.
            voiceBaseText = VoiceTranscript.rebase(message, voiceDictatedText)
        }
        _uiState.update { it.copy(message = message, messageError = null) }
    }

    fun onEmailChanged(email: String) {
        if (fields.email == FeedbackDuckFieldMode.Off) return
        _uiState.update { it.copy(email = email, emailError = null) }
    }

    fun onVoiceNoteChanged(voiceNote: VoiceNote?, dictated: Boolean = voiceNote?.dictated == true) {
        if (fields.voice == FeedbackDuckVoiceMode.Off || isPublic) {
            _uiState.update {
                it.copy(
                    voiceNote = null,
                    pendingVoiceNote = null,
                    dictated = false,
                    voiceError = null,
                )
            }
            return
        }
        _uiState.update {
            it.copy(
                voiceNote = voiceNote,
                pendingVoiceNote = voiceNote,
                dictated = dictated || voiceNote?.dictated == true,
                voiceError = null,
                messageError = if (voiceNote != null && it.messageError == FeedbackFormFieldError.MESSAGE_EMPTY) {
                    null
                } else {
                    it.messageError
                },
            )
        }
    }

    /** Marks the first permission request. The UI shows the note only after a denial. */
    fun onVoicePermissionRequested() {
        _uiState.update { it.copy(voicePermissionRequested = true) }
    }

    /** Applies the runtime permission result. Typing still works after a denial. */
    fun onVoicePermissionResult(granted: Boolean) {
        _uiState.update {
            it.copy(
                voicePermissionRequested = true,
                voicePermissionDenied = !granted,
            )
        }
    }

    /** Start one recording. False means the mic is unavailable or busy. */
    fun beginVoiceRecording(): Boolean {
        if (!canRecordVoice) return false
        val current = _uiState.value
        if (current.isRecordingVoice || current.isSending) return false
        val granted = recordAudioPermission?.invoke() ?: !current.voicePermissionDenied
        if (!granted) {
            _uiState.update { it.copy(voicePermissionRequested = true, voicePermissionDenied = true) }
            return false
        }
        val engine = voiceEngine ?: voiceEngineFactory?.invoke(voiceListener)?.also { voiceEngine = it } ?: return false
        voiceBaseText = current.message
        voiceDictatedText = ""
        voiceLastMergedMessage = null
        voiceStopRequested = false
        if (!engine.start()) return false
        _uiState.update {
            it.copy(
                isRecordingVoice = true,
                voiceRecordingElapsedMs = 0L,
                voiceError = null,
                voicePermissionDenied = false,
            )
        }
        return true
    }

    /** Stop and keep the audio when it is at least one second long. */
    fun stopVoiceRecording(reason: VoiceStopReason = VoiceStopReason.User) {
        if (!_uiState.value.isRecordingVoice) return
        voiceStopRequested = true
        voiceEngine?.stop(reason)
    }

    /** Stop and drop the audio. Used when the form leaves composition. */
    fun cancelVoiceRecording() {
        if (!_uiState.value.isRecordingVoice) return
        if (voiceStopRequested) return
        voiceStopRequested = true
        voiceEngine?.cancel()
    }

    /** Toggle the attach switch. The recorded note stays available until Delete. */
    fun onVoiceAttachToggled(attached: Boolean) {
        if (fields.voice == FeedbackDuckVoiceMode.Off || isPublic) return
        _uiState.update { state ->
            val pending = state.pendingVoiceNote
            if (attached && pending == null) {
                state
            } else {
                state.copy(
                    voiceNote = if (attached) pending else null,
                    voiceError = null,
                    messageError = if (attached && state.messageError == FeedbackFormFieldError.MESSAGE_EMPTY) {
                        null
                    } else {
                        state.messageError
                    },
                )
            }
        }
    }

    /** Delete the recorded note on the form. The typed text stays. */
    fun onVoiceNoteDeleted() {
        if (_uiState.value.isRecordingVoice) {
            voiceDiscardNextResult = true
        }
        cancelVoiceRecording()
        _uiState.update {
            it.copy(
                voiceNote = null,
                pendingVoiceNote = null,
                voiceError = null,
                isRecordingVoice = false,
                voiceRecordingElapsedMs = 0L,
            )
        }
    }

    /** Delete the attached note from the Preview screen and return to the form. */
    fun onPreviewVoiceNoteDeleted() {
        if (_uiState.value.isSending) return
        _uiState.update {
            it.copy(
                screen = FeedbackDuckScreen.Form,
                preview = null,
                voiceNote = null,
                pendingVoiceNote = null,
                voiceError = null,
            )
        }
    }

    private fun applyVoiceTranscript(transcript: String) {
        val clean = transcript.trimFeedbackEdges()
        if (clean.isEmpty()) return
        val current = _uiState.value
        val base = when {
            current.isRecordingVoice -> voiceBaseText
            voiceLastMergedMessage != null && current.message == voiceLastMergedMessage -> voiceBaseText
            voiceLastMergedMessage == null && current.message == voiceBaseText -> voiceBaseText
            else -> return
        }
        voiceDictatedText = clean
        val merged = VoiceTranscript.merge(base, clean)
        voiceLastMergedMessage = merged
        _uiState.update { state ->
            val pending = state.pendingVoiceNote
            val attached = state.voiceNote
            state.copy(
                message = merged,
                messageError = null,
                dictated = true,
                pendingVoiceNote = if (pending != null && !pending.dictated) {
                    VoiceNote(pending.m4aBytes, pending.durationMs, dictated = true)
                } else {
                    pending
                },
                voiceNote = if (attached != null && !attached.dictated) {
                    VoiceNote(attached.m4aBytes, attached.durationMs, dictated = true)
                } else {
                    attached
                },
            )
        }
    }

    private fun applyVoiceStopped(result: VoiceRecordingResult, reason: VoiceStopReason) {
        val dictated = voiceLastMergedMessage != null
        val note = VoiceNote(result.m4aBytes, result.durationMs, dictated)
        _uiState.update { state ->
            state.copy(
                isRecordingVoice = false,
                voiceRecordingElapsedMs = result.durationMs.toLong(),
                pendingVoiceNote = note,
                voiceNote = null,
                voiceError = null,
                dictated = state.dictated || dictated,
                voiceAutoStopCount = if (reason == VoiceStopReason.Auto) {
                    state.voiceAutoStopCount + 1
                } else {
                    state.voiceAutoStopCount
                },
            )
        }
    }

    fun onScreenshotToggled(attached: Boolean) {
        if (!screenshotsEnabled) return
        if (!attached && originalCapture == null) {
            attachedScreenshotBytes = null
            attachedThumbnailBitmap = null
            committedMarks = emptyList()
            _uiState.update {
                it.copy(
                    hasScreenshotCapture = false,
                    isScreenshotAttached = false,
                    canMarkupScreenshot = false,
                    screenshotThumbnail = null,
                    editorSourceBitmap = null,
                    screenshotError = null,
                )
            }
            recycleEditBaseBitmapIfUnused()
            return
        }
        _uiState.update {
            it.copy(
                isScreenshotAttached = attached,
                screenshotError = null,
            )
        }
    }

    fun onOpenEditor() {
        if (!screenshotsEnabled || !fields.markup || _uiState.value.isSending) return
        val currentBytes = attachedScreenshotBytes
        val sourceChanged = editBaseBitmapSourceBytes == null ||
            currentBytes == null ||
            !editBaseBitmapSourceBytes!!.contentEquals(currentBytes)
        if (originalCapture != null || (editBaseBitmap != null && sourceChanged)) {
            if (_uiState.value.editorSourceBitmap === editBaseBitmap) {
                _uiState.update { it.copy(editorSourceBitmap = null) }
            }
            recycleEditBaseBitmapIfUnused()
        }
        val source = originalCapture
            ?: editBaseBitmap
            ?: decodeJpegBitmap(currentBytes)
        if (source == null) {
            if (currentBytes != null) {
                _uiState.update { it.copy(screenshotError = FeedbackFormFieldError.SCREENSHOT_INVALID) }
            }
            return
        }
        if (originalCapture == null && editBaseBitmap == null) {
            editBaseBitmap = source
            editBaseBitmapSourceBytes = currentBytes
        }
        _uiState.update {
            it.copy(
                screen = FeedbackDuckScreen.Editor,
                editorSourceBitmap = source,
                editorMarks = committedMarks,
                editorTool = EditorTool.PEN,
                editorError = null,
            )
        }
    }

    fun onEditorToolSelected(tool: EditorTool) {
        _uiState.update { it.copy(editorTool = tool) }
    }

    fun onEditorAddMark(mark: ScreenshotMark) {
        _uiState.update { state ->
            state.copy(
                editorMarks = state.editorMarks + mark,
                editorError = null,
            )
        }
    }

    fun onEditorUndo() {
        _uiState.update { state ->
            if (state.editorMarks.isEmpty()) {
                state
            } else {
                state.copy(
                    editorMarks = state.editorMarks.dropLast(1),
                    editorError = null,
                )
            }
        }
    }

    fun onEditorCancel() {
        if (_uiState.value.isEncodingScreenshot) return
        _uiState.update {
            it.copy(
                screen = FeedbackDuckScreen.Form,
                editorSourceBitmap = null,
                editorMarks = committedMarks,
                editorTool = EditorTool.PEN,
                editorError = null,
            )
        }
        recycleEditBaseBitmapIfUnused()
    }

    fun onEditorDone(): Job {
        val source = _uiState.value.editorSourceBitmap ?: originalCapture ?: return CompletableDeferred(Unit)
        var accepted = false
        var marksSnapshot: List<ScreenshotMark> = emptyList()
        _uiState.update { state ->
            if (state.isEncodingScreenshot || state.screen != FeedbackDuckScreen.Editor) {
                state
            } else {
                accepted = true
                marksSnapshot = state.editorMarks
                state.copy(isEncodingScreenshot = true, editorError = null)
            }
        }
        if (!accepted) return CompletableDeferred(Unit)

        return scope.launch {
            try {
                val encoded = withContext(defaultDispatcher) {
                    screenshotEncoder(source, marksSnapshot)
                }
                if (encoded == null) {
                    _uiState.update {
                        it.copy(
                            isEncodingScreenshot = false,
                            editorError = FeedbackFormFieldError.SCREENSHOT_INVALID,
                        )
                    }
                    return@launch
                }
                committedMarks = marksSnapshot
                attachedScreenshotBytes = encoded.jpegBytes
                attachedThumbnailBitmap = encoded.previewBitmap
                _uiState.update {
                    it.copy(
                        screen = FeedbackDuckScreen.Form,
                        isScreenshotAttached = true,
                        screenshotError = null,
                        editorError = null,
                        editorSourceBitmap = null,
                        screenshotThumbnail = encoded.previewBitmap ?: source,
                        isEncodingScreenshot = false,
                    )
                }
                recycleEditBaseBitmapIfUnused()
            } finally {
                _uiState.update { it.copy(isEncodingScreenshot = false) }
            }
        }
    }

    fun onPreviewTapped(): Job = scope.launch {
        val current = _uiState.value
        if (current.screen != FeedbackDuckScreen.Form) return@launch
        if (current.isRecordingVoice) stopVoiceRecording()
        val diagnostics = diagnosticsProvider()

        var screenshotBytes: ByteArray? = null
        var previewBitmap: Bitmap? = null
        if (screenshotsEnabled && current.isScreenshotAttached) {
            if (attachedScreenshotBytes == null) {
                val source = originalCapture
                if (source != null) {
                    val encoded = withContext(defaultDispatcher) {
                        screenshotEncoder(source, committedMarks)
                    }
                    if (encoded == null) {
                        _uiState.update { it.copy(screenshotError = FeedbackFormFieldError.SCREENSHOT_INVALID) }
                        return@launch
                    }
                    attachedScreenshotBytes = encoded.jpegBytes
                    attachedThumbnailBitmap = encoded.previewBitmap
                }
            } else if (attachedThumbnailBitmap == null) {
                attachedThumbnailBitmap = withContext(defaultDispatcher) {
                    decodeJpegBitmap(attachedScreenshotBytes)
                }
            }
            screenshotBytes = attachedScreenshotBytes
            previewBitmap = attachedThumbnailBitmap ?: originalCapture
        }

        if (!validateRequiredFields(current)) {
            return@launch
        }

        val candidate = FeedbackReport(
            appId = config.appId,
            reportId = "00000000-0000-4000-8000-000000000000",
            installId = "placeholder",
            type = current.type,
            message = current.message,
            title = if (fields.title == FeedbackDuckFieldMode.Off) null else current.title,
            email = if (fields.email == FeedbackDuckFieldMode.Off) null else current.email,
            diagnostics = diagnostics,
            dictated = if (current.dictated || current.voiceNote?.dictated == true) true else null,
            screenshotBytes = screenshotBytes,
            voiceNote = if (fields.voice == FeedbackDuckVoiceMode.Off) null else current.voiceNote,
        )
        val problem = candidate.validationProblem(isPublic)
        if (problem != null) {
            applyValidationProblem(problem)
            return@launch
        }

        val clean = candidate.forRepo(isPublic).normalized()
        activeReport = null
        _uiState.update {
            it.copy(
                screen = FeedbackDuckScreen.Preview,
                titleError = null,
                messageError = null,
                emailError = null,
                screenshotError = null,
                voiceError = null,
                screenshotThumbnail = attachedThumbnailBitmap ?: originalCapture,
                preview = FeedbackDuckPreviewUi(
                    type = clean.type,
                    typeLabel = typeLabelFor(clean.type),
                    title = clean.title,
                    message = clean.message,
                    email = clean.email,
                    diagnostics = clean.diagnostics,
                    isPublicRepo = isPublic,
                    prefilledIssueUrl = prefilledIssueUrl(clean),
                    screenshotBitmap = if (clean.screenshotBytes != null) previewBitmap else null,
                    voiceNote = clean.voiceNote,
                ),
            )
        }
    }

    private fun validateRequiredFields(state: FeedbackDuckUiState): Boolean {
        val required = FeedbackFormFieldError.REQUIRED
        if (fields.title == FeedbackDuckFieldMode.Required && state.title.trimFeedbackEdges().isEmpty()) {
            _uiState.update { it.copy(titleError = required) }
            return false
        }
        if (fields.email == FeedbackDuckFieldMode.Required) {
            val cleanEmail = state.email.trimFeedbackEdges()
            if (cleanEmail.isEmpty()) {
                _uiState.update { it.copy(emailError = required) }
                return false
            }
            if (!FeedbackReport.isEmailValid(cleanEmail)) {
                _uiState.update { it.copy(emailError = FeedbackFormFieldError.EMAIL_INVALID) }
                return false
            }
        }
        if (
            fields.screenshot == FeedbackDuckFieldMode.Required &&
            state.hasScreenshotCapture &&
            !state.isScreenshotAttached
        ) {
            _uiState.update { it.copy(screenshotError = required) }
            return false
        }
        return true
    }

    private fun typeLabelFor(type: FeedbackType): String {
        val option = types.firstOrNull { it.kind.toFeedbackType() == type }
        val override = option?.label?.trimFeedbackEdges()
        if (!override.isNullOrEmpty()) return override
        return strings?.typeLabel(type.toPublicKind()) ?: type.wire
    }

    private fun prefilledIssueUrl(report: FeedbackReport): String? {
        if (!isPublic || !config.hasPublicRepoSlug) return null
        val slug = config.publicRepo?.slug ?: return null
        val context = FeedbackDuckIssueContext(
            slug = slug,
            typeLabel = typeLabelFor(report.type),
            title = report.title,
            message = report.message,
            fieldLabel = string("feedback.issue.field"),
            valueLabel = string("feedback.issue.value"),
            osLabel = string("feedback.preview.os"),
            osValue = "Android ${report.diagnostics.osVersion}",
            appVersionLabel = string("feedback.preview.app_version"),
            appVersionValue = "${report.diagnostics.appVersion} (${report.diagnostics.build})",
            languageLabel = string("feedback.preview.language"),
            languageValue = report.diagnostics.locale,
        )
        return FeedbackDuckIssueLink.url(context)
    }

    private fun string(key: String, vararg args: Any): String =
        strings?.get(key, *args) ?: key

    fun onBackFromPreview() {
        if (_uiState.value.isSending) return
        _uiState.update { it.copy(screen = FeedbackDuckScreen.Form) }
    }

    fun onSendTapped(): Job {
        if (_uiState.value.isRecordingVoice) stopVoiceRecording()
        var accepted = false
        _uiState.update { state ->
            if (state.isSending) {
                state
            } else {
                accepted = true
                localSending = true
                state.copy(isSending = true)
            }
        }
        if (!accepted) return CompletableDeferred(Unit)

        return scope.launch {
            try {
                val current = _uiState.value
                val diagnostics = current.preview?.diagnostics ?: diagnosticsProvider()
                val screenshotForReport = if (screenshotsEnabled && current.isScreenshotAttached) {
                    if (attachedScreenshotBytes == null) {
                        val source = originalCapture
                        if (source != null) {
                            val encoded = withContext(defaultDispatcher) {
                                screenshotEncoder(source, committedMarks)
                            }
                            if (encoded == null) {
                                _uiState.update {
                                    it.copy(
                                        screen = FeedbackDuckScreen.Form,
                                        screenshotError = FeedbackFormFieldError.SCREENSHOT_INVALID,
                                    )
                                }
                                return@launch
                            }
                            attachedScreenshotBytes = encoded.jpegBytes
                            attachedThumbnailBitmap = encoded.previewBitmap
                        }
                    } else if (attachedThumbnailBitmap == null) {
                        attachedThumbnailBitmap = withContext(defaultDispatcher) {
                            decodeJpegBitmap(attachedScreenshotBytes)
                        }
                    }
                    attachedScreenshotBytes
                } else {
                    null
                }
                val voiceForReport = if (fields.voice != FeedbackDuckVoiceMode.Off && !isPublic) {
                    current.voiceNote
                } else {
                    null
                }
                val dictatedForReport = !isPublic && (current.dictated || voiceForReport?.dictated == true)
                val (created, saveResult) = draftMutex.withLock {
                    val report = draftStore.newReport(
                        appId = config.appId,
                        type = current.type,
                        message = current.message,
                        title = if (fields.title == FeedbackDuckFieldMode.Off) null else current.title,
                        email = if (fields.email == FeedbackDuckFieldMode.Off) null else current.email,
                        diagnostics = diagnostics,
                        isPublicRepo = isPublic,
                        dictated = dictatedForReport,
                        screenshotBytes = screenshotForReport,
                        voiceNote = voiceForReport,
                    )
                    val draft = FeedbackDuckDraft(
                        report = report,
                        createdAtMillis = clock(),
                        attemptCount = 0,
                        lastResultRetryable = false,
                    )
                    val saved = draftStore.save(draft)
                    draft to saved
                }
                activeReport = created.report
                val wasInitiallySaved = saveResult == SaveResult.Saved
                if (wasInitiallySaved) {
                    onDraftStateChanged(true)
                    _uiState.update {
                        it.copy(
                            hasWaitingDraft = true,
                            waitingDraftLabel = created.label(),
                            waitingDraftReportId = created.report.reportId,
                        )
                    }
                }

                val outcome = sendExecutor.executeSend(
                    report = created.report,
                    wasInitiallySaved = wasInitiallySaved,
                )
                if (outcome != null) {
                    applySendOutcome(outcome)
                }
            } finally {
                localSending = false
                val inFlight = inFlightMutex.withLock { inFlightIds.toSet() }
                _uiState.update { state ->
                    val stillInFlight = state.waitingDraftReportId != null && state.waitingDraftReportId in inFlight
                    state.copy(isSending = stillInFlight)
                }
            }
        }
    }

    fun onSendWaitingDraftTapped(): Job {
        var accepted = false
        _uiState.update { state ->
            if (state.isSending) {
                state
            } else {
                accepted = true
                localSending = true
                state.copy(isSending = true)
            }
        }
        if (!accepted) return CompletableDeferred(Unit)

        return scope.launch {
            try {
                val (reportToSend, wasInitiallySaved) = draftMutex.withLock {
                    when (val loaded = draftStore.load()) {
                        is FeedbackDuckDraftLoad.Found -> loaded.draft.report to true
                        else -> {
                            val fallback = activeReport?.takeIf { _uiState.value.screen == FeedbackDuckScreen.Result }
                            if (fallback != null) {
                                val draft = FeedbackDuckDraft(
                                    report = fallback,
                                    createdAtMillis = clock(),
                                    attemptCount = 0,
                                    lastResultRetryable = false,
                                )
                                val saved = draftStore.save(draft)
                                fallback to (saved == SaveResult.Saved)
                            } else {
                                null to false
                            }
                        }
                    }
                }
                if (reportToSend == null) {
                    val loaded = draftMutex.withLock { draftStore.load() }
                    val inFlight = inFlightMutex.withLock { inFlightIds.toSet() }
                    applyDraftLoad(loaded, inFlight)
                    return@launch
                }

                activeReport = reportToSend
                val reportBytes = reportToSend.screenshotBytes
                if (screenshotsEnabled && reportBytes != null && attachedScreenshotBytes == null) {
                    attachedScreenshotBytes = reportBytes
                    if (attachedThumbnailBitmap == null) {
                        attachedThumbnailBitmap = withContext(defaultDispatcher) {
                            decodeJpegBitmap(reportBytes)
                        }
                    }
                }
                val outcome = sendExecutor.executeSend(
                    report = reportToSend,
                    wasInitiallySaved = wasInitiallySaved,
                )
                if (outcome != null) {
                    applySendOutcome(outcome)
                }
            } finally {
                localSending = false
                val inFlight = inFlightMutex.withLock { inFlightIds.toSet() }
                _uiState.update { state ->
                    val trackedId = activeReport?.reportId ?: state.waitingDraftReportId
                    val stillInFlight = trackedId != null && trackedId in inFlight
                    state.copy(isSending = stillInFlight)
                }
            }
        }
    }

    fun onDiscardWaitingDraftTapped(): Job {
        if (_uiState.value.isSending) return CompletableDeferred(Unit)
        return scope.launch {
            draftMutex.withLock {
                draftStore.discardDraft()
            }
            activeReport = null
            onDraftStateChanged(false)
            _uiState.update {
                it.copy(
                    hasWaitingDraft = false,
                    waitingDraftLabel = null,
                    waitingDraftReportId = null,
                )
            }
        }
    }

    fun onEditFromResult() {
        val current = _uiState.value
        val report = activeReport
        val result = current.result
        var nextTitleError: FeedbackFormFieldError? = null
        var nextMessageError: FeedbackFormFieldError? = null
        var nextEmailError: FeedbackFormFieldError? = null
        var nextScreenshotError: FeedbackFormFieldError? = null
        var nextVoiceError: FeedbackFormFieldError? = null

        when (result) {
            is FeedbackDuckResult.TooLarge -> nextMessageError = FeedbackFormFieldError.TOO_LARGE
            is FeedbackDuckResult.Rejected -> when (result.field) {
                "title" -> nextTitleError = FeedbackFormFieldError.TITLE_INVALID
                "email" -> nextEmailError = FeedbackFormFieldError.EMAIL_INVALID
                "message" -> nextMessageError = FeedbackFormFieldError.MESSAGE_INVALID
                "screenshot" -> nextScreenshotError = FeedbackFormFieldError.SCREENSHOT_INVALID
                "audio" -> nextVoiceError = FeedbackFormFieldError.AUDIO_INVALID
                else -> Unit
            }
            else -> Unit
        }

        val attachedBytes = if (screenshotsEnabled) report?.screenshotBytes ?: attachedScreenshotBytes else null
        if (screenshotsEnabled && attachedBytes != null) {
            attachedScreenshotBytes = attachedBytes
        }
        val restoredVoiceNote = if (fields.voice != FeedbackDuckVoiceMode.Off && !isPublic) {
            report?.voiceNote ?: current.voiceNote
        } else {
            null
        }
        val restoredDictated = if (fields.voice != FeedbackDuckVoiceMode.Off && !isPublic) {
            (report?.dictated == true) || current.dictated || restoredVoiceNote?.dictated == true
        } else {
            false
        }
        committedMarks = emptyList()
        val hasAttachedOnEdit = screenshotsEnabled && attachedBytes != null
        _uiState.update { state ->
            state.copy(
                screen = FeedbackDuckScreen.Form,
                type = report?.type ?: state.type,
                title = if (fields.title == FeedbackDuckFieldMode.Off) "" else report?.title.orEmpty(),
                message = report?.message ?: state.message,
                email = if (isPublic || fields.email == FeedbackDuckFieldMode.Off) {
                    ""
                } else {
                    report?.email.orEmpty()
                },
                titleError = nextTitleError,
                messageError = nextMessageError,
                emailError = nextEmailError,
                screenshotError = nextScreenshotError,
                voiceError = nextVoiceError,
                voiceNote = restoredVoiceNote,
                pendingVoiceNote = restoredVoiceNote,
                dictated = restoredDictated,
                editorSourceBitmap = null,
                editorError = null,
                hasScreenshotCapture = hasAttachedOnEdit || originalCapture != null,
                isScreenshotAttached = hasAttachedOnEdit,
                canMarkupScreenshot = fields.markup && (hasAttachedOnEdit || originalCapture != null),
                screenshotThumbnail = if (hasAttachedOnEdit) {
                    attachedThumbnailBitmap ?: originalCapture
                } else {
                    originalCapture
                },
            )
        }
        recycleEditBaseBitmapIfUnused()
        if (attachedBytes != null && screenshotsEnabled && attachedThumbnailBitmap == null) {
            scope.launch {
                val decoded = withContext(defaultDispatcher) { decodeJpegBitmap(attachedBytes) }
                if (decoded != null && attachedScreenshotBytes === attachedBytes && attachedThumbnailBitmap == null) {
                    attachedThumbnailBitmap = decoded
                    _uiState.update { state ->
                        if (state.isScreenshotAttached && state.screenshotThumbnail == null) {
                            state.copy(screenshotThumbnail = decoded)
                        } else {
                            state
                        }
                    }
                }
            }
        }
    }

    private fun decodeJpegBitmap(bytes: ByteArray?): Bitmap? {
        if (bytes == null || bytes.isEmpty()) return null
        return runCatching {
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        }.getOrNull()
    }

    private fun applySendOutcome(outcome: FeedbackSendOutcome) {
        synchronized(captureLock) {
            sendCompleted = true
            onClearCapture()
            originalCapture = null
        }
        committedMarks = emptyList()
        if (outcome.result is FeedbackDuckResult.Delivered) {
            attachedScreenshotBytes = null
            attachedThumbnailBitmap = null
            onDelivered()
        }

        val unsavedRetryText = if (!outcome.isDraftSaved && outcome.result is FeedbackDuckResult.Retry) {
            outcome.report.message
        } else {
            null
        }
        val delivered = outcome.result is FeedbackDuckResult.Delivered
        _uiState.update { state ->
            val withDraft = applyDraftToState(state, outcome.loadedAfter, emptySet())
            withDraft.copy(
                isSending = false,
                screen = FeedbackDuckScreen.Result,
                result = outcome.result,
                isDraftSaved = outcome.isDraftSaved,
                unsavedMessage = unsavedRetryText,
                canMarkupScreenshot = false,
                editorSourceBitmap = null,
                editorMarks = emptyList(),
                editorError = null,
                voiceNote = if (delivered) null else state.voiceNote,
                pendingVoiceNote = if (delivered) null else state.pendingVoiceNote,
                dictated = if (delivered) false else state.dictated,
                voiceError = if (delivered) null else state.voiceError,
                hasScreenshotCapture = if (delivered) false else state.hasScreenshotCapture,
                isScreenshotAttached = if (delivered) false else state.isScreenshotAttached,
                screenshotThumbnail = if (delivered) null else state.screenshotThumbnail,
            )
        }
        recycleEditBaseBitmapIfUnused()
    }

    private fun recycleEditBaseBitmapIfUnused() {
        val candidate = editBaseBitmap ?: return
        editBaseBitmap = null
        editBaseBitmapSourceBytes = null
        if (candidate.isRecycled) return
        val state = _uiState.value
        val inUse = candidate === originalCapture ||
            candidate === attachedThumbnailBitmap ||
            candidate === state.screenshotThumbnail ||
            candidate === state.editorSourceBitmap ||
            candidate === state.preview?.screenshotBitmap
        if (!inUse) {
            candidate.recycle()
        }
    }

    private fun applyDraftLoad(loaded: FeedbackDuckDraftLoad, inFlight: Set<String>) {
        when (loaded) {
            is FeedbackDuckDraftLoad.Found -> {
                activeReport = activeReport ?: loaded.draft.report
                onDraftStateChanged(true)
                _uiState.update { state -> applyDraftToState(state, loaded, inFlight) }
            }
            FeedbackDuckDraftLoad.Missing -> {
                onDraftStateChanged(false)
                _uiState.update { state -> applyDraftToState(state, loaded, inFlight) }
            }
            FeedbackDuckDraftLoad.Unknown -> Unit
        }
    }

    private fun applyDraftToState(
        state: FeedbackDuckUiState,
        loaded: FeedbackDuckDraftLoad,
        inFlight: Set<String>,
    ): FeedbackDuckUiState = when (loaded) {
        is FeedbackDuckDraftLoad.Found -> {
            val draftId = loaded.draft.report.reportId
            state.copy(
                hasWaitingDraft = true,
                waitingDraftLabel = loaded.draft.label(),
                waitingDraftReportId = draftId,
                isSending = localSending || draftId in inFlight,
            )
        }
        FeedbackDuckDraftLoad.Missing -> state.copy(
            hasWaitingDraft = false,
            waitingDraftLabel = null,
            waitingDraftReportId = null,
            isSending = localSending,
        )
        FeedbackDuckDraftLoad.Unknown -> state
    }

    private fun applyValidationProblem(problem: FeedbackProblem) {
        _uiState.update { state ->
            when (problem) {
                FeedbackProblem.EMPTY_MESSAGE -> state.copy(messageError = FeedbackFormFieldError.MESSAGE_EMPTY)
                FeedbackProblem.MESSAGE_TOO_LONG -> state.copy(messageError = FeedbackFormFieldError.MESSAGE_TOO_LONG)
                FeedbackProblem.TITLE_TOO_LONG -> state.copy(titleError = FeedbackFormFieldError.TITLE_TOO_LONG)
                FeedbackProblem.INVALID_EMAIL -> state.copy(emailError = FeedbackFormFieldError.EMAIL_INVALID)
                FeedbackProblem.BODY_TOO_LARGE -> state.copy(messageError = FeedbackFormFieldError.TOO_LARGE)
                FeedbackProblem.SCREENSHOT_TOO_LARGE ->
                    state.copy(screenshotError = FeedbackFormFieldError.SCREENSHOT_TOO_LARGE)
                FeedbackProblem.AUDIO_TOO_LARGE ->
                    state.copy(voiceError = FeedbackFormFieldError.AUDIO_TOO_LARGE)
                FeedbackProblem.AUDIO_TOO_LONG ->
                    state.copy(voiceError = FeedbackFormFieldError.AUDIO_TOO_LONG)
                FeedbackProblem.AUDIO_INVALID ->
                    state.copy(voiceError = FeedbackFormFieldError.AUDIO_INVALID)
                FeedbackProblem.VIDEO_TOO_LARGE -> state.copy(messageError = FeedbackFormFieldError.TOO_LARGE)
                FeedbackProblem.VIDEO_INVALID -> state.copy(messageError = FeedbackFormFieldError.MESSAGE_INVALID)
                FeedbackProblem.BAD_APP_ID -> state.copy(messageError = FeedbackFormFieldError.REJECTED)
            }
        }
    }
}
