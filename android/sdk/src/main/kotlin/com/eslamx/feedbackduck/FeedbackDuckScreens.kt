package com.eslamx.feedbackduck

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.view.HapticFeedbackConstants
import android.widget.VideoView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.core.net.toUri
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

@Composable
internal fun FeedbackDuckFlow(
    model: FeedbackDuckFormModel,
    theme: FeedbackDuckTheme,
    darkTheme: Boolean,
    onClose: () -> Unit,
) {
    val uiState by model.uiState.collectAsStateWithLifecycle()
    val palette = if (darkTheme) theme.dark else theme.light
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val view = LocalView.current

    LaunchedEffect(uiState.voiceAutoStopCount) {
        if (uiState.voiceAutoStopCount > 0) {
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
        }
    }

    LaunchedEffect(uiState.screenRecordingAutoStopCount) {
        if (uiState.screenRecordingAutoStopCount > 0) {
            view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        }
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                model.stopVoiceRecording(VoiceStopReason.Background)
                model.onHostStopped()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            model.cancelVoiceRecording()
        }
    }

    LaunchedEffect(uiState.screen) {
        if (uiState.screen == FeedbackDuckScreen.Preview || uiState.screen == FeedbackDuckScreen.Editor) {
            focusManager.clearFocus(force = true)
            keyboardController?.hide()
        }
    }

    BackHandler(enabled = uiState.screen == FeedbackDuckScreen.Preview) {
        model.onBackFromPreview()
    }
    BackHandler(enabled = uiState.screen == FeedbackDuckScreen.Editor) {
        model.onEditorCancel()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .then(
                if (uiState.isRecordingScreen) {
                    // The form hides while recording. The stop pill lives in its own window,
                    // so the captured window never contains it (decision 16).
                    Modifier
                } else {
                    Modifier.background(palette.background)
                },
            )
            .semantics { testTagsAsResourceId = true },
    ) {
        if (uiState.isRecordingScreen) {
            return@Box
        }
        when (uiState.screen) {
            FeedbackDuckScreen.Form -> FeedbackFormScreen(
                uiState = uiState,
                theme = theme,
                palette = palette,
                onClose = onClose,
                onTypeSelected = model::onTypeChanged,
                onTitleChanged = model::onTitleChanged,
                onMessageChanged = model::onMessageChanged,
                onEmailChanged = model::onEmailChanged,
                onScreenshotToggled = model::onScreenshotToggled,
                onOpenEditor = model::onOpenEditor,
                onVoiceStart = { model.beginVoiceRecording() },
                onVoiceStop = { model.stopVoiceRecording() },
                onVoiceCancel = model::cancelVoiceRecording,
                onVoicePermissionRequested = model::onVoicePermissionRequested,
                onVoicePermissionResult = model::onVoicePermissionResult,
                onVoiceAttachToggled = model::onVoiceAttachToggled,
                onVoiceDelete = model::onVoiceNoteDeleted,
                onRecordScreen = { micGranted, micDeniedFallback ->
                    model.beginScreenRecording(
                        micPermissionGranted = micGranted,
                        micPermissionDeniedFallback = micDeniedFallback,
                    )
                },
                onVideoDelete = model::onVideoDeleted,
                onVideoTrim = { model.onScreenVideoTrimTapped() },
                onPreview = { model.onPreviewTapped() },
                onSendWaitingDraft = { model.onSendWaitingDraftTapped() },
                onDiscardWaitingDraft = { model.onDiscardWaitingDraftTapped() },
            )
            FeedbackDuckScreen.Editor -> FeedbackEditorScreen(
                uiState = uiState,
                theme = theme,
                palette = palette,
                onCancel = model::onEditorCancel,
                onDone = { model.onEditorDone() },
                onToolSelected = model::onEditorToolSelected,
                onAddMark = model::onEditorAddMark,
                onUndo = model::onEditorUndo,
            )
            FeedbackDuckScreen.Preview -> FeedbackPreviewScreen(
                uiState = uiState,
                theme = theme,
                palette = palette,
                onBack = model::onBackFromPreview,
                onSend = { model.onSendTapped() },
                onVoiceDelete = model::onPreviewVoiceNoteDeleted,
                onVideoDelete = model::onPreviewVideoDeleted,
            )
            FeedbackDuckScreen.Result -> FeedbackResultScreen(
                uiState = uiState,
                theme = theme,
                palette = palette,
                onDone = onClose,
                onSendNow = { model.onSendWaitingDraftTapped() },
                onEdit = model::onEditFromResult,
                onDiscard = {
                    model.onDiscardWaitingDraftTapped()
                    onClose()
                },
            )
        }
    }
}

@Composable
private fun FeedbackTopBar(
    contentDescriptionText: String,
    testTagId: String?,
    palette: FeedbackDuckPalette,
    onClick: () -> Unit,
    trailing: @Composable () -> Unit = {},
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .statusBarsPadding()
            .height(52.dp)
            .padding(horizontal = 8.dp),
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                .clip(RoundedCornerShape(10.dp))
                .then(if (testTagId != null) Modifier.testTag(testTagId) else Modifier)
                .semantics { contentDescription = contentDescriptionText }
                .clickable(role = Role.Button, onClick = onClick),
        ) {
            BackChevronIcon(tint = palette.ink)
        }
        Spacer(modifier = Modifier.weight(1f))
        trailing()
    }
}

@Suppress("LongParameterList")
@Composable
private fun FeedbackFormScreen(
    uiState: FeedbackDuckUiState,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onClose: () -> Unit,
    onTypeSelected: (FeedbackType) -> Unit,
    onTitleChanged: (String) -> Unit,
    onMessageChanged: (String) -> Unit,
    onEmailChanged: (String) -> Unit,
    onScreenshotToggled: (Boolean) -> Unit,
    onOpenEditor: () -> Unit,
    onVoiceStart: () -> Unit,
    onVoiceStop: () -> Unit,
    onVoiceCancel: () -> Unit,
    onVoicePermissionRequested: () -> Unit,
    onVoicePermissionResult: (Boolean) -> Unit,
    onVoiceAttachToggled: (Boolean) -> Unit,
    onVoiceDelete: () -> Unit,
    onRecordScreen: (micPermissionGranted: Boolean, micPermissionDeniedFallback: Boolean) -> Unit,
    onVideoDelete: () -> Unit,
    onVideoTrim: () -> Unit,
    onPreview: () -> Unit,
    onSendWaitingDraft: () -> Unit,
    onDiscardWaitingDraft: () -> Unit,
) {
    val focusManager = LocalFocusManager.current
    val previewEnabled = uiState.canPreview && !uiState.isSending
    val context = LocalContext.current
    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        onVoicePermissionResult(granted)
        if (granted) onVoiceStart()
    }
    val videoMicPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        onRecordScreen(granted, !granted)
    }
    val recordScreenAction = {
        if (!uiState.canRecordVideoAudio) {
            onRecordScreen(false, false)
        } else {
            val granted = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO,
            ) == PackageManager.PERMISSION_GRANTED
            if (granted) {
                onRecordScreen(true, false)
            } else {
                videoMicPermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
            }
        }
    }
    val micAction = {
        val granted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        when {
            granted -> onVoiceStart()
            uiState.voicePermissionRequested -> Unit
            else -> {
                onVoicePermissionRequested()
                permissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
            }
        }
    }
    val previewAction = {
        focusManager.clearFocus()
        onPreview()
    }
    DisposableEffect(Unit) {
        onDispose { onVoiceCancel() }
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .imePadding(),
    ) {
        FeedbackTopBar(
            contentDescriptionText = stringResource(R.string.feedback_common_close),
            testTagId = "feedback.form.close",
            palette = palette,
            onClick = onClose,
        ) {
            if (uiState.previewPlacement == FeedbackDuckPreviewPlacement.TopBar) {
                TopBarTextButton(
                    label = stringResource(R.string.feedback_form_preview),
                    enabled = previewEnabled,
                    testTagId = "feedback.form.preview",
                    theme = theme,
                    palette = palette,
                    onClick = previewAction,
                )
            }
        }

        Column(
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 4.dp),
        ) {
            Column(modifier = Modifier.padding(horizontal = 4.dp)) {
                BasicText(
                    text = stringResource(R.string.feedback_row_title),
                    style = TextStyle(
                        fontFamily = theme.titleFont,
                        fontWeight = FontWeight.Bold,
                        fontSize = 30.sp,
                        lineHeight = 34.sp,
                        letterSpacing = (-0.3).sp,
                        color = palette.ink,
                    ),
                    modifier = Modifier.semantics { heading() },
                )
                Spacer(modifier = Modifier.height(8.dp))
                BasicText(
                    text = stringResource(R.string.feedback_form_lead),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 16.sp,
                        lineHeight = 22.sp,
                        color = palette.muted,
                    ),
                )
            }

            if (uiState.hasWaitingDraft && uiState.waitingDraftLabel != null) {
                WaitingDraftPanel(
                    label = uiState.waitingDraftLabel,
                    isSending = uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onSendNow = onSendWaitingDraft,
                    onDiscard = onDiscardWaitingDraft,
                )
            }

            if (uiState.typeOptions.size > 1) {
                TypeSegmentedControl(
                    selectedType = uiState.type,
                    options = uiState.typeOptions,
                    theme = theme,
                    palette = palette,
                    onSelect = onTypeSelected,
                )
            }

            if (uiState.fields.title != FeedbackDuckFieldMode.Off) {
                FeedbackInputField(
                    label = stringResource(
                        if (uiState.fields.title == FeedbackDuckFieldMode.Required) {
                            R.string.feedback_form_title_required
                        } else {
                            R.string.feedback_form_title
                        },
                    ),
                    placeholder = stringResource(R.string.feedback_form_title_placeholder),
                    value = uiState.title,
                    onValueChange = onTitleChanged,
                    errorText = fieldErrorMessage(uiState.titleError),
                    testTagId = "feedback.form.title",
                    minHeight = 54.dp,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                    theme = theme,
                    palette = palette,
                )
            }

            FeedbackInputField(
                label = stringResource(R.string.feedback_form_message),
                placeholder = stringResource(R.string.feedback_form_message_placeholder),
                value = uiState.message,
                onValueChange = onMessageChanged,
                errorText = fieldErrorMessage(uiState.messageError),
                testTagId = "feedback.form.message",
                minHeight = 150.dp,
                singleLine = false,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                theme = theme,
                palette = palette,
                trailing = if (uiState.canRecordVoice) {
                    {
                        VoiceMicControl(
                            isRecording = uiState.isRecordingVoice,
                            elapsedMs = uiState.voiceRecordingElapsedMs,
                            enabled = !uiState.isSending,
                            theme = theme,
                            palette = palette,
                            onMic = micAction,
                            onStop = onVoiceStop,
                        )
                    }
                } else {
                    null
                },
            )

            if (uiState.voicePermissionDenied) {
                BasicText(
                    text = stringResource(R.string.feedback_form_voice_permission_denied),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        lineHeight = 20.sp,
                        color = palette.muted,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 4.dp)
                        .testTag("feedback.form.voice.permission"),
                )
            }

            val voiceNote = uiState.pendingVoiceNote
            if (voiceNote != null && !uiState.isRecordingVoice) {
                VoiceNoteCard(
                    title = stringResource(R.string.feedback_form_voice_title),
                    durationMs = voiceNote.durationMs,
                    bytes = voiceNote.m4aBytes,
                    testTagPrefix = "feedback.form.voice",
                    attached = uiState.voiceNote != null,
                    attachLabel = stringResource(R.string.feedback_form_voice_attach),
                    deleteLabel = stringResource(R.string.feedback_form_voice_delete),
                    retentionNote = null,
                    errorText = fieldErrorMessage(uiState.voiceError),
                    isBusy = uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onAttachToggled = onVoiceAttachToggled,
                    onDelete = onVoiceDelete,
                )
            } else if (uiState.voiceError != null) {
                BasicText(
                    text = fieldErrorMessage(uiState.voiceError).orEmpty(),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 13.sp,
                        lineHeight = 18.sp,
                        color = palette.danger,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 4.dp)
                        .testTag("feedback.form.voice.error"),
                )
            }

            if (uiState.canRecordScreen && uiState.videoClip == null) {
                VideoRecordSection(
                    enabled = !uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onRecord = recordScreenAction,
                )
            }

            val videoClip = uiState.videoClip
            if (videoClip == null) {
                VideoNoticeLabel(
                    notice = uiState.visibleVideoNotice,
                    testTagPrefix = "feedback.video",
                    theme = theme,
                    palette = palette,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 4.dp),
                )
            }
            if (videoClip != null) {
                VideoNoteCard(
                    clip = videoClip,
                    thumbnail = uiState.videoThumbnail,
                    notice = uiState.visibleVideoNotice,
                    trimAvailable = uiState.videoTrimAvailable,
                    errorText = fieldErrorMessage(uiState.videoError),
                    isBusy = uiState.isSending,
                    testTagPrefix = "feedback.video",
                    theme = theme,
                    palette = palette,
                    onDelete = onVideoDelete,
                    onTrim = onVideoTrim,
                )
            }

            if (uiState.fields.email != FeedbackDuckFieldMode.Off) {
                FeedbackInputField(
                    label = stringResource(
                        if (uiState.fields.email == FeedbackDuckFieldMode.Required) {
                            R.string.feedback_form_email_required
                        } else {
                            R.string.feedback_form_email
                        },
                    ),
                    placeholder = stringResource(R.string.feedback_form_email_placeholder),
                    value = uiState.email,
                    onValueChange = onEmailChanged,
                    errorText = fieldErrorMessage(uiState.emailError),
                    testTagId = "feedback.form.email",
                    minHeight = 54.dp,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                    theme = theme,
                    palette = palette,
                )
            }

            if (uiState.hasScreenshotCapture) {
                ScreenshotAttachSection(
                    attached = uiState.isScreenshotAttached,
                    canMarkup = uiState.canMarkupScreenshot,
                    isSending = uiState.isSending,
                    thumbnail = uiState.screenshotThumbnail,
                    errorText = fieldErrorMessage(uiState.screenshotError),
                    theme = theme,
                    palette = palette,
                    onToggle = onScreenshotToggled,
                    onMarkup = onOpenEditor,
                )
            }

            // The end of the scroll content. Nothing is pinned, so the keyboard never covers a field.
            Column(
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(top = 8.dp, bottom = 16.dp),
            ) {
                if (uiState.previewPlacement == FeedbackDuckPreviewPlacement.Inline) {
                    PrimaryButton(
                        label = stringResource(R.string.feedback_form_preview),
                        enabled = previewEnabled,
                        isLoading = false,
                        testTagId = "feedback.form.preview",
                        theme = theme,
                        palette = palette,
                        onClick = previewAction,
                    )
                }
                if (uiState.branding) {
                    BrandingFooter(theme = theme, palette = palette)
                }
            }
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun TopBarTextButton(
    label: String,
    enabled: Boolean,
    testTagId: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onClick: () -> Unit,
) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(RoundedCornerShape(10.dp))
            .testTag(testTagId)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp),
    ) {
        BasicText(
            text = label,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.SemiBold,
                fontSize = 17.sp,
                color = palette.accent,
            ),
        )
    }
}

@Composable
private fun WaitingDraftPanel(
    label: String,
    isSending: Boolean,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onSendNow: () -> Unit,
    onDiscard: () -> Unit,
) {
    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .border(1.dp, palette.line, RoundedCornerShape(theme.cardRadius))
            .clip(RoundedCornerShape(theme.cardRadius))
            .background(palette.surface)
            .padding(14.dp)
            .testTag("feedback.draft.panel"),
    ) {
        BasicText(
            text = stringResource(R.string.feedback_draft_waiting),
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.SemiBold,
                fontSize = 16.sp,
                color = palette.ink,
            ),
        )
        BasicText(
            text = stringResource(R.string.feedback_draft_not_sent, label),
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontSize = 14.sp,
                lineHeight = 20.sp,
                color = palette.muted,
            ),
        )
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 48.dp)
                    .clip(RoundedCornerShape(theme.controlRadius))
                    .background(palette.accent)
                    .alpha(if (isSending) 0.5f else 1f)
                    .testTag("feedback.draft.sendNow")
                    .clickable(enabled = !isSending, role = Role.Button, onClick = onSendNow)
                    .padding(horizontal = 12.dp),
            ) {
                if (isSending) {
                    SpinningProgressIndicator(color = palette.onAccent, indicatorSize = 18.dp)
                } else {
                    BasicText(
                        text = stringResource(R.string.feedback_draft_send_now),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 15.sp,
                            color = palette.onAccent,
                        ),
                    )
                }
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 48.dp)
                    .clip(RoundedCornerShape(theme.controlRadius))
                    .background(palette.inset)
                    .alpha(if (isSending) 0.5f else 1f)
                    .testTag("feedback.draft.discard")
                    .clickable(enabled = !isSending, role = Role.Button, onClick = onDiscard)
                    .padding(horizontal = 12.dp),
            ) {
                BasicText(
                    text = stringResource(R.string.feedback_draft_discard),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 15.sp,
                        color = palette.ink,
                    ),
                )
            }
        }
    }
}

@Composable
private fun TypeSegmentedControl(
    selectedType: FeedbackType,
    options: List<FeedbackDuckTypeOption>,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onSelect: (FeedbackType) -> Unit,
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(theme.controlRadius))
            .background(palette.inset)
            .padding(4.dp)
            .testTag("feedback.form.type"),
    ) {
        options.forEach { option ->
            val item = option.kind.toFeedbackType()
            val isSelected = item == selectedType
            val label = typeLabel(item, options)
            val segmentShape = RoundedCornerShape(9.dp)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 48.dp)
                    .clip(segmentShape)
                    .then(
                        if (isSelected) {
                            Modifier
                                .background(palette.surface, segmentShape)
                                .border(1.dp, palette.line, segmentShape)
                        } else {
                            Modifier
                        },
                    )
                    .semantics { selected = isSelected }
                    .clickable(role = Role.Tab) { onSelect(item) }
                    .padding(horizontal = 6.dp, vertical = 6.dp),
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    option.icon?.let { icon ->
                        Image(
                            imageVector = icon,
                            contentDescription = null,
                            colorFilter = ColorFilter.tint(if (isSelected) palette.ink else palette.muted),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    BasicText(
                        text = label,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 15.sp,
                            textAlign = TextAlign.Center,
                            color = if (isSelected) palette.ink else palette.muted,
                        ),
                    )
                }
            }
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun FeedbackInputField(
    label: String,
    placeholder: String,
    value: String,
    onValueChange: (String) -> Unit,
    errorText: String?,
    testTagId: String,
    minHeight: Dp,
    singleLine: Boolean,
    keyboardOptions: KeyboardOptions,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    trailing: (@Composable () -> Unit)? = null,
) {
    val borderColor = if (errorText != null) palette.danger else palette.line
    val shape = RoundedCornerShape(theme.controlRadius)

    Column(modifier = Modifier.fillMaxWidth()) {
        BasicText(
            text = label,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.SemiBold,
                fontSize = 15.sp,
                color = palette.ink,
            ),
        )
        Spacer(modifier = Modifier.height(8.dp))
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = singleLine,
                keyboardOptions = keyboardOptions,
                cursorBrush = SolidColor(palette.ink),
                textStyle = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 17.sp,
                    lineHeight = 23.sp,
                    color = palette.ink,
                ),
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = minHeight)
                    .clip(shape)
                    .background(palette.surface, shape)
                    .border(1.dp, borderColor, shape)
                    .padding(horizontal = 14.dp, vertical = 15.dp)
                    .semantics { contentDescription = label }
                    .testTag(testTagId),
                decorationBox = { innerTextField ->
                    Box(
                        contentAlignment = Alignment.TopStart,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        if (value.isEmpty()) {
                            BasicText(
                                text = placeholder,
                                style = TextStyle(
                                    fontFamily = theme.bodyFont,
                                    fontSize = 17.sp,
                                    lineHeight = 23.sp,
                                    color = palette.muted,
                                ),
                            )
                        }
                        innerTextField()
                    }
                },
            )
            trailing?.invoke()
        }
        if (errorText != null) {
            Spacer(modifier = Modifier.height(6.dp))
            BasicText(
                text = errorText,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.danger,
                ),
            )
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun VoiceMicControl(
    isRecording: Boolean,
    elapsedMs: Long,
    enabled: Boolean,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onMic: () -> Unit,
    onStop: () -> Unit,
) {
    val micLabel = stringResource(R.string.feedback_form_voice_mic)
    val stopLabel = stringResource(R.string.feedback_form_voice_stop)
    val circle = CircleShape
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (isRecording) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(54.dp)
                    .clip(circle)
                    .background(palette.accent, circle)
                    .alpha(if (enabled) 1f else 0.5f)
                    .testTag("feedback.form.voice.stop")
                    .semantics { contentDescription = stopLabel }
                    .clickable(enabled = enabled, role = Role.Button, onClick = onStop),
            ) {
                VoiceStopIcon(tint = palette.onAccent)
            }
            BasicText(
                text = VoiceRecordingRules.formatDuration(elapsedMs),
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontWeight = FontWeight.Medium,
                    fontSize = 13.sp,
                    color = palette.muted,
                ),
                modifier = Modifier.testTag("feedback.form.voice.timer"),
            )
        } else {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(54.dp)
                    .clip(circle)
                    .background(palette.inset, circle)
                    .border(1.dp, palette.line, circle)
                    .alpha(if (enabled) 1f else 0.5f)
                    .testTag("feedback.form.voice.mic")
                    .semantics { contentDescription = micLabel }
                    .clickable(enabled = enabled, role = Role.Button, onClick = onMic),
            ) {
                VoiceMicIcon(tint = palette.ink)
            }
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun VoiceNoteCard(
    title: String,
    durationMs: Int,
    bytes: ByteArray,
    testTagPrefix: String,
    attached: Boolean,
    attachLabel: String?,
    deleteLabel: String,
    retentionNote: String?,
    errorText: String?,
    isBusy: Boolean,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onAttachToggled: ((Boolean) -> Unit)?,
    onDelete: () -> Unit,
) {
    val context = LocalContext.current
    val player = remember(bytes) { VoiceNotePlayer(context) }
    var isPlaying by remember(bytes) { mutableStateOf(false) }
    DisposableEffect(player) {
        onDispose { player.release() }
    }
    val cardShape = RoundedCornerShape(theme.cardRadius)
    val borderColor = if (errorText != null) palette.danger else palette.line
    val duration = VoiceRecordingRules.formatDuration(durationMs.toLong())

    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(palette.inset, cardShape)
            .border(1.dp, borderColor, cardShape)
            .padding(12.dp)
            .testTag("$testTagPrefix.row"),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .background(palette.surface, CircleShape)
                    .border(1.dp, palette.line, CircleShape)
                    .testTag("$testTagPrefix.play")
                    .semantics { contentDescription = title }
                    .clickable(enabled = !isBusy, role = Role.Button) {
                        isPlaying = player.toggle(bytes) { isPlaying = false }
                    },
            ) {
                if (isPlaying) {
                    VoicePauseIcon(tint = palette.ink)
                } else {
                    VoicePlayIcon(tint = palette.ink)
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                BasicText(
                    text = title,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 16.sp,
                        color = palette.ink,
                    ),
                )
                Spacer(modifier = Modifier.height(2.dp))
                BasicText(
                    text = duration,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        color = palette.muted,
                    ),
                    modifier = Modifier.testTag("$testTagPrefix.duration"),
                )
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .testTag("$testTagPrefix.delete")
                    .semantics { contentDescription = deleteLabel }
                    .clickable(enabled = !isBusy, role = Role.Button, onClick = onDelete),
            ) {
                VoiceDeleteIcon(tint = palette.muted)
            }
        }

        if (onAttachToggled != null && attachLabel != null) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .testTag("$testTagPrefix.attach")
                    .semantics(mergeDescendants = true) {}
                    .toggleable(
                        value = attached,
                        enabled = !isBusy,
                        role = Role.Switch,
                        onValueChange = onAttachToggled,
                    )
                    .padding(vertical = 4.dp),
            ) {
                BasicText(
                    text = attachLabel,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 15.sp,
                        color = palette.ink,
                    ),
                    modifier = Modifier.weight(1f),
                )
                FeedbackSwitchVisual(checked = attached, palette = palette)
            }
        }

        if (retentionNote != null) {
            BasicText(
                text = retentionNote,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.muted,
                ),
                modifier = Modifier.testTag("$testTagPrefix.note"),
            )
        }

        if (errorText != null) {
            BasicText(
                text = errorText,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.danger,
                ),
            )
        }
    }
}

@Composable
private fun VideoRecordSection(
    enabled: Boolean,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onRecord: () -> Unit,
) {
    val label = stringResource(R.string.feedback_form_video_record)
    val shape = RoundedCornerShape(theme.cardRadius)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(palette.inset, shape)
            .border(1.dp, palette.line, shape)
            .alpha(if (enabled) 1f else 0.5f)
            .defaultMinSize(minHeight = 52.dp)
            .testTag("feedback.video.record")
            .semantics { contentDescription = label }
            .clickable(enabled = enabled, role = Role.Button, onClick = onRecord)
            .padding(horizontal = 14.dp, vertical = 10.dp),
    ) {
        ScreenRecordIcon(tint = palette.ink)
        BasicText(
            text = label,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.Medium,
                fontSize = 16.sp,
                color = palette.ink,
            ),
        )
    }
}

@Suppress("LongParameterList", "LongMethod")
@Composable
private fun VideoNoteCard(
    clip: VideoClip,
    thumbnail: Bitmap?,
    notice: ScreenVideoNotice?,
    trimAvailable: Boolean,
    errorText: String?,
    isBusy: Boolean,
    testTagPrefix: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onDelete: () -> Unit,
    onTrim: (() -> Unit)?,
    retentionNote: String? = null,
) {
    val title = stringResource(R.string.feedback_form_video_title)
    val playLabel = stringResource(R.string.feedback_form_video_play)
    val deleteLabel = stringResource(R.string.feedback_form_video_delete)
    val cardShape = RoundedCornerShape(theme.cardRadius)
    val borderColor = if (errorText != null) palette.danger else palette.line
    var isPlaying by remember(clip.file) { mutableStateOf(false) }

    if (isPlaying) {
        VideoPlayerDialog(
            file = clip.file,
            aspectRatio = thumbnail?.let { it.width.toFloat() / it.height.coerceAtLeast(1).toFloat() },
            theme = theme,
            palette = palette,
            onDismiss = { isPlaying = false },
        )
    }

    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(palette.inset, cardShape)
            .border(1.dp, borderColor, cardShape)
            .padding(12.dp)
            .testTag("$testTagPrefix.row"),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(width = 108.dp, height = 68.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(palette.surface, RoundedCornerShape(8.dp))
                    .border(1.dp, palette.line, RoundedCornerShape(8.dp))
                    .testTag("$testTagPrefix.play")
                    .semantics { contentDescription = playLabel }
                    .clickable(enabled = !isBusy, role = Role.Button) { isPlaying = true },
            ) {
                if (thumbnail != null) {
                    Image(
                        bitmap = remember(thumbnail) { thumbnail.asImageBitmap() },
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    ScreenRecordIcon(tint = palette.muted)
                }
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(palette.accent.copy(alpha = 0.72f), CircleShape),
                ) {
                    VoicePlayIcon(tint = palette.onAccent)
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                BasicText(
                    text = title,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 16.sp,
                        color = palette.ink,
                    ),
                )
                Spacer(modifier = Modifier.height(2.dp))
                BasicText(
                    text = ScreenVideoRules.formatDuration(clip.durationMs),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        color = palette.muted,
                    ),
                    modifier = Modifier.testTag("$testTagPrefix.duration"),
                )
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .testTag("$testTagPrefix.delete")
                    .semantics { contentDescription = deleteLabel }
                    .clickable(enabled = !isBusy, role = Role.Button, onClick = onDelete),
            ) {
                VoiceDeleteIcon(tint = palette.muted)
            }
        }

        if (trimAvailable && onTrim != null) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(palette.surface)
                    .alpha(if (isBusy) 0.5f else 1f)
                    .testTag("$testTagPrefix.trim")
                    .clickable(enabled = !isBusy, role = Role.Button, onClick = onTrim),
            ) {
                BasicText(
                    text = stringResource(R.string.feedback_form_video_trim),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 15.sp,
                        color = palette.ink,
                    ),
                )
            }
        }

        if (retentionNote != null) {
            BasicText(
                text = retentionNote,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.muted,
                ),
                modifier = Modifier.testTag("$testTagPrefix.note"),
            )
        }

        VideoNoticeLabel(
            notice = notice,
            testTagPrefix = testTagPrefix,
            theme = theme,
            palette = palette,
        )

        if (errorText != null) {
            BasicText(
                text = errorText,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.danger,
                ),
                modifier = Modifier.testTag("$testTagPrefix.error"),
            )
        }
    }
}

@Composable
private fun VideoNoticeLabel(
    notice: ScreenVideoNotice?,
    testTagPrefix: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    modifier: Modifier = Modifier,
) {
    noticeText(notice)?.let { text ->
        BasicText(
            text = text,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontSize = 13.sp,
                lineHeight = 18.sp,
                color = palette.muted,
            ),
            modifier = modifier.testTag("$testTagPrefix.notice"),
        )
    }
}

@Composable
private fun noticeText(notice: ScreenVideoNotice?): String? = when (notice) {
    ScreenVideoNotice.TooShort -> stringResource(R.string.feedback_form_video_notice_short)
    ScreenVideoNotice.CaptureFailed -> stringResource(R.string.feedback_form_video_notice_failed)
    ScreenVideoNotice.TooLarge -> stringResource(R.string.feedback_form_video_notice_large)
    ScreenVideoNotice.MicMutedFallback -> stringResource(R.string.feedback_form_video_notice_mic_muted)
    ScreenVideoNotice.NeedsText -> stringResource(R.string.feedback_form_video_notice_needs_text)
    null -> null
}

/** The in-SDK player. A `VideoView` in a Compose dialog needs no extra dependency. */
@Composable
private fun VideoPlayerDialog(
    file: java.io.File,
    aspectRatio: Float?,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onDismiss: () -> Unit,
) {
    Dialog(onDismissRequest = onDismiss) {
        Column(
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(palette.surface)
                .padding(12.dp),
        ) {
            AndroidView(
                factory = { context ->
                    VideoView(context).apply {
                        setVideoPath(file.absolutePath)
                        setOnPreparedListener { player ->
                            player.isLooping = false
                            start()
                        }
                    }
                },
                onRelease = { player ->
                    runCatching {
                        player.stopPlayback()
                        player.suspend()
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio((aspectRatio ?: (16f / 9f)).coerceAtLeast(0.3f))
                    .testTag("feedback.video.player"),
            )
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(palette.inset)
                    .clickable(role = Role.Button, onClick = onDismiss),
            ) {
                BasicText(
                    text = stringResource(R.string.feedback_common_close),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 15.sp,
                        color = palette.ink,
                    ),
                )
            }
        }
    }
}

@Composable
private fun ScreenRecordIcon(tint: Color, modifier: Modifier = Modifier) {
    Canvas(modifier = modifier.size(22.dp)) {
        val stroke = 1.8.dp.toPx()
        drawRoundRect(
            color = tint,
            topLeft = Offset(0f, size.height * 0.12f),
            size = Size(size.width, size.height * 0.76f),
            cornerRadius = CornerRadius(4.dp.toPx(), 4.dp.toPx()),
            style = Stroke(width = stroke),
        )
        drawCircle(
            color = tint,
            radius = size.minDimension * 0.18f,
            center = Offset(size.width / 2f, size.height / 2f),
        )
    }
}

@Composable
private fun FeedbackPreviewScreen(
    uiState: FeedbackDuckUiState,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onBack: () -> Unit,
    onSend: () -> Unit,
    onVoiceDelete: () -> Unit,
    onVideoDelete: () -> Unit,
) {
    val preview = uiState.preview ?: return
    Column(
        modifier = Modifier
            .fillMaxSize()
            .imePadding(),
    ) {
        FeedbackTopBar(
            contentDescriptionText = stringResource(R.string.feedback_common_back),
            testTagId = null,
            palette = palette,
            onClick = onBack,
        )

        Column(
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 4.dp),
        ) {
            Column(modifier = Modifier.padding(horizontal = 4.dp)) {
                BasicText(
                    text = stringResource(R.string.feedback_preview_title),
                    style = TextStyle(
                        fontFamily = theme.titleFont,
                        fontWeight = FontWeight.Bold,
                        fontSize = 30.sp,
                        lineHeight = 34.sp,
                        letterSpacing = (-0.3).sp,
                        color = palette.ink,
                    ),
                    modifier = Modifier
                        .semantics { heading() }
                        .testTag("feedback.preview.text"),
                )
                Spacer(modifier = Modifier.height(8.dp))
                BasicText(
                    text = stringResource(R.string.feedback_preview_lead),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 16.sp,
                        lineHeight = 22.sp,
                        color = palette.muted,
                    ),
                )
            }

            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(theme.cardRadius))
                    .background(palette.inset)
                    .padding(16.dp),
            ) {
                BasicText(
                    text = preview.typeLabel.uppercase(),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 13.sp,
                        letterSpacing = 0.8.sp,
                        color = palette.muted,
                    ),
                )
                if (preview.title != null) {
                    BasicText(
                        text = preview.title,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 16.sp,
                            lineHeight = 22.sp,
                            color = palette.ink,
                        ),
                    )
                }
                BasicText(
                    text = preview.message,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 16.sp,
                        lineHeight = 22.sp,
                        color = palette.ink,
                    ),
                )
                if (preview.email != null) {
                    BasicText(
                        text = preview.email,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            color = palette.muted,
                        ),
                    )
                }
            }

            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(theme.cardRadius))
                    .background(palette.inset)
                    .padding(16.dp),
            ) {
                BasicText(
                    text = stringResource(R.string.feedback_preview_also_sent).uppercase(),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 13.sp,
                        letterSpacing = 0.8.sp,
                        color = palette.muted,
                    ),
                )
                DiagnosticsRow(
                    label = stringResource(R.string.feedback_preview_os),
                    value = "Android ${preview.diagnostics.osVersion}",
                    theme = theme,
                    palette = palette,
                )
                DiagnosticsRow(
                    label = stringResource(R.string.feedback_preview_app_version),
                    value = "${preview.diagnostics.appVersion} (${preview.diagnostics.build})",
                    theme = theme,
                    palette = palette,
                )
                DiagnosticsRow(
                    label = stringResource(R.string.feedback_preview_language),
                    value = preview.diagnostics.locale,
                    theme = theme,
                    palette = palette,
                )
            }

            if (preview.screenshotBitmap != null) {
                val screenshotBitmap = preview.screenshotBitmap
                Column(
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(theme.cardRadius))
                        .background(palette.inset)
                        .padding(16.dp),
                ) {
                    BasicText(
                        text = stringResource(R.string.feedback_preview_screenshot).uppercase(),
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 13.sp,
                            letterSpacing = 0.8.sp,
                            color = palette.muted,
                        ),
                    )
                    val previewAspect = screenshotBitmap.width.toFloat() /
                        screenshotBitmap.height.coerceAtLeast(1).toFloat()
                    Image(
                        bitmap = remember(screenshotBitmap) { screenshotBitmap.asImageBitmap() },
                        contentDescription = stringResource(R.string.feedback_preview_screenshot),
                        contentScale = ContentScale.FillWidth,
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(previewAspect.coerceAtLeast(0.1f))
                            .clip(RoundedCornerShape(theme.cardRadius))
                            .border(1.dp, palette.line, RoundedCornerShape(theme.cardRadius))
                            .testTag("feedback.preview.screenshot"),
                    )
                }
            }

            if (preview.voiceNote != null) {
                val note = preview.voiceNote
                VoiceNoteCard(
                    title = stringResource(R.string.feedback_form_voice_title),
                    durationMs = note.durationMs,
                    bytes = note.m4aBytes,
                    testTagPrefix = "feedback.preview.voice",
                    attached = false,
                    attachLabel = null,
                    deleteLabel = stringResource(R.string.feedback_form_voice_delete),
                    retentionNote = stringResource(R.string.feedback_preview_voice_note),
                    errorText = null,
                    isBusy = uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onAttachToggled = null,
                    onDelete = onVoiceDelete,
                )
            }

            if (preview.videoClip != null) {
                VideoNoteCard(
                    clip = preview.videoClip,
                    thumbnail = preview.videoThumbnail,
                    notice = null,
                    trimAvailable = false,
                    errorText = null,
                    isBusy = uiState.isSending,
                    testTagPrefix = "feedback.video.preview",
                    theme = theme,
                    palette = palette,
                    onDelete = onVideoDelete,
                    onTrim = null,
                    retentionNote = stringResource(
                        if (preview.videoClip.hasAudio) {
                            R.string.feedback_preview_video_note_audio
                        } else {
                            R.string.feedback_preview_video_note
                        },
                    ),
                )
            }

            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.Top,
                modifier = Modifier
                    .fillMaxWidth()
                    .then(
                        if (preview.isPublicRepo) {
                            Modifier.testTag("feedback.preview.public")
                        } else {
                            Modifier
                        },
                    ),
            ) {
                LockNoteIcon(
                    tint = palette.muted,
                    modifier = Modifier.padding(top = 1.dp),
                )
                BasicText(
                    text = when {
                        preview.isPublicRepo -> stringResource(R.string.feedback_preview_public)
                        preview.hasScreenshot -> stringResource(
                            R.string.feedback_preview_private_screenshot,
                            uiState.appName,
                        )
                        else -> stringResource(R.string.feedback_preview_private, uiState.appName)
                    },
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        lineHeight = 20.sp,
                        color = palette.muted,
                    ),
                )
            }

            preview.prefilledIssueUrl
                ?.takeIf(FeedbackDuckIssueLink::isTrustedGitHubUrl)
                ?.let { issueUrl ->
                val context = LocalContext.current
                Column(
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 4.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .defaultMinSize(minHeight = 48.dp)
                            .testTag("feedback.preview.github")
                            .clickable(role = Role.Button) { openUrl(context, issueUrl) },
                    ) {
                        BasicText(
                            text = stringResource(R.string.feedback_preview_github_link),
                            style = TextStyle(
                                fontFamily = theme.bodyFont,
                                fontWeight = FontWeight.SemiBold,
                                fontSize = 15.sp,
                                color = palette.ink,
                            ),
                        )
                        OpenInNewIcon(tint = palette.ink)
                    }
                    BasicText(
                        text = stringResource(R.string.feedback_preview_github_note),
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontSize = 13.sp,
                            lineHeight = 18.sp,
                            color = palette.muted,
                        ),
                    )
                }
            }
        }

        FooterContainer {
            PrimaryButton(
                label = stringResource(R.string.feedback_preview_send),
                enabled = !uiState.isSending,
                isLoading = uiState.isSending,
                testTagId = "feedback.preview.send",
                theme = theme,
                palette = palette,
                onClick = onSend,
            )
        }
    }
}

@Composable
private fun DiagnosticsRow(
    label: String,
    value: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        BasicText(
            text = label,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontSize = 14.sp,
                color = palette.muted,
            ),
            modifier = Modifier.width(120.dp),
        )
        Box(modifier = Modifier.weight(1f)) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                BasicText(
                    text = value,
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        color = palette.ink,
                    ),
                )
            }
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun FeedbackResultScreen(
    uiState: FeedbackDuckUiState,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onDone: () -> Unit,
    onSendNow: () -> Unit,
    onEdit: () -> Unit,
    onDiscard: () -> Unit,
) {
    val result = uiState.result ?: return
    val isUnsavedRetry = result is FeedbackDuckResult.Retry && !uiState.isDraftSaved
    val copy = resultCopy(result, uiState.appName, isUnsavedRetry)
    val context = LocalContext.current

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .testTag("feedback.status"),
    ) {
        Column(
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.Start,
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 16.dp),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(64.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(palette.inset),
            ) {
                when (result) {
                    is FeedbackDuckResult.Delivered -> CheckMarkIcon(tint = palette.ink)
                    is FeedbackDuckResult.Retry -> ClockIcon(tint = palette.ink)
                    is FeedbackDuckResult.Rejected,
                    FeedbackDuckResult.TooLarge,
                    FeedbackDuckResult.Disabled,
                    FeedbackDuckResult.MediaUnavailable,
                    is FeedbackDuckResult.Unexpected,
                    -> AlertCircleIcon(tint = palette.ink)
                }
            }
            Spacer(modifier = Modifier.height(12.dp))
            BasicText(
                text = copy.title,
                style = TextStyle(
                    fontFamily = theme.titleFont,
                    fontWeight = FontWeight.Bold,
                    fontSize = 30.sp,
                    lineHeight = 34.sp,
                    letterSpacing = (-0.3).sp,
                    color = palette.ink,
                ),
                modifier = Modifier
                    .semantics { heading() }
                    .testTag("feedback.result.title"),
            )
            Spacer(modifier = Modifier.height(12.dp))
            BasicText(
                text = copy.body,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 16.sp,
                    lineHeight = 22.sp,
                    color = palette.muted,
                ),
            )
            val unsavedMessage = uiState.unsavedMessage
            if (isUnsavedRetry && !unsavedMessage.isNullOrEmpty()) {
                Spacer(modifier = Modifier.height(16.dp))
                SelectionContainer(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(theme.cardRadius))
                        .background(palette.inset)
                        .padding(16.dp),
                ) {
                    BasicText(
                        text = unsavedMessage,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontSize = 15.sp,
                            lineHeight = 21.sp,
                            color = palette.ink,
                        ),
                    )
                }
            }
        }

        FooterContainer {
            PrimaryButton(
                label = stringResource(R.string.feedback_common_done),
                enabled = !uiState.isSending,
                isLoading = false,
                testTagId = "feedback.result.done",
                theme = theme,
                palette = palette,
                onClick = onDone,
            )
            when (result) {
                is FeedbackDuckResult.Delivered -> {
                    result.issueUrl
                        ?.takeIf(FeedbackDuckIssueLink::isTrustedGitHubUrl)
                        ?.let { issueUrl ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                            modifier = Modifier
                                .fillMaxWidth()
                                .defaultMinSize(minHeight = 48.dp)
                                .testTag("feedback.result.github")
                                .clickable(role = Role.Button) { openUrl(context, issueUrl) }
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                        ) {
                            BasicText(
                                text = stringResource(R.string.feedback_result_view_on_github),
                                style = TextStyle(
                                    fontFamily = theme.bodyFont,
                                    fontWeight = FontWeight.SemiBold,
                                    fontSize = 16.sp,
                                    color = palette.ink,
                                ),
                            )
                            OpenInNewIcon(tint = palette.ink)
                        }
                    }
                }
                is FeedbackDuckResult.Retry -> SecondaryButton(
                    label = stringResource(R.string.feedback_draft_send_now),
                    isDanger = false,
                    enabled = !uiState.isSending,
                    isLoading = uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onClick = onSendNow,
                )
                is FeedbackDuckResult.Rejected,
                FeedbackDuckResult.TooLarge,
                FeedbackDuckResult.MediaUnavailable,
                -> SecondaryButton(
                    label = stringResource(R.string.feedback_status_edit),
                    isDanger = false,
                    enabled = !uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onClick = onEdit,
                )
                FeedbackDuckResult.Disabled,
                is FeedbackDuckResult.Unexpected,
                -> SecondaryButton(
                    label = stringResource(R.string.feedback_draft_discard),
                    isDanger = true,
                    enabled = !uiState.isSending,
                    theme = theme,
                    palette = palette,
                    onClick = onDiscard,
                )
            }
        }
    }
}

@Composable
private fun FooterContainer(
    verticalSpacing: Dp = 4.dp,
    content: @Composable () -> Unit,
) {
    Column(
        verticalArrangement = Arrangement.spacedBy(verticalSpacing),
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 20.dp),
    ) {
        content()
    }
}

@Composable
private fun BrandingFooter(
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .testTag("feedback.footer"),
    ) {
        Image(
            imageVector = FeedbackDuckMarkVector,
            contentDescription = null,
            colorFilter = ColorFilter.tint(palette.muted),
            modifier = Modifier.size(14.dp),
        )
        BasicText(
            text = stringResource(R.string.feedback_footer_brand),
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontSize = 13.sp,
                color = palette.muted,
            ),
        )
    }
}

@Suppress("LongParameterList")
@Composable
private fun PrimaryButton(
    label: String,
    enabled: Boolean,
    isLoading: Boolean,
    testTagId: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(theme.controlRadius)
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 54.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(shape)
            .background(palette.accent, shape)
            .testTag(testTagId)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        if (isLoading) {
            SpinningProgressIndicator(color = palette.onAccent)
        } else {
            BasicText(
                text = label,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 17.sp,
                    color = palette.onAccent,
                ),
            )
        }
    }
}

@Suppress("LongParameterList")
@Composable
private fun SecondaryButton(
    label: String,
    isDanger: Boolean,
    enabled: Boolean,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    isLoading: Boolean = false,
    onClick: () -> Unit,
) {
    val contentColor = if (isDanger) palette.danger else palette.ink
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 48.dp)
            .clip(RoundedCornerShape(theme.controlRadius))
            .testTag("feedback.result.secondary")
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        if (isLoading) {
            SpinningProgressIndicator(color = contentColor, indicatorSize = 18.dp)
        } else {
            BasicText(
                text = label,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 16.sp,
                    color = contentColor,
                ),
            )
        }
    }
}

@Composable
private fun typeLabel(type: FeedbackType, options: List<FeedbackDuckTypeOption>): String {
    val override = options.firstOrNull { it.kind.toFeedbackType() == type }
        ?.label
        ?.trim()
        ?.takeIf { it.isNotEmpty() }
    if (override != null) return override
    return when (type) {
        FeedbackType.BUG -> stringResource(R.string.feedback_type_bug)
        FeedbackType.IDEA -> stringResource(R.string.feedback_type_idea)
        FeedbackType.OTHER -> stringResource(R.string.feedback_type_other)
    }
}

@Composable
private fun fieldErrorMessage(error: FeedbackFormFieldError?): String? = when (error) {
    null -> null
    FeedbackFormFieldError.MESSAGE_EMPTY -> stringResource(R.string.feedback_form_error_message_empty)
    FeedbackFormFieldError.MESSAGE_TOO_LONG -> stringResource(R.string.feedback_form_error_message_too_long)
    FeedbackFormFieldError.TITLE_TOO_LONG -> stringResource(R.string.feedback_form_error_title_too_long)
    FeedbackFormFieldError.EMAIL_INVALID -> stringResource(R.string.feedback_form_error_email_invalid)
    FeedbackFormFieldError.TOO_LARGE -> stringResource(R.string.feedback_form_error_too_large)
    FeedbackFormFieldError.TITLE_INVALID -> stringResource(R.string.feedback_form_error_title_invalid)
    FeedbackFormFieldError.MESSAGE_INVALID -> stringResource(R.string.feedback_form_error_message_invalid)
    FeedbackFormFieldError.SCREENSHOT_INVALID,
    FeedbackFormFieldError.SCREENSHOT_TOO_LARGE,
    -> stringResource(R.string.feedback_form_error_screenshot_invalid)
    FeedbackFormFieldError.AUDIO_INVALID,
    FeedbackFormFieldError.AUDIO_TOO_LARGE,
    FeedbackFormFieldError.AUDIO_TOO_LONG,
    -> stringResource(R.string.feedback_form_error_audio_invalid)
    FeedbackFormFieldError.VIDEO_INVALID -> stringResource(R.string.feedback_form_error_video_invalid)
    FeedbackFormFieldError.REQUIRED -> stringResource(R.string.feedback_form_error_required)
    FeedbackFormFieldError.REJECTED -> stringResource(R.string.feedback_status_rejected_body)
}

@Suppress("LongParameterList")
@Composable
private fun ScreenshotAttachSection(
    attached: Boolean,
    canMarkup: Boolean,
    isSending: Boolean,
    thumbnail: Bitmap?,
    errorText: String?,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onToggle: (Boolean) -> Unit,
    onMarkup: () -> Unit,
) {
    val cardShape = RoundedCornerShape(theme.cardRadius)
    val thumbShape = RoundedCornerShape(8.dp)
    val borderColor = if (errorText != null) palette.danger else palette.line

    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier
                .fillMaxWidth()
                .clip(cardShape)
                .background(palette.inset, cardShape)
                .border(1.dp, borderColor, cardShape)
                .testTag("feedback.form.screenshot")
                .semantics(mergeDescendants = true) {}
                .toggleable(
                    value = attached,
                    enabled = !isSending,
                    role = Role.Switch,
                    onValueChange = onToggle,
                )
                .padding(horizontal = 12.dp, vertical = 8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(width = 56.dp, height = 100.dp)
                    .clip(thumbShape)
                    .background(palette.background, thumbShape)
                    .border(1.dp, palette.line, thumbShape)
                    .testTag("feedback.form.screenshot.thumb"),
            ) {
                if (thumbnail != null) {
                    Image(
                        bitmap = remember(thumbnail) { thumbnail.asImageBitmap() },
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                BasicText(
                    text = stringResource(R.string.feedback_form_screenshot),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.Medium,
                        fontSize = 16.sp,
                        color = palette.ink,
                    ),
                )
                Spacer(modifier = Modifier.height(2.dp))
                BasicText(
                    text = stringResource(R.string.feedback_form_screenshot_detail),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 14.sp,
                        lineHeight = 18.sp,
                        color = palette.muted,
                    ),
                )
            }
            FeedbackSwitchVisual(checked = attached, palette = palette)
        }

        if (attached && canMarkup) {
            val buttonShape = RoundedCornerShape(theme.controlRadius)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = 54.dp)
                    .clip(buttonShape)
                    .background(palette.inset, buttonShape)
                    .border(1.dp, palette.line, buttonShape)
                    .testTag("feedback.form.screenshot.markup")
                    .clickable(enabled = !isSending, role = Role.Button, onClick = onMarkup)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            ) {
                BasicText(
                    text = stringResource(R.string.feedback_form_screenshot_markup),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 17.sp,
                        color = palette.ink,
                    ),
                )
            }
        }

        if (errorText != null) {
            BasicText(
                text = errorText,
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = palette.danger,
                ),
            )
        }
    }
}

@Composable
private fun FeedbackSwitchVisual(
    checked: Boolean,
    palette: FeedbackDuckPalette,
) {
    Box(
        contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
        modifier = Modifier
            .size(width = 50.dp, height = 30.dp)
            .clip(CircleShape)
            .background(if (checked) palette.accent else palette.line, CircleShape)
            .padding(3.dp),
    ) {
        Box(
            modifier = Modifier
                .size(24.dp)
                .clip(CircleShape)
                .background(if (checked) palette.onAccent else Color.White, CircleShape),
        )
    }
}

@Suppress("LongParameterList", "LongMethod")
@Composable
private fun FeedbackEditorScreen(
    uiState: FeedbackDuckUiState,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onCancel: () -> Unit,
    onDone: () -> Unit,
    onToolSelected: (EditorTool) -> Unit,
    onAddMark: (ScreenshotMark) -> Unit,
    onUndo: () -> Unit,
) {
    val sourceBitmap = uiState.editorSourceBitmap ?: return
    val imageWidth = sourceBitmap.width.coerceAtLeast(1)
    val imageHeight = sourceBitmap.height.coerceAtLeast(1)
    val canvasDescription = stringResource(R.string.feedback_editor_canvas)

    var activePenPoints by remember { mutableStateOf<List<ImagePoint>>(emptyList()) }
    var activeRectPreview by remember { mutableStateOf<Pair<ImagePoint, ImagePoint>?>(null) }

    val currentTool by rememberUpdatedState(uiState.editorTool)
    val currentOnAddMark by rememberUpdatedState(onAddMark)
    val backLabel = stringResource(R.string.feedback_common_back)

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .height(52.dp)
                .padding(horizontal = 8.dp),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .semantics { contentDescription = backLabel }
                    .clickable(enabled = !uiState.isEncodingScreenshot, role = Role.Button, onClick = onCancel),
            ) {
                BackChevronIcon(tint = palette.ink)
            }
            BasicText(
                text = stringResource(R.string.feedback_editor_title),
                style = TextStyle(
                    fontFamily = theme.bodyFont,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 17.sp,
                    textAlign = TextAlign.Center,
                    color = palette.ink,
                ),
                modifier = Modifier
                    .weight(1f)
                    .semantics { heading() },
            )
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .testTag("feedback.editor.done")
                    .clickable(enabled = !uiState.isEncodingScreenshot, role = Role.Button, onClick = onDone)
                    .padding(horizontal = 12.dp),
            ) {
                if (uiState.isEncodingScreenshot) {
                    SpinningProgressIndicator(color = palette.accent, indicatorSize = 18.dp)
                } else {
                    BasicText(
                        text = stringResource(R.string.feedback_common_done),
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 16.sp,
                            color = palette.accent,
                        ),
                    )
                }
            }
        }

        BoxWithConstraints(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(palette.inset)
                .padding(horizontal = 16.dp, vertical = 14.dp),
        ) {
            val imageAspect = imageWidth.toFloat() / imageHeight.toFloat()
            val containerWidth = maxWidth.value.coerceAtLeast(1f)
            val containerHeight = maxHeight.value.coerceAtLeast(1f)
            val containerAspect = containerWidth / containerHeight
            val (fitWidthDp, fitHeightDp) = if (imageAspect > containerAspect) {
                maxWidth to (maxWidth / imageAspect)
            } else {
                (maxHeight * imageAspect) to maxHeight
            }

            val imageBitmap = remember(sourceBitmap) { sourceBitmap.asImageBitmap() }
            val canvasShape = RoundedCornerShape(12.dp)

            Box(
                modifier = Modifier
                    .size(width = fitWidthDp, height = fitHeightDp)
                    .clip(canvasShape)
                    .border(1.dp, palette.line, canvasShape)
                    .testTag("feedback.editor.canvas")
                    .semantics { contentDescription = canvasDescription }
                    .pointerInput(imageWidth, imageHeight) {
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            down.consume()
                            val widthPx = size.width.toFloat()
                            val heightPx = size.height.toFloat()
                            val startImg = ScreenshotMarks.toImagePoint(
                                viewX = down.position.x,
                                viewY = down.position.y,
                                viewWidth = widthPx,
                                viewHeight = heightPx,
                                imageWidth = imageWidth,
                                imageHeight = imageHeight,
                            )
                            when (currentTool) {
                                EditorTool.PEN -> {
                                    val points = mutableListOf(startImg)
                                    activePenPoints = points.toList()
                                    drag(down.id) { change ->
                                        change.consume()
                                        val point = ScreenshotMarks.toImagePoint(
                                            viewX = change.position.x,
                                            viewY = change.position.y,
                                            viewWidth = widthPx,
                                            viewHeight = heightPx,
                                            imageWidth = imageWidth,
                                            imageHeight = imageHeight,
                                        )
                                        points += point
                                        activePenPoints = points.toList()
                                    }
                                    if (points.isNotEmpty()) {
                                        currentOnAddMark(ScreenshotMark.Pen(points.toList()))
                                    }
                                    activePenPoints = emptyList()
                                }
                                EditorTool.BOX, EditorTool.HIDE -> {
                                    val rectTool = currentTool
                                    var endImg = startImg
                                    activeRectPreview = startImg to endImg
                                    val finished = drag(down.id) { change ->
                                        change.consume()
                                        endImg = ScreenshotMarks.toImagePoint(
                                            viewX = change.position.x,
                                            viewY = change.position.y,
                                            viewWidth = widthPx,
                                            viewHeight = heightPx,
                                            imageWidth = imageWidth,
                                            imageHeight = imageHeight,
                                        )
                                        activeRectPreview = startImg to endImg
                                    }
                                    if (finished) {
                                        ScreenshotMarks.buildRectMark(
                                            tool = rectTool,
                                            start = startImg,
                                            end = endImg,
                                            imageWidth = imageWidth,
                                            imageHeight = imageHeight,
                                        )?.let(currentOnAddMark)
                                    }
                                    activeRectPreview = null
                                }
                            }
                        }
                    },
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    drawImage(
                        image = imageBitmap,
                        dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()),
                    )
                    val scale = size.width / imageWidth.toFloat()
                    val strokePx = ScreenshotMarks.strokeWidthPx(imageWidth, imageHeight) * scale

                    uiState.editorMarks.forEach { mark ->
                        drawScreenshotMark(mark = mark, scale = scale, strokePx = strokePx)
                    }

                    if (activePenPoints.isNotEmpty()) {
                        drawScreenshotMark(
                            mark = ScreenshotMark.Pen(activePenPoints),
                            scale = scale,
                            strokePx = strokePx,
                        )
                    }
                    activeRectPreview?.let { (start, end) ->
                        val left = min(start.x, end.x) * scale
                        val top = min(start.y, end.y) * scale
                        val rectW = (max(start.x, end.x) - min(start.x, end.x)) * scale
                        val rectH = (max(start.y, end.y) - min(start.y, end.y)) * scale
                        if (currentTool == EditorTool.HIDE) {
                            drawRect(
                                color = Color(ScreenshotMarks.HIDE_COLOR_ARGB),
                                topLeft = Offset(left, top),
                                size = Size(rectW, rectH),
                            )
                        } else if (currentTool == EditorTool.BOX) {
                            drawRect(
                                color = Color(ScreenshotMarks.MARK_COLOR_ARGB),
                                topLeft = Offset(left, top),
                                size = Size(rectW, rectH),
                                style = Stroke(width = strokePx, join = StrokeJoin.Round),
                            )
                        }
                    }
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(palette.background),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(1.dp)
                    .background(palette.line),
            )
            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 20.dp),
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    EditorToolButton(
                        label = stringResource(R.string.feedback_editor_pen),
                        selected = uiState.editorTool == EditorTool.PEN,
                        enabled = !uiState.isEncodingScreenshot,
                        testTagId = "feedback.editor.pen",
                        theme = theme,
                        palette = palette,
                        onClick = { onToolSelected(EditorTool.PEN) },
                        modifier = Modifier.weight(1f),
                    ) { tint ->
                        EditorPenIcon(tint = tint)
                    }
                    EditorToolButton(
                        label = stringResource(R.string.feedback_editor_box),
                        selected = uiState.editorTool == EditorTool.BOX,
                        enabled = !uiState.isEncodingScreenshot,
                        testTagId = "feedback.editor.box",
                        theme = theme,
                        palette = palette,
                        onClick = { onToolSelected(EditorTool.BOX) },
                        modifier = Modifier.weight(1f),
                    ) { tint ->
                        EditorBoxIcon(tint = tint)
                    }
                    EditorToolButton(
                        label = stringResource(R.string.feedback_editor_hide),
                        selected = uiState.editorTool == EditorTool.HIDE,
                        enabled = !uiState.isEncodingScreenshot,
                        testTagId = "feedback.editor.hide",
                        theme = theme,
                        palette = palette,
                        onClick = { onToolSelected(EditorTool.HIDE) },
                        modifier = Modifier.weight(1f),
                    ) { tint ->
                        EditorHideIcon(tint = tint)
                    }
                    EditorToolButton(
                        label = stringResource(R.string.feedback_editor_undo),
                        selected = false,
                        selectable = false,
                        enabled = uiState.editorMarks.isNotEmpty() && !uiState.isEncodingScreenshot,
                        testTagId = "feedback.editor.undo",
                        theme = theme,
                        palette = palette,
                        onClick = onUndo,
                        modifier = Modifier.weight(1f),
                    ) { tint ->
                        EditorUndoIcon(tint = tint)
                    }
                }
                val editorErrorText = fieldErrorMessage(uiState.editorError)
                if (editorErrorText != null) {
                    BasicText(
                        text = editorErrorText,
                        style = TextStyle(
                            fontFamily = theme.bodyFont,
                            fontSize = 13.sp,
                            lineHeight = 18.sp,
                            textAlign = TextAlign.Center,
                            color = palette.danger,
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("feedback.editor.error"),
                    )
                }
                BasicText(
                    text = stringResource(R.string.feedback_editor_hint),
                    style = TextStyle(
                        fontFamily = theme.bodyFont,
                        fontSize = 13.sp,
                        lineHeight = 18.sp,
                        textAlign = TextAlign.Center,
                        color = palette.muted,
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

private fun DrawScope.drawScreenshotMark(
    mark: ScreenshotMark,
    scale: Float,
    strokePx: Float,
) {
    when (mark) {
        is ScreenshotMark.Pen -> {
            val points = mark.points
            if (points.isEmpty()) return
            val markColor = Color(ScreenshotMarks.MARK_COLOR_ARGB)
            if (points.size == 1) {
                drawCircle(
                    color = markColor,
                    radius = strokePx / 2f,
                    center = Offset(points[0].x * scale, points[0].y * scale),
                )
                return
            }
            val path = Path().apply {
                moveTo(points[0].x * scale, points[0].y * scale)
                for (index in 1 until points.size) {
                    lineTo(points[index].x * scale, points[index].y * scale)
                }
            }
            drawPath(
                path = path,
                color = markColor,
                style = Stroke(
                    width = strokePx,
                    cap = StrokeCap.Round,
                    join = StrokeJoin.Round,
                ),
            )
        }
        is ScreenshotMark.Box -> drawRect(
            color = Color(ScreenshotMarks.MARK_COLOR_ARGB),
            topLeft = Offset(mark.left * scale, mark.top * scale),
            size = Size((mark.right - mark.left) * scale, (mark.bottom - mark.top) * scale),
            style = Stroke(width = strokePx, join = StrokeJoin.Round),
        )
        is ScreenshotMark.Hide -> drawRect(
            color = Color(ScreenshotMarks.HIDE_COLOR_ARGB),
            topLeft = Offset(mark.left * scale, mark.top * scale),
            size = Size((mark.right - mark.left) * scale, (mark.bottom - mark.top) * scale),
        )
    }
}

@Suppress("LongParameterList")
@Composable
private fun EditorToolButton(
    label: String,
    selected: Boolean,
    enabled: Boolean,
    testTagId: String,
    theme: FeedbackDuckTheme,
    palette: FeedbackDuckPalette,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    selectable: Boolean = true,
    icon: @Composable (Color) -> Unit,
) {
    val shape = RoundedCornerShape(theme.controlRadius)
    val bgColor = if (selected) palette.accent else palette.inset
    val fgColor = if (selected) palette.onAccent else palette.ink

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically),
        modifier = modifier
            .defaultMinSize(minHeight = 54.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(shape)
            .background(bgColor, shape)
            .testTag(testTagId)
            .semantics {
                if (selectable) {
                    this.selected = selected
                }
            }
            .clickable(enabled = enabled, role = if (selectable) Role.Tab else Role.Button, onClick = onClick)
            .padding(horizontal = 4.dp, vertical = 6.dp),
    ) {
        icon(fgColor)
        BasicText(
            text = label,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.SemiBold,
                fontSize = 12.sp,
                color = fgColor,
            ),
        )
    }
}

private fun openUrl(context: Context, url: String) {
    try {
        context.startActivity(
            Intent(Intent.ACTION_VIEW, url.toUri())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    } catch (_: Exception) {
        // No browser installed. Stay on the current screen.
    }
}

private data class ResultCopy(val title: String, val body: String)

@Composable
private fun resultCopy(
    result: FeedbackDuckResult,
    appName: String,
    isUnsavedRetry: Boolean,
): ResultCopy = when (result) {
    is FeedbackDuckResult.Delivered -> ResultCopy(
        title = stringResource(R.string.feedback_status_delivered_title),
        body = stringResource(R.string.feedback_status_delivered_body),
    )
    is FeedbackDuckResult.Retry -> ResultCopy(
        title = stringResource(R.string.feedback_status_retry_title),
        body = if (isUnsavedRetry) {
            stringResource(R.string.feedback_status_retry_body_unsaved)
        } else {
            stringResource(R.string.feedback_status_retry_body, appName)
        },
    )
    is FeedbackDuckResult.Rejected -> ResultCopy(
        title = stringResource(R.string.feedback_status_rejected_title),
        body = stringResource(R.string.feedback_status_rejected_body),
    )
    FeedbackDuckResult.TooLarge -> ResultCopy(
        title = stringResource(R.string.feedback_status_too_large_title),
        body = stringResource(R.string.feedback_status_too_large_body),
    )
    FeedbackDuckResult.Disabled -> ResultCopy(
        title = stringResource(R.string.feedback_status_disabled_title),
        body = stringResource(R.string.feedback_status_disabled_body, appName),
    )
    FeedbackDuckResult.MediaUnavailable -> ResultCopy(
        title = stringResource(R.string.feedback_status_rejected_title),
        body = stringResource(R.string.feedback_status_media_unavailable_body),
    )
    is FeedbackDuckResult.Unexpected -> ResultCopy(
        title = stringResource(R.string.feedback_status_unexpected_title),
        body = stringResource(R.string.feedback_status_unexpected_body),
    )
}
