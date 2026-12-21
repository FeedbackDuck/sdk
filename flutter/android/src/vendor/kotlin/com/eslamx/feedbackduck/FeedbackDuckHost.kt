package com.eslamx.feedbackduck

import android.content.Context
import android.hardware.SensorManager
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.roundToInt
import kotlinx.coroutines.delay

/**
 * Wraps the host app's root composable to provide the floating feedback bubble
 * and lifecycle-aware shake detection.
 *
 * Host activities must call `enableEdgeToEdge()` so `WindowInsets.ime` and
 * `WindowInsets.safeDrawing` report accurate keyboard and safe-area insets for the bubble.
 */
@Composable
fun FeedbackDuckHost(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val configVersion by FeedbackDuck.configVersion.collectAsStateWithLifecycle()
    val strings = remember(configVersion) {
        FeedbackDuck.currentStrings()
            ?: FeedbackDuckStrings(context.applicationContext, "", emptyMap())
    }
    CompositionLocalProvider(LocalFeedbackDuckStrings provides strings) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .semantics { testTagsAsResourceId = true },
        ) {
            content()

            FeedbackDuckOverlayContent(
                darkTheme = darkTheme,
                overlayContext = context,
            )
        }
    }
}

@Composable
internal fun FeedbackDuckOverlayContent(
    darkTheme: Boolean,
    overlayContext: Context,
    onBubbleBoundsChanged: ((left: Float, top: Float, right: Float, bottom: Float, visible: Boolean) -> Unit)? = null,
) {
    val lifecycleOwner = LocalLifecycleOwner.current
    val configVersion by FeedbackDuck.configVersion.collectAsStateWithLifecycle()
    val sdkState by FeedbackDuck.state.collectAsStateWithLifecycle()
    val isCapturing by FeedbackDuck.isCapturing.collectAsStateWithLifecycle()
    val captureSignal by FeedbackDuck.captureSignal.collectAsStateWithLifecycle()

    val density = LocalDensity.current
    val imeVisible = WindowInsets.ime.getBottom(density) > 0
    val config = remember(configVersion) { FeedbackDuck.currentConfig() }
    val shouldShowBubble = config != null && sdkState.bubbleEnabled && !sdkState.isPresented &&
        !sdkState.isRecordingScreen && !imeVisible
    val shouldDetectShake = config != null && sdkState.shakeEnabled && !sdkState.isPresented

    SideEffect {
        FeedbackDuck.hostDarkTheme = darkTheme
        if (!isCapturing) {
            FeedbackDuck.setHostBubbleVisible(shouldShowBubble)
        }
        if (!shouldShowBubble || isCapturing) {
            onBubbleBoundsChanged?.invoke(0f, 0f, 0f, 0f, false)
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            FeedbackDuck.setHostBubbleVisible(false)
            onBubbleBoundsChanged?.invoke(0f, 0f, 0f, 0f, false)
        }
    }

    LaunchedEffect(captureSignal, isCapturing) {
        val signal = captureSignal ?: return@LaunchedEffect
        if (!isCapturing) return@LaunchedEffect
        withFrameNanos { }
        withFrameNanos { }
        signal.complete(Unit)
    }

    DisposableEffect(lifecycleOwner, shouldDetectShake, overlayContext) {
        if (!shouldDetectShake) {
            onDispose { }
        } else {
            val sensorManager = overlayContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            val detector = FeedbackDuckShakeDetector(
                sensorManager = sensorManager,
                onShake = {
                    if (FeedbackDuck.currentConfig() != null && !FeedbackDuck.state.value.isPresented) {
                        FeedbackDuck.present(overlayContext, FeedbackDuckOpenTrigger.Shake)
                    }
                },
            )
            val observer = LifecycleEventObserver { _, event ->
                when (event) {
                    Lifecycle.Event.ON_RESUME -> detector.start()
                    Lifecycle.Event.ON_PAUSE -> detector.stop()
                    else -> Unit
                }
            }
            lifecycleOwner.lifecycle.addObserver(observer)
            if (lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                detector.start()
            }
            onDispose {
                lifecycleOwner.lifecycle.removeObserver(observer)
                detector.stop()
            }
        }
    }

    if (config != null && shouldShowBubble && !isCapturing) {
        FeedbackBubbleOverlay(
            config = config,
            darkTheme = darkTheme,
            onClick = {
                if (FeedbackDuck.currentConfig() != null) {
                    FeedbackDuck.present(overlayContext, FeedbackDuckOpenTrigger.Bubble)
                }
            },
            onRecordScreen = {
                FeedbackDuck.startScreenRecordingFromBubble(overlayContext)
            },
            onBubbleBoundsChanged = { left, top, right, bottom ->
                onBubbleBoundsChanged?.invoke(left, top, right, bottom, true)
            },
        )
    }
}

@Suppress("LongMethod")
@Composable
private fun FeedbackBubbleOverlay(
    config: FeedbackDuckConfig,
    darkTheme: Boolean,
    onClick: () -> Unit,
    onRecordScreen: () -> Unit,
    onBubbleBoundsChanged: ((left: Float, top: Float, right: Float, bottom: Float) -> Unit)? = null,
) {
    val density = LocalDensity.current
    val layoutDirection = LocalLayoutDirection.current
    val isRtl = layoutDirection == LayoutDirection.Rtl
    val palette = if (darkTheme) config.theme.dark else config.theme.light
    val prefs = FeedbackDuck.currentPrefs()
    val bubbleLabel = stringResource(R.string.feedback_bubble_label)

    val safeTopPx = WindowInsets.safeDrawing.getTop(density).toFloat()
    val safeBottomPx = WindowInsets.safeDrawing.getBottom(density).toFloat()
    val leftSafePx = WindowInsets.safeDrawing.getLeft(density, layoutDirection).toFloat()
    val rightSafePx = WindowInsets.safeDrawing.getRight(density, layoutDirection).toFloat()
    val startSafePx = if (isRtl) rightSafePx else leftSafePx
    val endSafePx = if (isRtl) leftSafePx else rightSafePx
    val bubbleSizeDp = BubbleMarkMetrics.BUBBLE_DIAMETER_DP.dp
    val bubbleSizePx = with(density) { bubbleSizeDp.toPx() }
    val edgeMarginPx = with(density) { 12.dp.toPx() }
    val bottomInsetPx = with(density) { config.bubbleBottomInset.toPx() }

    // BubbleSnapMath and detectDragGestures use physical left-to-right pixels.
    // Anchor at AbsoluteAlignment.TopLeft with absoluteOffset so RTL does not mirror or invert drags.
    BoxWithConstraints(
        contentAlignment = AbsoluteAlignment.TopLeft,
        modifier = Modifier.fillMaxSize(),
    ) {
        val widthPx = with(density) { maxWidth.toPx() }
        val heightPx = with(density) { maxHeight.toPx() }
        val bounds = BubbleSnapBounds(
            containerWidthPx = widthPx,
            containerHeightPx = heightPx,
            bubbleSizePx = bubbleSizePx,
            edgeMarginPx = edgeMarginPx,
            topSafePx = safeTopPx,
            bottomSafePx = safeBottomPx,
            bottomInsetPx = bottomInsetPx,
            isRtl = isRtl,
            startSafePx = startSafePx,
            endSafePx = endSafePx,
        )

        var savedPosition by remember(prefs) {
            mutableStateOf(prefs?.bubblePosition() ?: BubblePosition())
        }
        var isDragging by remember { mutableStateOf(false) }
        var dragX by remember { mutableFloatStateOf(0f) }
        var dragY by remember { mutableFloatStateOf(0f) }

        val onOpenForm = onClick
        val canRecordFromBubble = config.effectiveFields.video == FeedbackDuckVideoMode.Optional
        val longPressMoveThresholdPx = with(density) {
            ScreenVideoEntryRules.MOVE_CANCEL_DP.dp.toPx()
        }
        val recordLabel = stringResource(R.string.feedback_video_bubble_action)
        val view = LocalView.current
        var pressActive by remember { mutableStateOf(false) }
        var pressMoved by remember { mutableStateOf(false) }
        var longPressFired by remember { mutableStateOf(false) }

        LaunchedEffect(pressActive, pressMoved, canRecordFromBubble) {
            if (!pressActive || pressMoved || !canRecordFromBubble) return@LaunchedEffect
            withFrameNanos { }
            delay(ScreenVideoEntryRules.LONG_PRESS_MS)
            if (pressActive && !pressMoved) {
                longPressFired = true
                pressActive = false
                view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                onRecordScreen()
            }
        }

        val resolvedOffset = BubbleSnapMath.resolveOffset(savedPosition, bounds)
        val displayX = if (isDragging) dragX else resolvedOffset.first
        val displayY = if (isDragging) dragY else resolvedOffset.second

        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .absoluteOffset { IntOffset(displayX.roundToInt(), displayY.roundToInt()) }
                .size(bubbleSizeDp)
                .onGloballyPositioned { coordinates ->
                    val rect = coordinates.boundsInRoot()
                    onBubbleBoundsChanged?.invoke(rect.left, rect.top, rect.right, rect.bottom)
                }
                .clip(CircleShape)
                .background(palette.accent, CircleShape)
                .border(1.dp, palette.line, CircleShape)
                .semantics {
                    testTag = "feedback.bubble"
                    contentDescription = bubbleLabel
                    role = Role.Button
                    onClick(label = bubbleLabel) {
                        onOpenForm()
                        true
                    }
                    if (canRecordFromBubble) {
                        customActions = listOf(
                            CustomAccessibilityAction(recordLabel) {
                                onRecordScreen()
                                true
                            },
                        )
                    }
                }
                .pointerInput(bounds, longPressMoveThresholdPx, canRecordFromBubble) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val startX = down.position.x
                        val startY = down.position.y
                        pressActive = true
                        pressMoved = false
                        longPressFired = false
                        while (true) {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                            val distance = ScreenVideoEntryRules.distancePx(
                                startX = startX,
                                startY = startY,
                                x = change.position.x,
                                y = change.position.y,
                            )
                            if (!change.pressed) {
                                val isTap = !longPressFired &&
                                    !ScreenVideoEntryRules.shouldCancelLongPress(
                                        distance,
                                        longPressMoveThresholdPx,
                                    )
                                pressActive = false
                                if (isTap) onOpenForm()
                                break
                            }
                            if (ScreenVideoEntryRules.shouldCancelLongPress(distance, longPressMoveThresholdPx)) {
                                // A move of 6 dp or more keeps the drag and cancels the long-press.
                                pressMoved = true
                                pressActive = false
                            }
                        }
                        pressActive = false
                    }
                }
                .pointerInput(bounds) {
                    detectDragGestures(
                        onDragStart = {
                            val current = BubbleSnapMath.resolveOffset(savedPosition, bounds)
                            dragX = current.first
                            dragY = current.second
                            isDragging = true
                        },
                        onDragEnd = {
                            val snapped = BubbleSnapMath.snapOnRelease(dragX, dragY, bounds)
                            savedPosition = snapped.position
                            prefs?.setBubblePosition(snapped.position)
                            isDragging = false
                        },
                        onDragCancel = {
                            val snapped = BubbleSnapMath.snapOnRelease(dragX, dragY, bounds)
                            savedPosition = snapped.position
                            prefs?.setBubblePosition(snapped.position)
                            isDragging = false
                        },
                        onDrag = { change, dragAmount ->
                            change.consume()
                            val clamped = BubbleSnapMath.clampDragOffset(
                                xPx = dragX + dragAmount.x,
                                yPx = dragY + dragAmount.y,
                                bounds = bounds,
                            )
                            dragX = clamped.first
                            dragY = clamped.second
                        },
                    )
                }
        ) {
            FeedbackBubbleMarkContent(tint = palette.onAccent)
        }
    }
}

@Composable
internal fun FeedbackBubbleMarkContent(
    tint: Color,
    modifier: Modifier = Modifier,
) {
    Image(
        imageVector = FeedbackDuckMarkVector,
        contentDescription = null,
        colorFilter = ColorFilter.tint(tint),
        modifier = modifier
            .size(BubbleMarkMetrics.MARK_BOX_SIZE_DP.dp)
            .absoluteOffset(
                x = BubbleMarkMetrics.MARK_OFFSET_X_DP.dp,
                y = BubbleMarkMetrics.MARK_OFFSET_Y_DP.dp,
            ),
    )
}
