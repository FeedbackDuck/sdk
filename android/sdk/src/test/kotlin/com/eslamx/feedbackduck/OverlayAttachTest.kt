package com.eslamx.feedbackduck

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.hardware.Sensor
import android.hardware.SensorManager
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.savedstate.findViewTreeSavedStateRegistryOwner
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.SensorEventBuilder
import org.robolectric.shadows.ShadowSensor

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class OverlayAttachTest {
    private lateinit var context: Context

    private class PlainFlutterStyleActivity : Activity(), LifecycleOwner {
        private val registry = LifecycleRegistry(this)

        override val lifecycle: Lifecycle
            get() = registry

        override fun onCreate(savedInstanceState: Bundle?) {
            super.onCreate(savedInstanceState)
            registry.currentState = Lifecycle.State.CREATED
        }

        override fun onStart() {
            super.onStart()
            registry.currentState = Lifecycle.State.STARTED
        }

        override fun onResume() {
            super.onResume()
            registry.currentState = Lifecycle.State.RESUMED
        }

        override fun onPause() {
            registry.currentState = Lifecycle.State.STARTED
            super.onPause()
        }

        override fun onStop() {
            registry.currentState = Lifecycle.State.CREATED
            super.onStop()
        }

        override fun onDestroy() {
            registry.currentState = Lifecycle.State.DESTROYED
            super.onDestroy()
        }
    }

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        File(context.noBackupFilesDir, "feedback-duck").deleteRecursively()
        FeedbackDuck.resetForTesting()
    }

    @After
    fun tearDown() {
        FeedbackDuck.resetForTesting()
    }

    @Test
    fun attachOverlayOnPlainAndLifecycleActivityInstallsFallbackOwnersAndIsIdempotent() {
        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.On,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }

        val controller = Robolectric.buildActivity(PlainFlutterStyleActivity::class.java).setup()
        val activity = controller.get()

        FeedbackDuck.attachOverlay(activity)
        val firstContainer = FeedbackDuckOverlayManager.containerForTesting(activity)
        val firstCompose = FeedbackDuckOverlayManager.composeViewForTesting(activity)
        val owners = FeedbackDuckOverlayManager.ownersForTesting(activity)

        assertNotNull(firstContainer)
        assertNotNull(firstCompose)
        assertNotNull(owners)
        assertNotNull(firstCompose!!.findViewTreeLifecycleOwner())
        assertNotNull(firstCompose.findViewTreeSavedStateRegistryOwner())
        assertEquals(Lifecycle.State.RESUMED, owners!!.lifecycle.currentState)
        assertTrue(firstContainer!!.isAttachedToWindow)

        // Calling attach twice is a no-op.
        FeedbackDuck.attachOverlay(activity)
        assertSame(firstContainer, FeedbackDuckOverlayManager.containerForTesting(activity))
        assertSame(firstCompose, FeedbackDuckOverlayManager.composeViewForTesting(activity))

        // Activity pause/destroy updates synthetic lifecycle and detaches cleanly.
        controller.pause()
        assertEquals(Lifecycle.State.STARTED, owners.lifecycle.currentState)
        controller.destroy()
        assertEquals(Lifecycle.State.DESTROYED, owners.lifecycle.currentState)
        assertFalse(FeedbackDuckOverlayManager.isAttached(activity))
    }

    @Test
    fun attachOverlayOnComponentActivityUsesExistingOwnersAndDetachRemovesView() {
        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.On,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }

        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()

        FeedbackDuck.attachOverlay(activity)
        val container = FeedbackDuckOverlayManager.containerForTesting(activity)
        val compose = FeedbackDuckOverlayManager.composeViewForTesting(activity)
        assertNotNull(container)
        assertNotNull(compose)
        assertNull(FeedbackDuckOverlayManager.ownersForTesting(activity))
        assertSame(activity, compose!!.findViewTreeLifecycleOwner())
        assertSame(activity, compose.findViewTreeSavedStateRegistryOwner())

        val parent = container!!.parent as ViewGroup
        assertTrue(parent.indexOfChild(container) >= 0)

        FeedbackDuck.detachOverlay(activity)
        assertFalse(FeedbackDuckOverlayManager.isAttached(activity))
        assertNull(container.parent)

        // Calling detach twice is a safe no-op.
        FeedbackDuck.detachOverlay(activity)
        assertFalse(FeedbackDuckOverlayManager.isAttached(activity))
    }

    @Test
    fun attachOverlayOnBareActivityWorksAndTouchesOutsideBubblePassThrough() {
        val controller = Robolectric.buildActivity(Activity::class.java).setup()
        val activity = controller.get()

        FeedbackDuck.attachOverlay(activity)
        val container = FeedbackDuckOverlayManager.containerForTesting(activity)!!
        val owners = FeedbackDuckOverlayManager.ownersForTesting(activity)!!
        assertNotNull(owners)

        container.updateBubbleBounds(left = 300f, top = 400f, right = 400f, bottom = 500f, visible = true)
        assertFalse(container.isPointInBubbleForTesting(50f, 50f))
        assertTrue(container.isPointInBubbleForTesting(350f, 450f))

        val outsideDown = MotionEvent.obtain(0L, 0L, MotionEvent.ACTION_DOWN, 50f, 50f, 0)
        assertFalse(container.dispatchTouchEvent(outsideDown))
        outsideDown.recycle()

        val outsideMove = MotionEvent.obtain(0L, 16L, MotionEvent.ACTION_MOVE, 350f, 450f, 0)
        assertFalse(container.dispatchTouchEvent(outsideMove))
        outsideMove.recycle()

        // Hidden bubble clears hit target.
        container.updateBubbleBounds(0f, 0f, 0f, 0f, visible = false)
        assertFalse(container.isPointInBubbleForTesting(350f, 450f))
        val hiddenDown = MotionEvent.obtain(0L, 20L, MotionEvent.ACTION_DOWN, 350f, 450f, 0)
        assertFalse(container.dispatchTouchEvent(hiddenDown))
        hiddenDown.recycle()

        FeedbackDuck.detachOverlay(activity)
    }

    @Test
    fun overlayGatingRespectsBubbleEnableAndHidesDuringScreenshotCapture() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "demo-android",
                appName = "Demo",
                bubble = FeedbackDuckTrigger.On,
                shake = FeedbackDuckTrigger.On,
            ),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val decor = activity.window.decorView
        decor.measure(
            View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.EXACTLY),
        )
        decor.layout(0, 0, 400, 800)

        var pixelCopyCalls = 0
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            pixelCopyCalls += 1
            destBitmap.eraseColor(Color.WHITE)
            onResult(PixelCopy.SUCCESS)
        }

        FeedbackDuck.attachOverlay(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
        FeedbackDuck.setBubbleEnabled(false)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        FeedbackDuck.setBubbleEnabled(true)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuck.state.value.bubbleEnabled)

        // When bubble is visible, present() sets isCapturing=true and waits for the overlay's
        // two hidden frames before PixelCopy runs.
        FeedbackDuck.setHostBubbleVisible(true)
        FeedbackDuck.present(activity)
        assertTrue(FeedbackDuck.isCapturing.value)
        assertEquals(0, pixelCopyCalls)

        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertFalse(FeedbackDuck.isCapturing.value)
        assertEquals(1, pixelCopyCalls)
        val shot: Bitmap? = FeedbackDuck.currentCaptureForTesting()
        assertNotNull(shot)
    }

    @Test
    fun triggerOffDisablesBubbleAndShakeInAttachedOverlay() {
        val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val accelerometer = ShadowSensor.newInstance(Sensor.TYPE_ACCELEROMETER)
        Shadows.shadowOf(sensorManager).addSensor(accelerometer)

        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.Off,
                    shake = FeedbackDuckTrigger.Off,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }

        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        FeedbackDuck.attachOverlay(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        val container = FeedbackDuckOverlayManager.containerForTesting(activity)!!
        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)
        assertFalse(container.isPointInBubbleForTesting(350f, 450f))

        // Setters remain no-ops for .off triggers.
        FeedbackDuck.setBubbleEnabled(true)
        FeedbackDuck.setShakeEnabled(true)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)

        sendTwoShakePeaks(sensorManager, accelerometer)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertNull(Shadows.shadowOf(context as Application).nextStartedActivity)
        assertFalse(FeedbackDuck.state.value.isPresented)
    }

    @Test
    fun invalidReconfigureAfterAttachDisablesShakeAndDoesNotCrash() {
        context.applicationInfo.flags = context.applicationInfo.flags or ApplicationInfo.FLAG_DEBUGGABLE
        val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val accelerometer = ShadowSensor.newInstance(Sensor.TYPE_ACCELEROMETER)
        Shadows.shadowOf(sensorManager).addSensor(accelerometer)

        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.On,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }

        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        FeedbackDuck.attachOverlay(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuck.state.value.bubbleEnabled)
        assertTrue(FeedbackDuck.state.value.shakeEnabled)

        // Reconfigure with an invalid endpoint after attach.
        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = "http://invalid.example.com",
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.On,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertNull(FeedbackDuck.currentConfig())
        assertFalse(FeedbackDuck.state.value.bubbleEnabled)
        assertFalse(FeedbackDuck.state.value.shakeEnabled)

        sendTwoShakePeaks(sensorManager, accelerometer)
        FeedbackDuck.present(activity, FeedbackDuckOpenTrigger.Shake)
        FeedbackDuck.present(activity, FeedbackDuckOpenTrigger.Bubble)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertNull(Shadows.shadowOf(context as Application).nextStartedActivity)
        assertFalse(FeedbackDuck.state.value.isPresented)
    }

    @Test
    fun attachAndDetachFromBackgroundThreadRunOnMainSafely() {
        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.On,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }

        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()

        val attachLatch = CountDownLatch(1)
        Thread {
            FeedbackDuck.attachOverlay(activity)
            attachLatch.countDown()
        }.start()
        assertTrue(attachLatch.await(2, TimeUnit.SECONDS))
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuckOverlayManager.isAttached(activity))

        val detachLatch = CountDownLatch(1)
        Thread {
            FeedbackDuck.detachOverlay(activity)
            detachLatch.countDown()
        }.start()
        assertTrue(detachLatch.await(2, TimeUnit.SECONDS))
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertFalse(FeedbackDuckOverlayManager.isAttached(activity))
    }

    private fun sendTwoShakePeaks(sensorManager: SensorManager, accelerometer: Sensor) {
        val highG = 3.0f * SensorManager.GRAVITY_EARTH
        val shadowSensorManager = Shadows.shadowOf(sensorManager)
        val first = SensorEventBuilder.newBuilder()
            .setSensor(accelerometer)
            .setValues(floatArrayOf(highG, 0f, 0f))
            .build()
        shadowSensorManager.sendSensorEventToListeners(first)
        SystemClock.sleep(120)
        val second = SensorEventBuilder.newBuilder()
            .setSensor(accelerometer)
            .setValues(floatArrayOf(highG, 0f, 0f))
            .build()
        shadowSensorManager.sendSensorEventToListeners(second)
    }
}
