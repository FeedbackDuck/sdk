package com.eslamx.feedbackduck

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.Region
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.GraphicsMode

/**
 * Compositor tests. Robolectric never creates a valid SurfaceView surface, so the walk, the math,
 * and the composition run against plain bitmaps and fakes.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FeedbackDuckSurfaceCompositorTest {
    private lateinit var context: Context
    private val handler = Handler(Looper.getMainLooper())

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
    fun windowOnlyCaptureKeepsTheWindowContentAndRecyclesItsCopy() {
        var copiedBitmap: Bitmap? = null
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                copiedBitmap = destBitmap
                destBitmap.eraseColor(Color.GREEN)
                onResult(PixelCopy.SUCCESS)
            },
        )
        val decor = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = decor.window,
            decorView = decor.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider { emptyList() },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.SUCCESS, result)
        assertEquals(1, requester.windowCopyCount)
        assertEquals(0, requester.surfaceCopyCount)
        assertEquals(Color.GREEN, dest.getPixel(0, 0))
        assertEquals(Color.GREEN, dest.getPixel(399, 799))
        assertTrue("Window copy bitmap must be recycled", copiedBitmap!!.isRecycled)
    }

    @Test
    fun belowSurfaceFillsTheTransparentWindowHole() {
        val surfaceRect = Rect(40, 80, 140, 180)
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.BLUE)
                clearRect(destBitmap, surfaceRect)
                onResult(PixelCopy.SUCCESS)
            },
            onSurface = { _, destBitmap, onResult ->
                destBitmap.eraseColor(Color.RED)
                onResult(PixelCopy.SUCCESS)
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider {
                listOf(SurfaceLayer(surfaceView(context), surfaceRect, aboveWindow = false))
            },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.SUCCESS, result)
        assertEquals(Color.RED, dest.getPixel(90, 130))
        assertEquals(Color.RED, dest.getPixel(41, 81))
        assertEquals(Color.BLUE, dest.getPixel(39, 130))
        assertEquals(Color.BLUE, dest.getPixel(141, 130))
        assertEquals(Color.BLUE, dest.getPixel(10, 10))
    }

    @Test
    fun transparentWindowWithoutSurfaceComposesBlack() {
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.TRANSPARENT)
                onResult(PixelCopy.SUCCESS)
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider { emptyList() },
            buffers = null,
            isCancelled = { false },
            onFinished = { },
        )

        assertEquals(Color.BLACK, dest.getPixel(200, 400))
        assertEquals(255, Color.alpha(dest.getPixel(200, 400)))
    }

    @Test
    fun onTopSurfaceDrawsOverTheWindow() {
        val belowRect = Rect(100, 100, 200, 200)
        val aboveRect = Rect(250, 100, 350, 200)
        val belowBitmap = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.RED)
        }
        val aboveBitmap = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.GREEN)
        }
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        val windowBitmap = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.BLUE)
            clearRect(this, belowRect)
        }

        FeedbackDuckSurfaceCompositor.compose(
            dest = dest,
            windowBitmap = windowBitmap,
            below = listOf(SurfaceCopy(belowBitmap, belowRect, aboveWindow = false)),
            above = listOf(SurfaceCopy(aboveBitmap, aboveRect, aboveWindow = true)),
        )

        // The below surface shows through the window hole.
        assertEquals(Color.RED, dest.getPixel(150, 150))
        // The on-top surface paints over opaque window content.
        assertEquals(Color.GREEN, dest.getPixel(300, 150))
        assertEquals(Color.BLUE, dest.getPixel(50, 50))
    }

    @Test
    fun failingSurfaceCopyKeepsTheWindowFrame() {
        val surfaceRect = Rect(40, 80, 140, 180)
        var surfaceBitmap: Bitmap? = null
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.BLUE)
                onResult(PixelCopy.SUCCESS)
            },
            onSurface = { _, destBitmap, onResult ->
                surfaceBitmap = destBitmap
                onResult(PixelCopy.ERROR_SOURCE_NO_DATA)
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider {
                listOf(SurfaceLayer(surfaceView(context), surfaceRect, aboveWindow = false))
            },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.SUCCESS, result)
        assertEquals(Color.BLUE, dest.getPixel(90, 130))
        assertTrue("Failed surface bitmap must be recycled", surfaceBitmap!!.isRecycled)
    }

    @Test
    fun releasedSurfaceIsSkippedAndTheFrameSurvives() {
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.BLUE)
                onResult(PixelCopy.SUCCESS)
            },
            onSurface = { _, _, _ -> throw IllegalArgumentException("Surface isn't valid") },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider {
                listOf(SurfaceLayer(surfaceView(context), Rect(10, 10, 60, 60), aboveWindow = false))
            },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.SUCCESS, result)
        assertEquals(Color.BLUE, dest.getPixel(20, 20))
    }

    @Test
    fun windowCopyFailureFailsTheCaptureWithThatCodeAndRecycles() {
        var copiedBitmap: Bitmap? = null
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                copiedBitmap = destBitmap
                onResult(PixelCopy.ERROR_TIMEOUT)
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider {
                listOf(SurfaceLayer(surfaceView(context), Rect(10, 10, 60, 60), aboveWindow = false))
            },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.ERROR_TIMEOUT, result)
        assertTrue("Window copy bitmap must be recycled", copiedBitmap!!.isRecycled)
        assertEquals(0, requester.surfaceCopyCount)
        assertFalse(dest.isRecycled)
    }

    @Test
    fun windowCopyExceptionFailsTheCaptureAndRecycles() {
        var copiedBitmap: Bitmap? = null
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, _ ->
                copiedBitmap = destBitmap
                throw IllegalArgumentException("Window doesn't have a backing surface!")
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider { emptyList() },
            buffers = null,
            isCancelled = { false },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.ERROR_SOURCE_INVALID, result)
        assertTrue("Window copy bitmap must be recycled", copiedBitmap!!.isRecycled)
    }

    @Test
    fun cancelledCaptureNeverStartsACopy() {
        val requester = FakePixelCopyRequester()
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider { emptyList() },
            buffers = null,
            isCancelled = { true },
            onFinished = { result = it },
        )

        assertEquals(PixelCopy.ERROR_TIMEOUT, result)
        assertEquals(0, requester.windowCopyCount)
    }

    @Test
    fun cancelAfterCopyStartsRecyclesAndNeverComposes() {
        var pending: ((Int) -> Unit)? = null
        var copiedBitmap: Bitmap? = null
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                copiedBitmap = destBitmap
                pending = onResult
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        var cancelled = false

        var result = -1
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider { emptyList() },
            buffers = null,
            isCancelled = { cancelled },
            onFinished = { result = it },
        )

        assertNotNull(pending)
        assertEquals(-1, result)
        cancelled = true
        pending!!.invoke(PixelCopy.SUCCESS)

        assertEquals(PixelCopy.ERROR_TIMEOUT, result)
        assertTrue("Window copy bitmap must be recycled", copiedBitmap!!.isRecycled)
        assertEquals(0, dest.getPixel(0, 0))
    }

    @Test
    fun callerBuffersAreReusedAcrossFramesAndSurviveTheCapture() {
        val requester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.BLUE)
                onResult(PixelCopy.SUCCESS)
            },
        )
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        val buffers = SurfaceCaptureBuffers()
        val layer = SurfaceLayer(surfaceView(context), Rect(10, 10, 60, 60), aboveWindow = false)

        repeat(2) {
            FeedbackDuckSurfaceCompositor.capture(
                window = activity.window,
                decorView = activity.window.decorView,
                dest = dest,
                handler = handler,
                requester = requester,
                layerProvider = SurfaceLayerProvider { listOf(layer) },
                buffers = buffers,
                isCancelled = { false },
                onFinished = { assertEquals(PixelCopy.SUCCESS, it) },
            )
        }

        val windowBuffer = buffers.windowBitmap
        val surfaceBuffer = buffers.surfaceBitmaps[layer.view]
        assertNotNull(windowBuffer)
        assertNotNull(surfaceBuffer)
        assertFalse(windowBuffer!!.isRecycled)
        assertFalse(surfaceBuffer!!.isRecycled)

        buffers.release()
        assertTrue(windowBuffer.isRecycled)
        assertTrue(surfaceBuffer.isRecycled)
    }

    @Test
    fun scaledRectHalvesA1080x2400SurfaceInto540x1200() {
        val rect = FeedbackDuckSurfaceCompositor.scaledRect(
            bounds = Rect(100, 200, 300, 400),
            decorWidth = 1080,
            decorHeight = 2400,
            destWidth = 540,
            destHeight = 1200,
        )

        assertEquals(Rect(50, 100, 150, 200), rect)
    }

    @Test
    fun scaledRectKeepsOnePixelAndStaysInsideTheCapture() {
        val rect = FeedbackDuckSurfaceCompositor.scaledRect(
            bounds = Rect(0, 0, 1, 1),
            decorWidth = 4000,
            decorHeight = 4000,
            destWidth = 400,
            destHeight = 400,
        )
        assertEquals(1, rect.width())
        assertEquals(1, rect.height())

        val clipped = FeedbackDuckSurfaceCompositor.scaledRect(
            bounds = Rect(390, 790, 400, 800),
            decorWidth = 400,
            decorHeight = 800,
            destWidth = 400,
            destHeight = 800,
        )
        assertEquals(Rect(390, 790, 400, 800), clipped)
    }

    @Test
    fun collectSurfaceViewsDropsHiddenInvisibleAndZeroSizeViews() {
        val activity = laidOutActivity(width = 400, height = 800)
        val decor = activity.window.decorView as ViewGroup
        val shown = addSurfaceView(decor, left = 10, top = 10, width = 100, height = 100)
        val invisible = addSurfaceView(decor, left = 10, top = 200, width = 100, height = 100).apply {
            visibility = View.INVISIBLE
        }
        val gone = addSurfaceView(decor, left = 10, top = 300, width = 100, height = 100).apply {
            visibility = View.GONE
        }
        val zeroSize = addSurfaceView(decor, left = 10, top = 400, width = 0, height = 0)
        layout(decor)

        val found = FeedbackDuckSurfaceCompositor.collectSurfaceViews(decor)

        assertEquals(listOf<View>(shown), found)
        assertFalse(found.contains(invisible))
        assertFalse(found.contains(gone))
        assertFalse(found.contains(zeroSize))
    }

    @Test
    fun boundsInWindowClipsPartialSurfacesAndDropsOffWindowOnes() {
        val activity = laidOutActivity(width = 400, height = 800)
        val decor = activity.window.decorView as ViewGroup
        val partial = addSurfaceView(decor, left = 350, top = 700, width = 100, height = 200)
        val offWindow = addSurfaceView(decor, left = 500, top = 0, width = 100, height = 100)
        layout(decor)

        assertEquals(Rect(350, 700, 400, 800), FeedbackDuckSurfaceCompositor.boundsInWindow(partial, decor))
        assertNull(FeedbackDuckSurfaceCompositor.boundsInWindow(offWindow, decor))
    }

    @Test
    fun defaultProviderSkipsSurfaceViewsWithoutAValidSurface() {
        val activity = laidOutActivity(width = 400, height = 800)
        val decor = activity.window.decorView as ViewGroup
        addSurfaceView(decor, left = 10, top = 10, width = 100, height = 100)
        layout(decor)

        // Robolectric has no real Surface, so the holder surface is invalid and nothing is copyable.
        assertTrue(FeedbackDuckSurfaceCompositor.collectSurfaceViews(decor).isNotEmpty())
        assertFalse(FeedbackDuckSurfaceCompositor.isSurfaceCopyable(surfaceView(context)))
        assertTrue(DefaultSurfaceLayerProvider.layers(decor).isEmpty())
    }

    @Test
    fun screenshotIncludesSurfaceContentBelowTheWindow() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        val decor = activity.window.decorView as ViewGroup
        addSurfaceView(decor, left = 40, top = 80, width = 100, height = 100)
        layout(decor, width = 400, height = 800)

        val surfaceRect = Rect(40, 80, 140, 180)
        FeedbackDuck.pixelCopyRequester = FakePixelCopyRequester(
            onWindow = { destBitmap, onResult ->
                destBitmap.eraseColor(Color.BLUE)
                clearRect(
                    destBitmap,
                    FeedbackDuckSurfaceCompositor.scaledRect(
                        bounds = surfaceRect,
                        decorWidth = 400,
                        decorHeight = 800,
                        destWidth = destBitmap.width,
                        destHeight = destBitmap.height,
                    ),
                )
                onResult(PixelCopy.SUCCESS)
            },
            onSurface = { _, destBitmap, onResult ->
                destBitmap.eraseColor(Color.RED)
                onResult(PixelCopy.SUCCESS)
            },
        )
        // Robolectric surfaces are never valid, so skip the validity check and keep the real walk.
        FeedbackDuck.surfaceLayerProvider = SurfaceLayerProvider { root ->
            FeedbackDuckSurfaceCompositor.collectSurfaceViews(root).map {
                SurfaceLayer(it, FeedbackDuckSurfaceCompositor.boundsInWindow(it, root)!!, aboveWindow = false)
            }
        }

        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        val capture = FeedbackDuck.currentCaptureForTesting()
        assertNotNull(capture)
        assertEquals(Color.RED, capture!!.getPixel(90, 130))
        assertEquals(Color.BLUE, capture.getPixel(10, 10))
        assertEquals(Color.BLUE, capture.getPixel(200, 400))

        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)
    }

    private fun laidOutActivity(width: Int, height: Int): Activity {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        layout(activity.window.decorView, width, height)
        return activity
    }

    private fun layout(view: View, width: Int = 400, height: Int = 800) {
        view.measure(
            View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY),
        )
        view.layout(0, 0, width, height)
    }

    private fun addSurfaceView(
        parent: ViewGroup,
        left: Int,
        top: Int,
        width: Int,
        height: Int,
    ): SurfaceView {
        val surfaceView = SurfaceView(parent.context)
        val params = FrameLayout.LayoutParams(width, height)
        params.leftMargin = left
        params.topMargin = top
        parent.addView(surfaceView, params)
        return surfaceView
    }

    private fun surfaceView(context: Context): SurfaceView = SurfaceView(context)

    private fun clearRect(bitmap: Bitmap, rect: Rect) {
        val paint = Paint().apply {
            xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
        }
        Canvas(bitmap).drawRect(
            rect.left.toFloat(),
            rect.top.toFloat(),
            rect.right.toFloat(),
            rect.bottom.toFloat(),
            paint,
        )
    }

    @Test
    fun detectAboveFromWindowDrawsOnTopWhenWindowIsOpaqueAndBelowWhenHolePunched() {
        val surfaceRect = Rect(40, 80, 140, 180)
        val activity = laidOutActivity(width = 400, height = 800)

        // Opaque window -> surface did not punch a hole (setZOrderOnTop) -> drawn ON TOP.
        val opaqueDest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        val opaqueRequester = FakePixelCopyRequester(
            onWindow = { bmp, cb ->
                bmp.eraseColor(Color.BLUE)
                cb(PixelCopy.SUCCESS)
            },
            onSurface = { _, bmp, cb ->
                bmp.eraseColor(Color.RED)
                cb(PixelCopy.SUCCESS)
            },
        )
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = opaqueDest,
            handler = handler,
            requester = opaqueRequester,
            layerProvider = SurfaceLayerProvider {
                listOf(
                    SurfaceLayer(
                        view = surfaceView(context),
                        boundsInWindow = surfaceRect,
                        aboveWindow = false,
                        detectAboveFromWindow = true,
                    ),
                )
            },
            buffers = null,
            isCancelled = { false },
            onFinished = {},
        )
        assertEquals(Color.RED, opaqueDest.getPixel(90, 130))
        assertEquals(Color.BLUE, opaqueDest.getPixel(10, 10))

        // Hole-punched window with semi-opaque card -> stays BELOW window.
        val holeDest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        val holeRequester = FakePixelCopyRequester(
            onWindow = { bmp, cb ->
                bmp.eraseColor(Color.BLUE)
                clearRect(bmp, surfaceRect)
                val cardPaint = Paint().apply { color = Color.GREEN }
                Canvas(bmp).drawRect(40f, 80f, 90f, 180f, cardPaint)
                cb(PixelCopy.SUCCESS)
            },
            onSurface = { _, bmp, cb ->
                bmp.eraseColor(Color.RED)
                cb(PixelCopy.SUCCESS)
            },
        )
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = holeDest,
            handler = handler,
            requester = holeRequester,
            layerProvider = SurfaceLayerProvider {
                listOf(
                    SurfaceLayer(
                        view = surfaceView(context),
                        boundsInWindow = surfaceRect,
                        aboveWindow = false,
                        detectAboveFromWindow = true,
                    ),
                )
            },
            buffers = null,
            isCancelled = { false },
            onFinished = {},
        )
        assertEquals(Color.GREEN, holeDest.getPixel(60, 130))
        assertEquals(Color.RED, holeDest.getPixel(115, 130))
    }

    @Test
    fun gatherTransparentRegionProbeDistinguishesBelowFromOnTopSurface() {
        val belowSurface = object : SurfaceView(context) {
            override fun gatherTransparentRegion(region: Region?): Boolean {
                region?.op(0, 0, 100, 100, Region.Op.UNION)
                return true
            }
        }
        val onTopSurface = object : SurfaceView(context) {
            override fun gatherTransparentRegion(region: Region?): Boolean = true
        }
        assertFalse(DefaultSurfaceLayerProvider.isPotentialAboveWindowSurface(belowSurface))
        assertTrue(DefaultSurfaceLayerProvider.isPotentialAboveWindowSurface(onTopSurface))
    }

    @Test
    fun onBuffersIdleWaitsUntilLateSurfaceCopyReturnsAfterCancellation() {
        val surfaceRect = Rect(40, 80, 140, 180)
        val activity = laidOutActivity(width = 400, height = 800)
        val dest = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888)
        var deferredWindowCallback: ((Int) -> Unit)? = null
        var deferredSurfaceCallback: ((Int) -> Unit)? = null
        var buffersIdle = false
        var finishedCode = -1

        val requester = FakePixelCopyRequester(
            onWindow = { _, cb -> deferredWindowCallback = cb },
            onSurface = { _, _, cb -> deferredSurfaceCallback = cb },
        )
        FeedbackDuckSurfaceCompositor.capture(
            window = activity.window,
            decorView = activity.window.decorView,
            dest = dest,
            handler = handler,
            requester = requester,
            layerProvider = SurfaceLayerProvider {
                listOf(SurfaceLayer(surfaceView(context), surfaceRect, aboveWindow = false))
            },
            buffers = null,
            isCancelled = { false },
            onBuffersIdle = { buffersIdle = true },
            onFinished = { finishedCode = it },
        )

        assertNotNull(deferredWindowCallback)
        assertNotNull(deferredSurfaceCallback)
        // Window fails while surface copy is still in flight: finish fires, buffers stay alive.
        deferredWindowCallback!!.invoke(PixelCopy.ERROR_TIMEOUT)
        assertEquals(PixelCopy.ERROR_TIMEOUT, finishedCode)
        assertFalse(buffersIdle)
        // Once the late surface copy returns, owned/caller buffers become idle.
        deferredSurfaceCallback!!.invoke(PixelCopy.SUCCESS)
        assertTrue(buffersIdle)
    }
}
