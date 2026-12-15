package com.eslamx.feedbackduck

import android.app.Activity
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.Window
import android.view.WindowManager
import androidx.core.graphics.createBitmap
import androidx.lifecycle.Lifecycle
import java.io.File
import java.lang.ref.WeakReference
import java.util.WeakHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** How the form was asked to open. Only a user action plays the open quack. */
internal enum class FeedbackDuckOpenTrigger {
    Bubble,
    Shake,
    Programmatic,
    ;

    val playsOpenSound: Boolean
        get() = this == Bubble || this == Shake
}

internal fun interface CaptureFrameWaiter {
    fun waitForBubbleHidden(signal: CompletableDeferred<Unit>, onReady: () -> Unit)
}

/** Public entrypoint for the Feedback Duck Android SDK. */
object FeedbackDuck {
    private const val TAG = "FeedbackDuck"

    private val _state = MutableStateFlow(FeedbackDuckState())
    val state: StateFlow<FeedbackDuckState> = _state.asStateFlow()

    private val _isCapturing = MutableStateFlow(false)
    internal val isCapturing: StateFlow<Boolean> = _isCapturing.asStateFlow()

    private val _captureSignal = MutableStateFlow<CompletableDeferred<Unit>?>(null)
    internal val captureSignal: StateFlow<CompletableDeferred<Unit>?> = _captureSignal.asStateFlow()

    private val _configVersion = MutableStateFlow(0L)
    internal val configVersion: StateFlow<Long> = _configVersion.asStateFlow()

    private val lock = Any()
    private val draftMutex = Mutex()
    private val inFlightMutex = Mutex()
    private val inFlightIds = mutableSetOf<String>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isPresenting = AtomicBoolean(false)
    private val presentationGeneration = AtomicLong(0L)
    private val hostBubbleVisible = AtomicBoolean(false)
    private val openSoundPending = AtomicBoolean(false)

    private val defaultPixelCopyRequester = object : SurfacePixelCopyRequester {
        override fun requestWindow(
            window: Window,
            destBitmap: Bitmap,
            handler: Handler,
            onResult: (Int) -> Unit,
        ) {
            PixelCopy.request(window, destBitmap, { copyResult -> onResult(copyResult) }, handler)
        }

        override fun requestSurface(
            surfaceView: SurfaceView,
            destBitmap: Bitmap,
            handler: Handler,
            onResult: (Int) -> Unit,
        ) {
            PixelCopy.request(surfaceView, destBitmap, { copyResult -> onResult(copyResult) }, handler)
        }
    }

    private val defaultFrameWaiter = CaptureFrameWaiter { signal, onReady ->
        signal.invokeOnCompletion { cause ->
            if (cause == null) {
                runOnMain { onReady() }
            }
        }
    }

    @Volatile
    internal var pixelCopyRequester: SurfacePixelCopyRequester = defaultPixelCopyRequester

    @Volatile
    internal var surfaceLayerProvider: SurfaceLayerProvider = DefaultSurfaceLayerProvider

    @Volatile
    internal var captureFrameWaiter: CaptureFrameWaiter = defaultFrameWaiter

    @Volatile
    internal var nanoClock: () -> Long = SystemClock::elapsedRealtimeNanos

    @Volatile
    private var runtime: Runtime? = null

    @Volatile
    private var registeredApp: WeakReference<Application>? = null

    @Volatile
    private var resumedHostActivity: WeakReference<Activity>? = null

    /** The last host activity, kept while the SDK form covers it (screen video capture). */
    @Volatile
    private var lastHostActivity: WeakReference<Activity>? = null

    @Volatile
    private var activeVideoSession: ScreenVideoSession? = null

    @Volatile
    private var formActivity: WeakReference<Activity>? = null

    private val activityStates = WeakHashMap<Activity, Lifecycle.State>()

    @Volatile
    internal var hostDarkTheme: Boolean? = null

    @Volatile
    private var activeFormModel: FeedbackDuckFormModel? = null

    @Volatile
    private var activeLaunchToken: Long = NO_LAUNCH_TOKEN

    @Volatile
    private var startedLaunchToken: Long = NO_LAUNCH_TOKEN

    private var launchWatchdogRunnable: Runnable? = null

    private val activityLifecycleCallbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
            if (activity !is FeedbackDuckActivity) {
                activityStates[activity] = Lifecycle.State.CREATED
            }
        }

        override fun onActivityStarted(activity: Activity) {
            if (activity !is FeedbackDuckActivity) {
                activityStates[activity] = Lifecycle.State.STARTED
                FeedbackDuckOverlayManager.onActivityLifecycleStateChanged(activity, Lifecycle.State.STARTED)
            }
        }

        override fun onActivityResumed(activity: Activity) {
            if (activity !is FeedbackDuckActivity) {
                resumedHostActivity = WeakReference(activity)
                lastHostActivity = WeakReference(activity)
                activityStates[activity] = Lifecycle.State.RESUMED
                FeedbackDuckOverlayManager.onActivityLifecycleStateChanged(activity, Lifecycle.State.RESUMED)
            }
        }

        override fun onActivityPaused(activity: Activity) {
            if (resumedHostActivity?.get() === activity) {
                resumedHostActivity = null
            }
            if (activity !is FeedbackDuckActivity) {
                activityStates[activity] = Lifecycle.State.STARTED
                FeedbackDuckOverlayManager.onActivityLifecycleStateChanged(activity, Lifecycle.State.STARTED)
            }
        }

        override fun onActivityStopped(activity: Activity) {
            if (activity !is FeedbackDuckActivity) {
                activityStates[activity] = Lifecycle.State.CREATED
                FeedbackDuckOverlayManager.onActivityLifecycleStateChanged(activity, Lifecycle.State.CREATED)
                // The host left the screen. Keep the clip so far (decision 6).
                activeVideoSession?.onInterruption(ScreenVideoStopReason.Background)
            }
        }

        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit

        override fun onActivityDestroyed(activity: Activity) {
            if (resumedHostActivity?.get() === activity) {
                resumedHostActivity = null
            }
            if (lastHostActivity?.get() === activity) {
                activeVideoSession?.onInterruption(ScreenVideoStopReason.HostDestroyed)
                lastHostActivity = null
            }
            activityStates.remove(activity)
            if (activity !is FeedbackDuckActivity) {
                FeedbackDuckOverlayManager.onActivityLifecycleStateChanged(activity, Lifecycle.State.DESTROYED)
            }
        }
    }

    private class Runtime(
        val config: FeedbackDuckConfig,
        val prefs: FeedbackDuckPrefs,
        val draftStore: FeedbackDuckDraftStore,
        val client: FeedbackDuckClient,
        val diagnostics: FeedbackDuckDiagnostics,
        val strings: FeedbackDuckStrings,
        val types: List<FeedbackDuckTypeOption>,
        val soundPlayer: FeedbackDuckSoundPlaying,
        val scope: CoroutineScope,
        val defaultDispatcher: CoroutineDispatcher,
        val sendExecutor: FeedbackSendExecutor,
        val appContext: Context,
        val hostDeclaresRecordAudio: Boolean,
        /** Firebase Test Lab (Play pre-launch report). Every entry point stays off. */
        val isTestLabDevice: Boolean,
    ) {
        var launchJob: Job? = null

        @Volatile
        var capturedScreenshot: Bitmap? = null
    }

    /** Configure the SDK once at app launch (for example in `Application.onCreate`). */
    fun configure(context: Context, config: FeedbackDuckConfig) {
        configureInternal(
            context = context,
            config = config,
            transport = UrlConnectionTransport(),
            ioDispatcher = Dispatchers.IO,
        )
    }

    internal fun configureInternal(
        context: Context,
        config: FeedbackDuckConfig,
        transport: FeedbackTransport,
        ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
        defaultDispatcher: CoroutineDispatcher = Dispatchers.Default,
        soundPlayer: FeedbackDuckSoundPlaying? = null,
    ): Job {
        if (!isValidEndpoint(config.endpoint)) {
            Log.e(TAG, "FeedbackDuckConfig.endpoint must be an https URL with a host.")
            disableForInvalidConfig()
            return Job().apply { complete() }
        }
        val appContext = context.applicationContext ?: context
        ensureActivityCallbacksRegistered(appContext as? Application)
        val isBetaBuild = (appContext.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val isTestLabDevice = isFirebaseTestLabDevice(appContext)
        if (isTestLabDevice) {
            Log.i(TAG, "Firebase Test Lab device: feedback entry points are off.")
        }
        val prefs = FeedbackDuckPrefs.from(appContext)
        val draftStore = FeedbackDuckDraftStore(File(appContext.noBackupFilesDir, DRAFT_DIR_NAME))
        val client = FeedbackDuckClient(
            transport = transport,
            isPublicRepo = config.isPublic,
            endpoint = config.endpoint,
        )
        val diagnostics = FeedbackDuckDiagnostics(appContext)
        val strings = FeedbackDuckStrings(appContext, config.appName, config.strings)
        val types = config.resolvedTypes
        if (config.types.isEmpty()) {
            FeedbackDuckTypeOption.logEmptyFallbackOnce()
        }
        val soundPlayer = soundPlayer ?: FeedbackDuckSoundPlayer(appContext)
        // Never crash the host app from SDK work (API.md 8.5). Expected IO errors are handled
        // where they happen. This handler only ends an unexpected failure quietly.
        val swallow = CoroutineExceptionHandler { _, _ -> }
        val scope = CoroutineScope(SupervisorJob() + ioDispatcher + swallow)
        val sendExecutor = FeedbackSendExecutor(
            draftStore = draftStore,
            client = client,
            draftMutex = draftMutex,
            inFlightMutex = inFlightMutex,
            inFlightIds = inFlightIds,
            onDraftStateChanged = { hasDraft ->
                _state.update { it.copy(hasWaitingDraft = hasDraft) }
            },
            onInFlightStarted = { reportId ->
                activeFormModel?.onExternalSendStarted(reportId)
            },
            onInFlightFinished = {
                activeFormModel?.onExternalSendFinished()
            },
        )
        val nextRuntime = Runtime(
            config = config,
            prefs = prefs,
            draftStore = draftStore,
            client = client,
            diagnostics = diagnostics,
            strings = strings,
            types = types,
            soundPlayer = soundPlayer,
            scope = scope,
            defaultDispatcher = defaultDispatcher,
            sendExecutor = sendExecutor,
            appContext = appContext,
            hostDeclaresRecordAudio = appDeclaresRecordAudio(appContext),
            isTestLabDevice = isTestLabDevice,
        )

        synchronized(lock) {
            cancelLaunchWatchdogLocked()
            presentationGeneration.incrementAndGet()
            activeLaunchToken = NO_LAUNCH_TOKEN
            startedLaunchToken = NO_LAUNCH_TOKEN
            runtime?.launchJob?.cancel()
            runtime?.scope?.cancel()
            runtime?.soundPlayer?.release()
            activeFormModel?.markClosed()
            activeFormModel = null
            recycleAndClearCapturedScreenshotLocked(runtime)
            runtime = nextRuntime
            // A form model bound to the cancelled scope can no longer send.
            isPresenting.set(false)
            openSoundPending.set(false)
            _captureSignal.value?.cancel()
            _captureSignal.value = null
            _isCapturing.value = false
        }

        _state.value = FeedbackDuckState(
            bubbleEnabled = !isTestLabDevice &&
                resolveTriggerEnabled(config.bubble, isBetaBuild, prefs.bubbleUserChoice()),
            shakeEnabled = !isTestLabDevice &&
                resolveTriggerEnabled(config.shake, isBetaBuild, prefs.shakeUserChoice()),
            hasWaitingDraft = false,
            isPresented = false,
        )
        _configVersion.update { it + 1 }

        val job = scope.launch {
            runLaunchAutoRetry(nextRuntime)
        }
        nextRuntime.launchJob = job
        return job
    }

    private fun disableForInvalidConfig() {
        synchronized(lock) {
            cancelLaunchWatchdogLocked()
            activeLaunchToken = NO_LAUNCH_TOKEN
            startedLaunchToken = NO_LAUNCH_TOKEN
            runtime?.launchJob?.cancel()
            runtime?.scope?.cancel()
            runtime?.soundPlayer?.release()
            runtime?.capturedScreenshot = null
            runtime = null
        }
        activeFormModel?.markClosed()
        activeFormModel = null
        isPresenting.set(false)
        openSoundPending.set(false)
        _captureSignal.value?.cancel()
        _captureSignal.value = null
        _isCapturing.value = false
        _state.update {
            it.copy(
                bubbleEnabled = false,
                shakeEnabled = false,
                isPresented = false,
                hasWaitingDraft = false,
            )
        }
        _configVersion.update { it + 1 }
    }

    /**
     * Install the floating feedback bubble and lifecycle-aware shake detector directly on
     * [activity] without requiring a Compose host root. Safe to call from any thread and safe to
     * call more than once.
     */
    fun attachOverlay(activity: Activity) {
        runOnMain {
            // The activity can finish between the call and this main-thread turn.
            if (activity.isFinishing || activity.isDestroyed) return@runOnMain
            ensureActivityCallbacksRegistered(activity.application)
            val trackedState = when {
                resumedHostActivity?.get() === activity -> Lifecycle.State.RESUMED
                else -> activityStates[activity] ?: Lifecycle.State.INITIALIZED
            }
            FeedbackDuckOverlayManager.attach(activity, trackedState)
        }
    }

    /**
     * Remove the overlay bubble and shake detector installed on [activity]. Safe to call from any
     * thread.
     */
    fun detachOverlay(activity: Activity) {
        runOnMain {
            FeedbackDuckOverlayManager.detach(activity)
        }
    }

    private fun ensureActivityCallbacksRegistered(application: Application?) {
        if (application == null) return
        synchronized(lock) {
            if (registeredApp?.get() !== application) {
                registeredApp = WeakReference(application)
                application.registerActivityLifecycleCallbacks(activityLifecycleCallbacks)
            }
        }
    }

    /** Open the full-screen feedback flow. A programmatic open does not play the quack. */
    fun present(context: Context) {
        present(context, FeedbackDuckOpenTrigger.Programmatic)
    }

    @Suppress("ReturnCount")
    internal fun present(context: Context, trigger: FeedbackDuckOpenTrigger) {
        val currentRuntime = runtime
        if (currentRuntime == null) {
            if (trigger == FeedbackDuckOpenTrigger.Programmatic) {
                val isDebuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
                if (isDebuggable) {
                    check(false) { "FeedbackDuck.configure() must be called before FeedbackDuck.present()" }
                }
            } else {
                Log.w(TAG, "FeedbackDuck.present() ignored because SDK is not configured.")
            }
            return
        }
        if (currentRuntime.isTestLabDevice) return
        if (_state.value.isPresented || !isPresenting.compareAndSet(false, true)) return
        openSoundPending.set(trigger.playsOpenSound)
        val launchToken: Long
        synchronized(lock) {
            if (_state.value.isPresented || runtime !== currentRuntime) {
                isPresenting.set(false)
                openSoundPending.set(false)
                return
            }
            launchToken = presentationGeneration.incrementAndGet()
            activeLaunchToken = launchToken
            startedLaunchToken = NO_LAUNCH_TOKEN
            cancelLaunchWatchdogLocked()
        }

        val captureTarget = resolveCaptureActivity(context, currentRuntime)
        if (captureTarget == null) {
            currentRuntime.capturedScreenshot = null
            launchFeedbackActivity(context, currentRuntime, launchToken)
            return
        }

        val bubbleSignal = if (hostBubbleVisible.get()) CompletableDeferred<Unit>() else null
        _captureSignal.value = bubbleSignal
        _isCapturing.value = true
        val runCapture = {
            if (runtime !== currentRuntime || _state.value.isPresented || activeLaunchToken != launchToken) {
                bubbleSignal?.cancel()
                if (activeLaunchToken == launchToken) {
                    _captureSignal.value = null
                    _isCapturing.value = false
                    clearPresentationAttempt(launchToken, currentRuntime)
                }
            } else {
                captureThenPresent(
                    launchContext = context,
                    targetRuntime = currentRuntime,
                    hostActivity = captureTarget,
                    bubbleSignal = bubbleSignal,
                    launchToken = launchToken,
                )
            }
        }
        runOnMain(runCapture)
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun launchFeedbackActivity(
        context: Context,
        targetRuntime: Runtime,
        launchToken: Long,
    ) {
        val intent = Intent(context, FeedbackDuckActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            if (context !is Activity) {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            putExtra(EXTRA_LAUNCH_TOKEN, launchToken)
        }
        scheduleLaunchWatchdog(targetRuntime, launchToken)
        try {
            context.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            clearPresentationAttempt(launchToken, targetRuntime)
        } catch (_: SecurityException) {
            clearPresentationAttempt(launchToken, targetRuntime)
        }
    }

    private fun scheduleLaunchWatchdog(
        targetRuntime: Runtime,
        launchToken: Long,
    ) {
        synchronized(lock) {
            cancelLaunchWatchdogLocked()
            val watchdog = Runnable {
                synchronized(lock) {
                    if (
                        runtime === targetRuntime &&
                        activeLaunchToken == launchToken &&
                        startedLaunchToken != launchToken &&
                        !_state.value.isPresented
                    ) {
                        launchWatchdogRunnable = null
                        activeLaunchToken = NO_LAUNCH_TOKEN
                        startedLaunchToken = NO_LAUNCH_TOKEN
                        isPresenting.set(false)
                        recycleAndClearCapturedScreenshotLocked(targetRuntime)
                    }
                }
            }
            launchWatchdogRunnable = watchdog
            mainHandler.postDelayed(watchdog, LAUNCH_WATCHDOG_MS)
        }
    }

    private fun cancelLaunchWatchdogLocked() {
        launchWatchdogRunnable?.let { mainHandler.removeCallbacks(it) }
        launchWatchdogRunnable = null
    }

    private fun recycleAndClearCapturedScreenshotLocked(targetRuntime: Runtime?) {
        val target = targetRuntime ?: return
        val bitmap = target.capturedScreenshot
        target.capturedScreenshot = null
        if (bitmap != null && activeFormModel == null && !bitmap.isRecycled) {
            bitmap.recycle()
        }
    }

    private fun clearPresentationAttempt(
        launchToken: Long,
        targetRuntime: Runtime?,
    ) {
        synchronized(lock) {
            if (launchToken != NO_LAUNCH_TOKEN && activeLaunchToken != launchToken) {
                return
            }
            cancelLaunchWatchdogLocked()
            activeLaunchToken = NO_LAUNCH_TOKEN
            startedLaunchToken = NO_LAUNCH_TOKEN
            openSoundPending.set(false)
            isPresenting.set(false)
            recycleAndClearCapturedScreenshotLocked(targetRuntime ?: runtime)
        }
    }

    @Suppress("ReturnCount")
    private fun resolveCaptureActivity(context: Context, targetRuntime: Runtime): Activity? {
        if (targetRuntime.config.effectiveFields.screenshot == FeedbackDuckFieldMode.Off) return null
        val candidate = resumedHostActivity?.get()
            ?: unwrapActivity(context)?.takeIf { it !is FeedbackDuckActivity }
            ?: return null
        if (candidate.isFinishing || candidate.isDestroyed) return null
        val window = candidate.window ?: return null
        if ((window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0) return null
        val decor = window.decorView
        if (decor.width <= 0 || decor.height <= 0 || !decor.isAttachedToWindow) return null
        return candidate
    }

    private fun unwrapActivity(context: Context): Activity? {
        var current: Context? = context
        while (current is ContextWrapper) {
            if (current is Activity) return current
            current = current.baseContext
        }
        return current as? Activity
    }

    @Suppress("LongMethod")
    private fun captureThenPresent(
        launchContext: Context,
        targetRuntime: Runtime,
        hostActivity: Activity,
        bubbleSignal: CompletableDeferred<Unit>?,
        launchToken: Long,
    ) {
        val startNanos = nanoClock()
        val captureLock = Any()
        val launchCompleted = AtomicBoolean(false)
        val pixelCopyStarted = AtomicBoolean(false)
        val captureAborted = AtomicBoolean(false)
        val hardCapExpired = AtomicBoolean(false)
        lateinit var launchTimeoutRunnable: Runnable
        lateinit var hardCapRunnable: Runnable

        fun isOverLaunchBudget(): Boolean = (nanoClock() - startNanos) > CAPTURE_BUDGET_NANOS

        fun isOverHardCap(): Boolean =
            hardCapExpired.get() || (nanoClock() - startNanos) > CAPTURE_HARD_CAP_NANOS

        fun clearCapturingIndicators() {
            bubbleSignal?.cancel()
            synchronized(lock) {
                // NO_LAUNCH_TOKEN: the form closed while a late copy ran. Show the bubble again.
                if (activeLaunchToken == launchToken || activeLaunchToken == NO_LAUNCH_TOKEN) {
                    _captureSignal.value = null
                    _isCapturing.value = false
                }
            }
        }

        fun launchForm(initialBitmap: Bitmap?): Boolean {
            val shouldLaunch: Boolean
            synchronized(lock) {
                shouldLaunch = runtime === targetRuntime &&
                    !_state.value.isPresented &&
                    activeLaunchToken == launchToken
                if (shouldLaunch) {
                    targetRuntime.capturedScreenshot = initialBitmap
                }
            }
            if (shouldLaunch) {
                launchFeedbackActivity(launchContext, targetRuntime, launchToken)
                return true
            }
            if (initialBitmap != null && !initialBitmap.isRecycled) {
                initialBitmap.recycle()
            }
            if (activeLaunchToken == launchToken) {
                clearPresentationAttempt(launchToken, targetRuntime)
            }
            return false
        }

        fun hasExistingCaptureLocked(): Boolean {
            if (targetRuntime.capturedScreenshot != null) return true
            val model = activeFormModel ?: return false
            return !model.canAcceptLateCapture()
        }

        fun isLateCaptureDead(): Boolean = synchronized(lock) {
            captureAborted.get() ||
                isOverHardCap() ||
                runtime !== targetRuntime ||
                activeLaunchToken != launchToken ||
                (launchCompleted.get() && hasExistingCaptureLocked())
        }

        @Suppress("ReturnCount")
        fun deliverCapture(bitmap: Bitmap?): Boolean {
            clearCapturingIndicators()
            if (bitmap == null) {
                val wonLaunch = synchronized(captureLock) {
                    val won = launchCompleted.compareAndSet(false, true)
                    if (won) {
                        captureAborted.set(true)
                    }
                    won
                }
                mainHandler.removeCallbacks(hardCapRunnable)
                if (wonLaunch) {
                    mainHandler.removeCallbacks(launchTimeoutRunnable)
                    clearCapturingIndicators()
                    launchForm(initialBitmap = null)
                }
                return false
            }

            if (isOverHardCap() || captureAborted.get()) {
                val wonFallbackLaunch = synchronized(captureLock) {
                    launchCompleted.compareAndSet(false, true)
                }
                mainHandler.removeCallbacks(hardCapRunnable)
                if (wonFallbackLaunch) {
                    mainHandler.removeCallbacks(launchTimeoutRunnable)
                    clearCapturingIndicators()
                    launchForm(initialBitmap = null)
                }
                return false
            }

            val wonLaunch = synchronized(captureLock) {
                launchCompleted.compareAndSet(false, true)
            }
            if (wonLaunch) {
                mainHandler.removeCallbacks(launchTimeoutRunnable)
                mainHandler.removeCallbacks(hardCapRunnable)
                clearCapturingIndicators()
                return launchForm(initialBitmap = bitmap)
            }

            mainHandler.removeCallbacks(hardCapRunnable)
            return synchronized(lock) {
                if (
                    isOverHardCap() ||
                    captureAborted.get() ||
                    runtime !== targetRuntime ||
                    activeLaunchToken != launchToken ||
                    targetRuntime.capturedScreenshot != null
                ) {
                    false
                } else {
                    val formModel = activeFormModel
                    if (formModel != null) {
                        val accepted = formModel.attachLateCapture(bitmap)
                        if (accepted) {
                            targetRuntime.capturedScreenshot = bitmap
                        }
                        accepted
                    } else {
                        targetRuntime.capturedScreenshot = bitmap
                        true
                    }
                }
            }
        }

        launchTimeoutRunnable = Runnable {
            val shouldAbortUnstarted: Boolean
            synchronized(captureLock) {
                if (!launchCompleted.compareAndSet(false, true)) return@Runnable
                shouldAbortUnstarted = !pixelCopyStarted.get()
                if (shouldAbortUnstarted) {
                    captureAborted.set(true)
                }
            }
            if (shouldAbortUnstarted) {
                mainHandler.removeCallbacks(hardCapRunnable)
                clearCapturingIndicators()
            }
            // A started PixelCopy keeps the bubble hidden until it delivers or the hard cap ends it (9.12.2).
            launchForm(initialBitmap = null)
        }

        hardCapRunnable = Runnable {
            hardCapExpired.set(true)
            captureAborted.set(true)
            clearCapturingIndicators()
        }

        mainHandler.postDelayed(launchTimeoutRunnable, CAPTURE_BUDGET_MS)
        mainHandler.postDelayed(hardCapRunnable, CAPTURE_HARD_CAP_MS)

        val startPixelCopy = {
            val shouldProceed = synchronized(captureLock) {
                !captureAborted.get() && !launchCompleted.get()
            }
            if (shouldProceed && runtime === targetRuntime && activeLaunchToken == launchToken) {
                if (isOverLaunchBudget()) {
                    deliverCapture(null)
                } else {
                    requestWindowPixelCopy(
                        hostActivity = hostActivity,
                        targetRuntime = targetRuntime,
                        canStartPixelCopy = { rawBitmap ->
                            synchronized(captureLock) {
                                val allowed = !captureAborted.get() &&
                                    !launchCompleted.get() &&
                                    !isOverLaunchBudget() &&
                                    runtime === targetRuntime &&
                                    activeLaunchToken == launchToken
                                if (allowed) {
                                    pixelCopyStarted.set(true)
                                } else if (!rawBitmap.isRecycled) {
                                    rawBitmap.recycle()
                                }
                                allowed
                            }
                        },
                        isLaunchCompleted = { launchCompleted.get() },
                        isCaptureDead = ::isLateCaptureDead,
                        onHardCapDisposed = {
                            mainHandler.removeCallbacks(hardCapRunnable)
                            clearCapturingIndicators()
                        },
                        onFinished = ::deliverCapture,
                    )
                }
            }
        }

        if (bubbleSignal == null) {
            startPixelCopy()
        } else {
            captureFrameWaiter.waitForBubbleHidden(bubbleSignal) {
                startPixelCopy()
            }
        }
    }

    @Suppress("LongParameterList", "TooGenericExceptionCaught", "ReturnCount")
    private fun requestWindowPixelCopy(
        hostActivity: Activity,
        targetRuntime: Runtime,
        canStartPixelCopy: (Bitmap) -> Boolean,
        isLaunchCompleted: () -> Boolean,
        isCaptureDead: () -> Boolean,
        onHardCapDisposed: () -> Unit,
        onFinished: (Bitmap?) -> Boolean,
    ) {
        val window = hostActivity.window
        val decor = window?.decorView
        if (
            hostActivity.isFinishing ||
            hostActivity.isDestroyed ||
            window == null ||
            decor == null ||
            (window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0 ||
            decor.width <= 0 ||
            decor.height <= 0
        ) {
            onFinished(null)
            return
        }

        val (destWidth, destHeight) = ScreenshotBitmapCodec.scaledSize(
            width = decor.width,
            height = decor.height,
            maxLongSide = FeedbackLimits.CAPTURE_MAX_LONG_SIDE,
        )
        val rawBitmap = try {
            createBitmap(destWidth, destHeight)
        } catch (_: IllegalArgumentException) {
            onFinished(null)
            return
        }

        if (!canStartPixelCopy(rawBitmap)) {
            onFinished(null)
            return
        }

        try {
            FeedbackDuckSurfaceCompositor.capture(
                window = window,
                decorView = decor,
                dest = rawBitmap,
                handler = mainHandler,
                requester = pixelCopyRequester,
                layerProvider = surfaceLayerProvider,
                buffers = null,
                isCancelled = isCaptureDead,
            ) { copyResult ->
                if (copyResult != PixelCopy.SUCCESS || isCaptureDead()) {
                    if (!rawBitmap.isRecycled) {
                        rawBitmap.recycle()
                    }
                    if (!isLaunchCompleted()) {
                        runOnMain { onFinished(null) }
                    } else {
                        onHardCapDisposed()
                    }
                    return@capture
                }
                val handedOff = AtomicBoolean(false)
                val scaledRef = AtomicReference<Bitmap?>(null)
                val cleanupLock = Any()
                fun recycleBitmapsIfNotHandedOff() {
                    synchronized(cleanupLock) {
                        if (handedOff.get()) return
                        if (!rawBitmap.isRecycled) {
                            rawBitmap.recycle()
                        }
                        val scaled = scaledRef.get()
                        if (scaled != null && scaled !== rawBitmap && !scaled.isRecycled) {
                            scaled.recycle()
                        }
                    }
                }
                val scaleJob = targetRuntime.scope.launch(targetRuntime.defaultDispatcher) {
                    try {
                        if (isCaptureDead()) {
                            if (!isLaunchCompleted()) {
                                mainHandler.post { onFinished(null) }
                            } else {
                                onHardCapDisposed()
                            }
                            return@launch
                        }
                        val scaled = ScreenshotBitmapCodec.scaleToMaxLongSide(
                            source = rawBitmap,
                            maxLongSide = FeedbackLimits.CAPTURE_MAX_LONG_SIDE,
                        )
                        scaledRef.set(scaled)
                        if (scaled !== rawBitmap && !rawBitmap.isRecycled) {
                            rawBitmap.recycle()
                        }
                        if (isCaptureDead()) {
                            if (!isLaunchCompleted()) {
                                mainHandler.post { onFinished(null) }
                            } else {
                                onHardCapDisposed()
                            }
                            return@launch
                        }
                        val posted = synchronized(cleanupLock) {
                            if (!handedOff.compareAndSet(false, true)) {
                                false
                            } else {
                                val queued = mainHandler.post {
                                    if (!onFinished(scaled) && !scaled.isRecycled) {
                                        scaled.recycle()
                                    }
                                }
                                if (!queued) {
                                    handedOff.set(false)
                                }
                                queued
                            }
                        }
                        if (!posted) {
                            recycleBitmapsIfNotHandedOff()
                        }
                    } finally {
                        recycleBitmapsIfNotHandedOff()
                    }
                }
                scaleJob.invokeOnCompletion { cause ->
                    if (cause != null) {
                        recycleBitmapsIfNotHandedOff()
                    }
                }
            }
        } catch (_: IllegalArgumentException) {
            if (!rawBitmap.isRecycled) {
                rawBitmap.recycle()
            }
            onFinished(null)
        } catch (_: SecurityException) {
            if (!rawBitmap.isRecycled) {
                rawBitmap.recycle()
            }
            onFinished(null)
        }
    }

    /** Persist and apply the user preference for the floating feedback button. */
    fun setBubbleEnabled(enabled: Boolean) {
        val currentRuntime = runtime ?: return
        if (currentRuntime.config.bubble == FeedbackDuckTrigger.Off || currentRuntime.isTestLabDevice) {
            _state.update { it.copy(bubbleEnabled = false) }
            return
        }
        currentRuntime.prefs.setBubbleUserChoice(enabled)
        _state.update { it.copy(bubbleEnabled = enabled) }
    }

    /** Persist and apply the user preference for shake-to-feedback. */
    fun setShakeEnabled(enabled: Boolean) {
        val currentRuntime = runtime ?: return
        if (currentRuntime.config.shake == FeedbackDuckTrigger.Off || currentRuntime.isTestLabDevice) {
            _state.update { it.copy(shakeEnabled = false) }
            return
        }
        currentRuntime.prefs.setShakeUserChoice(enabled)
        _state.update { it.copy(shakeEnabled = enabled) }
    }

    internal fun currentConfig(): FeedbackDuckConfig? = runtime?.config

    internal fun currentPrefs(): FeedbackDuckPrefs? = runtime?.prefs

    internal fun currentStrings(): FeedbackDuckStrings? = runtime?.strings

    internal fun setHostBubbleVisible(visible: Boolean) {
        hostBubbleVisible.set(visible)
    }

    internal fun isStaleLaunch(launchToken: Long): Boolean {
        if (launchToken == NO_LAUNCH_TOKEN) return false
        synchronized(lock) {
            return activeLaunchToken != launchToken
        }
    }

    internal fun markPresentationFailed(launchToken: Long = NO_LAUNCH_TOKEN) {
        clearPresentationAttempt(launchToken, runtime)
    }

    internal fun markPresented(
        presented: Boolean,
        launchToken: Long = NO_LAUNCH_TOKEN,
    ) {
        synchronized(lock) {
            if (presented) {
                if (launchToken != NO_LAUNCH_TOKEN && activeLaunchToken != launchToken) {
                    return
                }
                cancelLaunchWatchdogLocked()
                if (launchToken != NO_LAUNCH_TOKEN) {
                    startedLaunchToken = launchToken
                }
                isPresenting.set(false)
                _state.update { it.copy(isPresented = true) }
                // A user trigger plays the quack once, after the activity actually starts.
                if (openSoundPending.compareAndSet(true, false)) {
                    runtime?.let { active -> active.soundPlayer.playOpen(active.config.sounds) }
                }
            } else {
                if (
                    launchToken != NO_LAUNCH_TOKEN &&
                    activeLaunchToken != NO_LAUNCH_TOKEN &&
                    activeLaunchToken != launchToken &&
                    startedLaunchToken != launchToken
                ) {
                    return
                }
                cancelLaunchWatchdogLocked()
                activeLaunchToken = NO_LAUNCH_TOKEN
                startedLaunchToken = NO_LAUNCH_TOKEN
                openSoundPending.set(false)
                isPresenting.set(false)
                _state.update { it.copy(isPresented = false) }
                activeFormModel?.markClosed()
                activeFormModel = null
                activeVideoSession = null
                _state.update { it.copy(isRecordingScreen = false) }
                runtime?.capturedScreenshot = null
            }
        }
    }

    internal fun setCaptureForTesting(bitmap: Bitmap?) {
        runtime?.capturedScreenshot = bitmap
    }

    internal fun currentCaptureForTesting(): Bitmap? = runtime?.capturedScreenshot

    internal fun obtainFormModel(): FeedbackDuckFormModel? {
        synchronized(lock) {
            activeFormModel?.let { return it }
            val created = createFormModel() ?: return null
            activeFormModel = created
            created.refreshWaitingDraft()
            return created
        }
    }

    internal fun createFormModel(): FeedbackDuckFormModel? {
        val currentRuntime = runtime ?: return null
        val initialCapture = if (currentRuntime.config.effectiveFields.screenshot != FeedbackDuckFieldMode.Off) {
            currentRuntime.capturedScreenshot
        } else {
            null
        }
        val voiceEnabled = currentRuntime.config.effectiveFields.voice != FeedbackDuckVoiceMode.Off
        val voiceEngineFactory: ((VoiceRecorderListener) -> VoiceRecordingEngine)? =
            if (voiceEnabled && currentRuntime.hostDeclaresRecordAudio) {
                { listener -> VoiceRecordingEngineFactory.create(currentRuntime.appContext, listener) }
            } else {
                null
            }
        val videoEnabled = currentRuntime.config.effectiveFields.video != FeedbackDuckVideoMode.Off
        val videoSession = if (videoEnabled) {
            AndroidScreenVideoSession(
                context = currentRuntime.appContext,
                hostActivityProvider = { lastHostActivity?.get() ?: resumedHostActivity?.get() },
            ).also { created -> activeVideoSession = created }
        } else {
            null
        }
        return FeedbackDuckFormModel(
            config = currentRuntime.config,
            strings = currentRuntime.strings,
            types = currentRuntime.types,
            draftStore = currentRuntime.draftStore,
            client = currentRuntime.client,
            diagnosticsProvider = currentRuntime.diagnostics::collect,
            scope = currentRuntime.scope,
            defaultDispatcher = currentRuntime.defaultDispatcher,
            draftMutex = draftMutex,
            inFlightMutex = inFlightMutex,
            inFlightIds = inFlightIds,
            onDraftStateChanged = { hasDraft ->
                _state.update { it.copy(hasWaitingDraft = hasDraft) }
            },
            onClearCapture = {
                currentRuntime.capturedScreenshot = null
            },
            onDelivered = {
                currentRuntime.soundPlayer.playSent(currentRuntime.config.sounds)
            },
            hostDeclaresRecordAudio = currentRuntime.hostDeclaresRecordAudio,
            recordAudioPermission = { appHoldsRecordAudio(currentRuntime.appContext) },
            voiceEngineFactory = voiceEngineFactory,
            screenVideoSession = videoSession,
            videoThumbnailLoader = AndroidScreenVideoThumbnails::load,
            videoTrimmer = { clip, trimToLastMillis ->
                AndroidScreenVideoReencoder.reencode(
                    clip = clip,
                    bitrateBps = ScreenVideoRules.REDUCED_BITRATE_BPS,
                    trimToLastMillis = trimToLastMillis,
                )
            },
            onScreenRecordingFinished = {
                present(currentRuntime.appContext, FeedbackDuckOpenTrigger.Bubble)
            },
            onScreenRecordingActive = { recording -> setScreenVideoRecording(recording) },
            initialCapture = initialCapture,
            sendExecutor = currentRuntime.sendExecutor,
        )
    }

    /**
     * Start a screen recording from the bubble (decision 3). No form is open, so the form
     * opens when the clip is ready (decision 4).
     */
    internal fun startScreenRecordingFromBubble(context: Context): Boolean {
        if (_state.value.isPresented) return false
        val currentRuntime = synchronized(lock) { runtime } ?: return false
        if (currentRuntime.isTestLabDevice) return false
        val model = obtainFormModel() ?: return false
        if (!model.uiState.value.canRecordScreen) return false
        val wantsAudio = ScreenVideoEntryRules.wantsMicAudio(
            videoMode = currentRuntime.config.effectiveFields.video,
            videoAudio = currentRuntime.config.effectiveFields.videoAudio,
            isPublicRepo = currentRuntime.config.isPublic,
        ) && currentRuntime.hostDeclaresRecordAudio
        val micGranted = wantsAudio && appHoldsRecordAudio(context)
        return model.beginScreenRecording(
            openFormAfterStop = true,
            micPermissionGranted = micGranted,
            micPermissionDeniedFallback = wantsAudio && !micGranted,
        )
    }

    /** The open form activity. The stop pill anchors to it, above the captured host window. */
    internal fun currentFormActivity(): Activity? = formActivity?.get()

    internal fun registerFormActivity(activity: Activity) {
        formActivity = WeakReference(activity)
    }

    internal fun unregisterFormActivity(activity: Activity) {
        if (formActivity?.get() === activity) {
            formActivity = null
        }
    }

    /** Hide the bubble while a clip records so it never appears in the video. */
    internal fun setScreenVideoRecording(recording: Boolean) {
        _state.update { if (it.isRecordingScreen == recording) it else it.copy(isRecordingScreen = recording) }
    }

    internal fun resetForTesting() {
        synchronized(lock) {
            cancelLaunchWatchdogLocked()
            presentationGeneration.set(0L)
            activeLaunchToken = NO_LAUNCH_TOKEN
            startedLaunchToken = NO_LAUNCH_TOKEN
            runtime?.launchJob?.cancel()
            runtime?.scope?.cancel()
            runtime?.soundPlayer?.release()
            runtime?.capturedScreenshot = null
            runtime = null
        }
        activeFormModel?.markClosed()
        activeFormModel = null
        activeVideoSession = null
        formActivity = null
        hostDarkTheme = null
        resumedHostActivity = null
        activityStates.clear()
        FeedbackDuckOverlayManager.resetForTesting()
        isPresenting.set(false)
        openSoundPending.set(false)
        hostBubbleVisible.set(false)
        _captureSignal.value?.cancel()
        _captureSignal.value = null
        _isCapturing.value = false
        pixelCopyRequester = defaultPixelCopyRequester
        surfaceLayerProvider = DefaultSurfaceLayerProvider
        captureFrameWaiter = defaultFrameWaiter
        nanoClock = SystemClock::elapsedRealtimeNanos
        inFlightIds.clear()
        _state.value = FeedbackDuckState()
    }

    private suspend fun runLaunchAutoRetry(targetRuntime: Runtime) {
        val draftToRetry = draftMutex.withLock {
            when (val loaded = targetRuntime.draftStore.load()) {
                is FeedbackDuckDraftLoad.Found -> {
                    _state.update { it.copy(hasWaitingDraft = true) }
                    loaded.draft.takeIf { it.shouldRetryOnLaunch() }
                }
                FeedbackDuckDraftLoad.Missing -> {
                    _state.update { it.copy(hasWaitingDraft = false) }
                    null
                }
                FeedbackDuckDraftLoad.Unknown -> null
            }
        } ?: return

        targetRuntime.sendExecutor.executeSend(
            report = draftToRetry.report,
            wasInitiallySaved = true,
        )
    }

    internal const val EXTRA_LAUNCH_TOKEN = "com.eslamx.feedbackduck.LAUNCH_TOKEN"
    internal const val NO_LAUNCH_TOKEN = 0L
    private const val DRAFT_DIR_NAME = "feedback-duck"
    private const val CAPTURE_BUDGET_MS = 500L
    private const val CAPTURE_BUDGET_NANOS = CAPTURE_BUDGET_MS * 1_000_000L
    private const val CAPTURE_HARD_CAP_MS = 3000L
    private const val CAPTURE_HARD_CAP_NANOS = CAPTURE_HARD_CAP_MS * 1_000_000L
    private const val LAUNCH_WATCHDOG_MS = 2000L
}
