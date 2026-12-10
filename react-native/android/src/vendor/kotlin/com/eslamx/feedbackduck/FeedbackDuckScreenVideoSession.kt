package com.eslamx.feedbackduck

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.Window
import android.widget.PopupWindow
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.graphics.createBitmap
import androidx.core.graphics.drawable.toDrawable
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.findViewTreeSavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.delay

/**
 * The production screen video session: a sampler on its own thread, the shared surface
 * compositor on the main thread, one H.264 encoder thread, and the stop pill in its own window
 * (decisions 14, 15, and 16).
 *
 * The captured window is the host app window. The SDK bubble hides and the form goes
 * transparent, so neither appears in the clip.
 */
@Suppress("TooManyFunctions", "LargeClass")
internal class AndroidScreenVideoSession(
    private val context: Context,
    private val hostActivityProvider: () -> Activity?,
    private val nanoClock: () -> Long = System::nanoTime,
    private val encoderFactory: ScreenVideoEncoderFactory =
        ScreenVideoEncoderFactory { width, height, bitrate, file, includeAudio ->
            EglH264FrameEncoder(width, height, bitrate, file, includeAudio = includeAudio, nanoClock = nanoClock)
        },
    private val requester: SurfacePixelCopyRequester = DefaultSurfacePixelCopyRequester,
    private val layerProvider: SurfaceLayerProvider = DefaultSurfaceLayerProvider,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    private val reencoder: (VideoClip, Int) -> VideoClip? = { clip, bitrate ->
        AndroidScreenVideoReencoder.reencode(clip, bitrate, trimToLastMillis = null)
    },
) : ScreenVideoSession {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var samplerThread: HandlerThread? = null
    private var samplerHandler: Handler? = null
    private var encoderThread: HandlerThread? = null
    private var encoderHandler: Handler? = null

    @Volatile
    override var isActive: Boolean = false
        private set

    @Volatile
    private var released: Boolean = false

    @Volatile
    private var listener: ScreenVideoSessionListener? = null

    private val finishLock = Any()
    private var finished: Boolean = false

    @Volatile
    private var cancelRequested: Boolean = false
    private val stopLatch = ScreenVideoStopLatch()

    private var encoder: ScreenVideoFrameEncoder? = null
    private var outputFile: File? = null
    private var frameBuffers: SessionFrameBuffers? = null
    private var ptsTracker = ScreenVideoPtsTracker()
    private var scheduler = ScreenVideoFrameScheduler()
    private var startedAtMillis: Long = 0L
    private var lastElapsedMillis: Long = 0L
    private var sourceWidth: Int = 0
    private var sourceHeight: Int = 0
    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var pill: ScreenVideoPillWindow? = null
    private var receiverRegistered: Boolean = false
    private var callbacksRegistered: Boolean = false

    private val screenOffReceiver = object : BroadcastReceiver() {
        override fun onReceive(receiverContext: Context?, intent: Intent?) {
            if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                onInterruption(ScreenVideoStopReason.ScreenOff)
            }
        }
    }

    private val configurationCallbacks = object : ComponentCallbacks {
        override fun onConfigurationChanged(newConfig: Configuration) {
            onInterruption(ScreenVideoStopReason.ConfigurationChange)
        }

        override fun onLowMemory() = Unit
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!isActive) return
            val elapsed = clock() - startedAtMillis
            if (elapsed - lastElapsedMillis >= ScreenVideoRules.ELAPSED_TICK_MS) {
                lastElapsedMillis = elapsed
                mainHandler.post {
                    if (isActive) listener?.onScreenVideoElapsed(elapsed)
                }
            }
            if (ScreenVideoRules.shouldAutoStop(elapsed)) {
                requestStop(ScreenVideoStopReason.Auto)
            }
            if (isActive && scheduler.tryBeginFrame()) {
                mainHandler.post(::captureFrame)
            }
            if (isActive) samplerHandler?.postDelayed(this, ScreenVideoRules.FRAME_INTERVAL_MS)
        }
    }

    @Suppress("ReturnCount")
    override fun start(listener: ScreenVideoSessionListener, includeAudio: Boolean): Boolean {
        if (isActive || released) return false
        val host = hostActivityProvider() ?: return false
        if (host.isFinishing || host.isDestroyed) return false
        val decor = host.window?.decorView ?: return false
        if (decor.width <= 0 || decor.height <= 0) return false

        cleanupAbandonedTempFiles()
        if (!ensureThreads()) return false
        val (width, height) = ScreenVideoRules.targetSize(decor.width, decor.height)
        if (width <= 0 || height <= 0) return false
        val output = newTempFile()
        val newEncoder = encoderFactory.create(width, height, ScreenVideoRules.TARGET_BITRATE_BPS, output, includeAudio)
        if (!startEncoder(newEncoder, output)) {
            return false
        }

        this.listener = listener
        encoder = newEncoder
        outputFile = output
        sourceWidth = decor.width
        sourceHeight = decor.height
        frameWidth = width
        frameHeight = height
        startedAtMillis = clock()
        lastElapsedMillis = 0L
        finished = false
        cancelRequested = false
        stopLatch.reset()
        scheduler = ScreenVideoFrameScheduler()
        frameBuffers = SessionFrameBuffers()
        ptsTracker = ScreenVideoPtsTracker().also { it.start(nanoClock()) }
        isActive = true

        registerInterruptions()
        showPill(host)
        samplerHandler?.post(tick)
        listener.onScreenVideoStarted()
        return true
    }

    override fun stop(reason: ScreenVideoStopReason) {
        requestStop(reason)
    }

    override fun cancel() {
        if (!isActive) return
        // Honor a stop-and-keep reason that already won the latch (decisions 5 and 6).
        val latched = stopLatch.request(ScreenVideoStopReason.User) ?: return
        cancelRequested = true
        finishAndDeliver(keep = false, reason = latched)
    }

    override fun onInterruption(reason: ScreenVideoStopReason) {
        requestStop(reason)
    }

    override fun detachListener() {
        listener = null
        if (isActive) {
            cancel()
        }
        val handler = encoderHandler
        if (isActive && handler != null) {
            handler.post { quitThreads() }
        } else {
            quitThreads()
        }
    }

    /** Stop and keep the clip so far. The first reason wins. */
    fun requestStop(reason: ScreenVideoStopReason) {
        if (!isActive) return
        val latched = stopLatch.request(reason) ?: return
        finishAndDeliver(keep = true, reason = latched)
    }

    private fun ensureThreads(): Boolean {
        if (samplerHandler != null && encoderHandler != null) return true
        return runCatching {
            val sampler = HandlerThread("feedback-duck-video-sampler").apply { start() }
            val encoderLoop = HandlerThread("feedback-duck-video-encoder").apply { start() }
            samplerThread = sampler
            samplerHandler = Handler(sampler.looper)
            encoderThread = encoderLoop
            encoderHandler = Handler(encoderLoop.looper)
            true
        }.getOrDefault(false)
    }

    private fun startEncoder(encoder: ScreenVideoFrameEncoder, output: File): Boolean {
        val latch = CountDownLatch(1)
        val lock = Any()
        var started = false
        var abandoned = false
        val handler = encoderHandler ?: run {
            output.delete()
            return false
        }
        handler.post {
            val shouldStart = synchronized(lock) { !abandoned }
            val ok = if (shouldStart) {
                runCatching { encoder.start() }.getOrDefault(false)
            } else {
                false
            }
            val cleanupHere = synchronized(lock) {
                started = ok && !abandoned
                !started
            }
            if (cleanupHere) {
                runCatching { encoder.release() }
                output.delete()
            }
            latch.countDown()
        }
        val completed = latch.await(ENCODER_START_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        return synchronized(lock) {
            if (!completed) {
                abandoned = true
                false
            } else {
                started
            }
        }
    }

    private fun captureFrame() {
        if (!isActive) {
            scheduler.finishFrame(success = false)
            return
        }
        val host = hostActivityProvider()
        val window = host?.window
        val decor = window?.decorView
        if (host == null || host.isFinishing || host.isDestroyed || window == null || decor == null) {
            scheduler.finishFrame(success = false)
            requestStop(ScreenVideoStopReason.Background)
            return
        }
        if (decor.width != sourceWidth || decor.height != sourceHeight || decor.width <= 0) {
            // Rotation changes the window frame. Stop and keep (decision 6).
            scheduler.finishFrame(success = false)
            requestStop(ScreenVideoStopReason.ConfigurationChange)
            return
        }
        val activeBuffers = frameBuffers
        if (activeBuffers == null || activeBuffers.releaseRequested) {
            scheduler.finishFrame(success = false)
            return
        }
        val target = activeBuffers.destBitmap ?: runCatching {
            createBitmap(frameWidth, frameHeight)
        }.getOrNull()
        if (target == null) {
            scheduler.finishFrame(success = false)
            requestStop(ScreenVideoStopReason.CaptureFailed)
            return
        }
        activeBuffers.destBitmap = target
        activeBuffers.copyInFlight = true
        FeedbackDuckSurfaceCompositor.capture(
            window = window,
            decorView = decor,
            dest = target,
            handler = mainHandler,
            requester = requester,
            layerProvider = layerProvider,
            buffers = activeBuffers.surfaceBuffers,
            isCancelled = { !isActive },
            onBuffersIdle = { activeBuffers.onBuffersIdle() },
        ) { code ->
            if (!isActive) {
                scheduler.finishFrame(success = false)
                return@capture
            }
            if (code != PixelCopy.SUCCESS) {
                // A dropped copy never fails the recording by itself. Three in a row do.
                if (scheduler.finishFrame(success = false)) {
                    requestStop(ScreenVideoStopReason.CaptureFailed)
                }
                return@capture
            }
            val ptsNanos = ptsTracker.next(nanoClock())
            encoderHandler?.post {
                val activeEncoder = encoder
                val encoded = activeEncoder != null && isActive &&
                    runCatching { activeEncoder.encodeFrame(target, ptsNanos) }.getOrDefault(false)
                if (scheduler.finishFrame(success = encoded)) {
                    mainHandler.post { requestStop(ScreenVideoStopReason.CaptureFailed) }
                }
            }
        }
    }

    private fun finishAndDeliver(keep: Boolean, reason: ScreenVideoStopReason) {
        synchronized(finishLock) {
            if (finished) return
            finished = true
        }
        isActive = false
        val durationMs = ScreenVideoRules.clampedDurationMillis(clock() - startedAtMillis)
        samplerHandler?.removeCallbacks(tick)
        mainHandler.post {
            dismissPill()
            if (keep && !cancelRequested) {
                listener?.onScreenVideoFinalizing()
            }
        }
        unregisterInterruptions()

        val file = outputFile
        val activeEncoder = encoder
        encoder = null
        val handler = encoderHandler
        if (handler == null) {
            mainHandler.post { deliver(keep, reason, durationMs, file, encoded = false, hasAudio = false) }
            return
        }
        handler.post {
            var encoded = false
            var hasAudio = false
            try {
                encoded = activeEncoder?.finish() == true
                hasAudio = activeEncoder?.hasAudioTrack == true
            } finally {
                runCatching { activeEncoder?.release() }
            }
            val guarded = if (keep && encoded && file != null) {
                applySizeGuard(file, durationMs, hasAudio)
            } else {
                Triple(file, durationMs, hasAudio)
            }
            mainHandler.post { deliver(keep, reason, guarded.second, guarded.first, encoded, guarded.third) }
        }
    }

    private fun deliver(
        keep: Boolean,
        reason: ScreenVideoStopReason,
        durationMs: Long,
        file: File?,
        encoded: Boolean,
        hasAudio: Boolean,
    ) {
        releaseFrameBuffers()
        outputFile = null
        val sink = listener
        if (!keep || cancelRequested) {
            file?.delete()
            sink?.onScreenVideoDiscarded(reason)
            return
        }
        if (!encoded || file == null || !file.exists() || file.length() <= 0L) {
            file?.delete()
            sink?.onScreenVideoFailed(FeedbackProblem.VIDEO_INVALID)
            return
        }
        sink?.onScreenVideoStopped(
            ScreenVideoResult(file = file, durationMs = durationMs, sizeBytes = file.length(), hasAudio = hasAudio),
            reason,
        )
    }

    /** One re-encode at 700 kbps when the clip is over 4 MiB (decision 19). */
    private fun applySizeGuard(file: File, durationMs: Long, hasAudio: Boolean): Triple<File, Long, Boolean> {
        val action = ScreenVideoRules.sizeGuardAction(file.length(), reencoded = false, trimmed = false)
        if (action != ScreenVideoSizeAction.Reencode) return Triple(file, durationMs, hasAudio)
        val clip = VideoClip(
            file = file,
            durationMs = durationMs.coerceAtLeast(1L),
            sizeBytes = file.length(),
            hasAudio = hasAudio,
        )
        val smaller = runCatching { reencoder(clip, ScreenVideoRules.REDUCED_BITRATE_BPS) }.getOrNull()
        if (smaller == null || smaller.sizeBytes <= 0L || smaller.sizeBytes >= file.length()) {
            smaller?.file?.takeIf { it != file }?.delete()
            return Triple(file, durationMs, hasAudio)
        }
        if (smaller.file != file) file.delete()
        return Triple(smaller.file, smaller.durationMs.coerceAtLeast(1L), smaller.hasAudio)
    }

    private fun releaseFrameBuffers() {
        frameBuffers?.requestRelease()
        frameBuffers = null
    }

    private fun quitThreads() {
        released = true
        samplerThread?.quitSafely()
        samplerThread = null
        samplerHandler = null
        encoderThread?.quitSafely()
        encoderThread = null
        encoderHandler = null
    }

    private fun registerInterruptions() {
        if (!receiverRegistered) {
            runCatching {
                ContextCompat.registerReceiver(
                    context,
                    screenOffReceiver,
                    IntentFilter(Intent.ACTION_SCREEN_OFF),
                    ContextCompat.RECEIVER_NOT_EXPORTED,
                )
                receiverRegistered = true
            }
        }
        if (!callbacksRegistered) {
            runCatching {
                context.registerComponentCallbacks(configurationCallbacks)
                callbacksRegistered = true
            }
        }
    }

    private fun unregisterInterruptions() {
        if (receiverRegistered) {
            runCatching { context.unregisterReceiver(screenOffReceiver) }
            receiverRegistered = false
        }
        if (callbacksRegistered) {
            runCatching { context.unregisterComponentCallbacks(configurationCallbacks) }
            callbacksRegistered = false
        }
    }

    private fun showPill(host: Activity) {
        val anchor = FeedbackDuck.currentFormActivity() ?: host
        val config = FeedbackDuck.currentConfig()
        val strings = FeedbackDuck.currentStrings()
        val stopLabel = strings?.get("feedback.video.stop")
            ?: host.getString(R.string.feedback_video_stop)
        val recordingLabel = strings?.get("feedback.video.recording")
            ?: host.getString(R.string.feedback_video_recording)
        val micActiveLabel = strings?.get("feedback.video.mic_active")
            ?: host.getString(R.string.feedback_video_mic_active)
        pill = ScreenVideoPillWindow(
            activity = anchor,
            darkTheme = FeedbackDuck.hostDarkTheme ?: false,
            theme = config?.theme ?: FeedbackDuckTheme.Default,
            startedAtMillis = startedAtMillis,
            clock = clock,
            stopLabel = stopLabel,
            recordingLabel = recordingLabel,
            isMicActive = { encoder?.isAudioActive == true },
            micActiveLabel = micActiveLabel,
            onStop = { requestStop(ScreenVideoStopReason.User) },
        ).also { window -> runCatching { window.show() } }
    }

    private fun dismissPill() {
        pill?.let { runCatching { it.dismiss() } }
        pill = null
    }

    private fun newTempFile(): File {
        val directory = context.cacheDir ?: context.filesDir
        return File(directory, "$TEMP_PREFIX${UUID.randomUUID()}$TEMP_SUFFIX")
    }

    /** Abandoned temp clips never reach a draft. Clean them when a recording starts (decision 10). */
    private fun cleanupAbandonedTempFiles() {
        val directory = context.cacheDir ?: return
        val cutoff = System.currentTimeMillis() - ABANDONED_TEMP_MS
        directory.listFiles()?.forEach { file ->
            if (file.isFile &&
                file.name.startsWith(TEMP_PREFIX) &&
                file.name.endsWith(TEMP_SUFFIX) &&
                file.lastModified() < cutoff
            ) {
                runCatching { file.delete() }
            }
        }
    }

    private companion object {
        const val TEMP_PREFIX = "feedback-duck-video-"
        const val TEMP_SUFFIX = ".mp4"
        const val ABANDONED_TEMP_MS = 60_000L
        const val ENCODER_START_TIMEOUT_MS = 2_000L
    }
}

/** Keeps the first stop reason. A user stop and the 30 s auto-stop can race. */
internal class ScreenVideoStopLatch {
    private val lock = Any()
    private var reason: ScreenVideoStopReason = ScreenVideoStopReason.User
    private var latched: Boolean = false

    fun reset() {
        synchronized(lock) {
            reason = ScreenVideoStopReason.User
            latched = false
        }
    }

    /** Take the stop reason, or null when another caller already took it. */
    fun request(candidate: ScreenVideoStopReason): ScreenVideoStopReason? = synchronized(lock) {
        if (latched) return null
        latched = true
        reason = candidate
        candidate
    }
}

/**
 * The production copy requester over `PixelCopy`. The callback runs on the given handler.
 * https://developer.android.com/reference/android/view/PixelCopy
 */
internal object DefaultSurfacePixelCopyRequester : SurfacePixelCopyRequester {
    override fun requestWindow(
        window: Window,
        destBitmap: Bitmap,
        handler: Handler,
        onResult: (Int) -> Unit,
    ) {
        PixelCopy.request(window, destBitmap, { code -> onResult(code) }, handler)
    }

    override fun requestSurface(
        surfaceView: SurfaceView,
        destBitmap: Bitmap,
        handler: Handler,
        onResult: (Int) -> Unit,
    ) {
        PixelCopy.request(surfaceView, destBitmap, { code -> onResult(code) }, handler)
    }
}

/**
 * The stop pill. It lives in its own `PopupWindow`, so the window copy that the sampler takes
 * never includes it (decision 16).
 */
internal class ScreenVideoPillWindow(
    private val activity: Activity,
    private val darkTheme: Boolean,
    private val theme: FeedbackDuckTheme,
    private val startedAtMillis: Long,
    private val clock: () -> Long,
    private val stopLabel: String,
    private val recordingLabel: String,
    private val isMicActive: () -> Boolean = { false },
    private val micActiveLabel: String = "",
    private val onStop: () -> Unit,
) {
    private var popup: PopupWindow? = null
    private var popupRoot: View? = null
    private var owners: OverlayActivityOwners? = null

    fun show() {
        val decor = activity.window?.decorView ?: return
        val owner = OverlayActivityOwners().apply { moveToState(Lifecycle.State.RESUMED) }
        owners = owner
        val palette = if (darkTheme) theme.dark else theme.light
        val view = ComposeView(activity).apply {
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnDetachedFromWindow)
            setViewTreeLifecycleOwner(owner)
            setViewTreeSavedStateRegistryOwner(owner)
            setContent {
                ScreenVideoPill(
                    palette = palette,
                    theme = theme,
                    startedAtMillis = startedAtMillis,
                    clock = clock,
                    stopLabel = stopLabel,
                    recordingLabel = recordingLabel,
                    isMicActive = isMicActive,
                    micActiveLabel = micActiveLabel,
                    onStop = onStop,
                )
            }
        }
        val window = PopupWindow(
            view,
            android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
            android.view.ViewGroup.LayoutParams.WRAP_CONTENT,
            false,
        ).apply {
            isFocusable = false
            isTouchable = true
            isOutsideTouchable = false
            setBackgroundDrawable(android.graphics.Color.TRANSPARENT.toDrawable())
            elevation = 12f * activity.resources.displayMetrics.density
        }
        val margin = (48f * activity.resources.displayMetrics.density).toInt()
        window.showAtLocation(
            decor,
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            0,
            margin,
        )
        // Compose resolves the window recomposer from the popup root, not from the ComposeView.
        // The root must carry the owners before the first traversal attaches the content.
        val root = view.rootView
        root.setViewTreeLifecycleOwner(owner)
        root.setViewTreeSavedStateRegistryOwner(owner)
        popupRoot = root
        popup = window
    }

    fun dismiss() {
        popup?.let {
            runCatching { it.dismiss() }
        }
        popup = null
        val root = popupRoot
        val currentOwners = owners
        if (root != null && currentOwners != null) {
            if (root.findViewTreeLifecycleOwner() === currentOwners) {
                root.setViewTreeLifecycleOwner(null)
            }
            if (root.findViewTreeSavedStateRegistryOwner() === currentOwners) {
                root.setViewTreeSavedStateRegistryOwner(null)
            }
        }
        popupRoot = null
        currentOwners?.moveToState(Lifecycle.State.DESTROYED)
        owners = null
    }

    internal fun composeViewForTesting(): ComposeView? = popup?.contentView as? ComposeView

    internal fun ownersForTesting(): OverlayActivityOwners? = owners
}

@Suppress("LongParameterList")
@Composable
private fun ScreenVideoPill(
    palette: FeedbackDuckPalette,
    theme: FeedbackDuckTheme,
    startedAtMillis: Long,
    clock: () -> Long,
    stopLabel: String,
    recordingLabel: String,
    isMicActive: () -> Boolean,
    micActiveLabel: String,
    onStop: () -> Unit,
) {
    var elapsedMs by remember { mutableLongStateOf(0L) }
    var micActive by remember { mutableStateOf(isMicActive()) }
    LaunchedEffect(startedAtMillis) {
        while (true) {
            elapsedMs = clock() - startedAtMillis
            micActive = isMicActive()
            delay(ScreenVideoRules.ELAPSED_TICK_MS)
        }
    }
    val shape = RoundedCornerShape(28.dp)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .background(palette.surface, shape)
            .border(1.dp, palette.line, shape)
            .padding(horizontal = 14.dp, vertical = 6.dp)
            .testTag("feedback.video.pill")
            .semantics { contentDescription = recordingLabel },
    ) {
        Canvas(modifier = Modifier.size(10.dp)) {
            drawCircle(color = palette.danger)
        }
        BasicText(
            text = ScreenVideoRules.formatDuration(elapsedMs),
            style = TextStyle(
                fontFamily = theme.bodyFont,
                fontWeight = FontWeight.SemiBold,
                fontSize = 15.sp,
                color = palette.ink,
            ),
            modifier = Modifier.testTag("feedback.video.pill.timer"),
        )
        if (micActive) {
            MicPillIndicator(
                tint = palette.danger,
                contentDescriptionText = micActiveLabel,
            )
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                .testTag("feedback.video.pill.stop")
                .semantics { contentDescription = stopLabel }
                .clickable(role = Role.Button, onClick = onStop),
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(40.dp)
                    .background(palette.danger, CircleShape),
            ) {
                Canvas(modifier = Modifier.size(14.dp)) {
                    drawRoundRect(
                        color = palette.onAccent,
                        cornerRadius = androidx.compose.ui.geometry.CornerRadius(3.dp.toPx(), 3.dp.toPx()),
                    )
                }
            }
        }
    }
}

@Composable
private fun MicPillIndicator(
    tint: Color,
    contentDescriptionText: String,
) {
    Canvas(
        modifier = Modifier
            .size(16.dp)
            .testTag("feedback.video.pill.mic")
            .semantics { contentDescription = contentDescriptionText },
    ) {
        val w = size.width
        val h = size.height
        val stroke = androidx.compose.ui.graphics.drawscope.Stroke(
            width = 1.6.dp.toPx(),
            cap = androidx.compose.ui.graphics.StrokeCap.Round,
        )
        drawRoundRect(
            color = tint,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.34f, h * 0.12f),
            size = androidx.compose.ui.geometry.Size(w * 0.32f, h * 0.48f),
            cornerRadius = androidx.compose.ui.geometry.CornerRadius(w * 0.16f, w * 0.16f),
        )
        drawArc(
            color = tint,
            startAngle = 0f,
            sweepAngle = 180f,
            useCenter = false,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.20f, h * 0.34f),
            size = androidx.compose.ui.geometry.Size(w * 0.60f, h * 0.38f),
            style = stroke,
        )
        drawLine(
            color = tint,
            start = androidx.compose.ui.geometry.Offset(w * 0.50f, h * 0.72f),
            end = androidx.compose.ui.geometry.Offset(w * 0.50f, h * 0.90f),
            strokeWidth = 1.6.dp.toPx(),
            cap = androidx.compose.ui.graphics.StrokeCap.Round,
        )
    }
}

/**
 * Owns one recording session's frame buffers on the main thread. Recycling waits until every
 * in-flight PixelCopy callback has returned so Android never writes into a recycled Bitmap.
 */
private class SessionFrameBuffers {
    val surfaceBuffers = SurfaceCaptureBuffers()
    var destBitmap: Bitmap? = null
    var copyInFlight: Boolean = false
    var releaseRequested: Boolean = false

    fun onBuffersIdle() {
        copyInFlight = false
        if (releaseRequested) {
            releaseNow()
        }
    }

    fun requestRelease() {
        releaseRequested = true
        if (!copyInFlight) {
            releaseNow()
        }
    }

    private fun releaseNow() {
        surfaceBuffers.release()
        destBitmap?.let { if (!it.isRecycled) it.recycle() }
        destBitmap = null
    }
}

