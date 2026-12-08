package com.eslamx.feedbackduck

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.os.Handler
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.Window
import androidx.core.graphics.createBitmap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.roundToInt

/**
 * One SurfaceView layer that a capture copies on its own.
 *
 * [boundsInWindow] uses window coordinates, the same frame that a window copy rasterizes.
 * [aboveWindow] is true when the surface composites above the window content.
 */
internal data class SurfaceLayer(
    val view: SurfaceView,
    val boundsInWindow: Rect,
    val aboveWindow: Boolean,
)

/** Finds the SurfaceViews that a capture must copy. The provider drops surfaces that are not copyable. */
internal fun interface SurfaceLayerProvider {
    fun layers(decorView: View): List<SurfaceLayer>
}

/**
 * Default provider. A SurfaceView is copyable when it is shown, has a positive size, and holds
 * a valid [android.view.Surface].
 *
 * Z order: Android has no public or reliable getter for a SurfaceView z order.
 * `setZOrderOnTop` and `setZOrderMediaOverlay` write the private `SurfaceView.mSubLayer` field,
 * and `isZOrderedOnTop()` is `@hide`. Reflection on that field fails under the non-SDK interface
 * policy on API 28+, so every surface counts as below the window. That is the platform default
 * and the Flutter default.
 * https://developer.android.com/reference/android/view/SurfaceView
 * https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/core/java/android/view/SurfaceView.java
 */
internal object DefaultSurfaceLayerProvider : SurfaceLayerProvider {
    override fun layers(decorView: View): List<SurfaceLayer> {
        val copyable = FeedbackDuckSurfaceCompositor.collectSurfaceViews(decorView).filter {
            FeedbackDuckSurfaceCompositor.isSurfaceCopyable(it)
        }
        return copyable.mapNotNull { view ->
            val bounds = FeedbackDuckSurfaceCompositor.boundsInWindow(view, decorView) ?: return@mapNotNull null
            SurfaceLayer(view = view, boundsInWindow = bounds, aboveWindow = false)
        }
    }
}

/**
 * Optional caller-owned bitmaps so the screen video sampler can reuse them per frame.
 *
 * The compositor fills these buffers and never recycles them. The owner calls [release].
 */
internal class SurfaceCaptureBuffers {
    internal var windowBitmap: Bitmap? = null

    internal val surfaceBitmaps = HashMap<SurfaceView, Bitmap>()

    fun release() {
        windowBitmap?.let { if (!it.isRecycled) it.recycle() }
        windowBitmap = null
        for (bitmap in surfaceBitmaps.values) {
            if (!bitmap.isRecycled) bitmap.recycle()
        }
        surfaceBitmaps.clear()
    }
}

/** Copies a window and single SurfaceViews. Tests replace it with a fake that fills bitmaps. */
internal interface SurfacePixelCopyRequester {
    fun requestWindow(window: Window, destBitmap: Bitmap, handler: Handler, onResult: (Int) -> Unit)

    fun requestSurface(surfaceView: SurfaceView, destBitmap: Bitmap, handler: Handler, onResult: (Int) -> Unit)
}

/** One finished surface copy with the destination rectangle it belongs in. */
internal data class SurfaceCopy(
    val bitmap: Bitmap,
    val destRect: Rect,
    val aboveWindow: Boolean,
)

/**
 * Composites a window copy and its SurfaceView copies into one frame.
 *
 * A window copy never contains SurfaceView pixels, so surfaces show as transparent holes.
 * This compositor copies each surface on its own and paints it into that hole.
 */
internal object FeedbackDuckSurfaceCompositor {
    /**
     * Copy [window] and every layer from [layerProvider] into [dest].
     *
     * Call this on the thread that owns the view hierarchy. All copies run on [handler].
     * [onFinished] runs once on that handler with [PixelCopy.SUCCESS] when [dest] holds the frame,
     * or with the failing copy code. A failing surface copy is skipped and never fails the frame.
     *
     * Bitmaps that this call allocates are recycled on every path. When [buffers] is non-null the
     * compositor keeps its bitmaps in the buffers instead, and the owner recycles them.
     */
    @Suppress("LongParameterList", "TooGenericExceptionCaught", "ReturnCount")
    fun capture(
        window: Window,
        decorView: View,
        dest: Bitmap,
        handler: Handler,
        requester: SurfacePixelCopyRequester,
        layerProvider: SurfaceLayerProvider,
        buffers: SurfaceCaptureBuffers?,
        isCancelled: () -> Boolean,
        onFinished: (Int) -> Unit,
    ) {
        val decorWidth = decorView.width
        val decorHeight = decorView.height
        if (
            dest.isRecycled ||
            dest.width <= 0 ||
            dest.height <= 0 ||
            decorWidth <= 0 ||
            decorHeight <= 0
        ) {
            onFinished(PixelCopy.ERROR_DESTINATION_INVALID)
            return
        }
        if (isCancelled()) {
            onFinished(PixelCopy.ERROR_TIMEOUT)
            return
        }

        // Bitmaps that this call allocated and must recycle itself.
        val owned = ArrayList<Bitmap>()

        fun windowBuffer(): Bitmap = takeBuffer(
            existing = buffers?.windowBitmap,
            width = dest.width,
            height = dest.height,
            owned = owned,
            keep = buffers == null,
            store = { buffers?.windowBitmap = it },
        )

        val windowBitmap = try {
            windowBuffer()
        } catch (_: IllegalArgumentException) {
            onFinished(PixelCopy.ERROR_DESTINATION_INVALID)
            return
        } catch (_: OutOfMemoryError) {
            onFinished(PixelCopy.ERROR_DESTINATION_INVALID)
            return
        }

        // Plan first so the pending count matches the requests that really start.
        val planned = ArrayList<PlannedCopy>()
        for (layer in layerProvider.layers(decorView)) {
            val rect = scaledRect(layer.boundsInWindow, decorWidth, decorHeight, dest.width, dest.height)
            if (rect.isEmpty) continue
            try {
                val bitmap = takeBuffer(
                    existing = buffers?.surfaceBitmaps?.get(layer.view),
                    width = rect.width(),
                    height = rect.height(),
                    owned = owned,
                    keep = buffers == null,
                    store = { stored -> buffers?.surfaceBitmaps?.put(layer.view, stored) },
                )
                planned += PlannedCopy(layer = layer, bitmap = bitmap, destRect = rect)
            } catch (_: IllegalArgumentException) {
                continue
            } catch (_: OutOfMemoryError) {
                continue
            }
        }

        val below = ArrayList<SurfaceCopy>()
        val above = ArrayList<SurfaceCopy>()
        val remaining = AtomicInteger(1 + planned.size)
        val finished = AtomicBoolean(false)

        fun recycleOwned() {
            for (bitmap in owned) {
                if (!bitmap.isRecycled) bitmap.recycle()
            }
            owned.clear()
        }

        fun finish(code: Int) {
            if (!finished.compareAndSet(false, true)) return
            if (code != PixelCopy.SUCCESS) {
                recycleOwned()
                onFinished(code)
                return
            }
            val composed = try {
                compose(dest = dest, windowBitmap = windowBitmap, below = below, above = above)
                true
            } catch (_: RuntimeException) {
                false
            }
            recycleOwned()
            onFinished(if (composed) PixelCopy.SUCCESS else PixelCopy.ERROR_UNKNOWN)
        }

        fun onCopyDone(code: Int) {
            if (finished.get()) return
            if (isCancelled()) {
                finish(PixelCopy.ERROR_TIMEOUT)
                return
            }
            if (code != PixelCopy.SUCCESS) {
                finish(code)
                return
            }
            if (remaining.decrementAndGet() == 0) {
                finish(PixelCopy.SUCCESS)
            }
        }

        // A window copy failure fails the whole capture with that code.
        try {
            requester.requestWindow(window, windowBitmap, handler) { code ->
                if (finished.get()) return@requestWindow
                onCopyDone(code)
            }
        } catch (_: IllegalArgumentException) {
            finish(PixelCopy.ERROR_SOURCE_INVALID)
            return
        } catch (_: SecurityException) {
            finish(PixelCopy.ERROR_SOURCE_INVALID)
            return
        }

        for (plannedCopy in planned) {
            if (finished.get()) break
            val layer = plannedCopy.layer
            val bitmap = plannedCopy.bitmap
            val rect = plannedCopy.destRect
            try {
                // PixelCopy scales the surface buffer into the bitmap, so each copy is already
                // sized to its destination rectangle.
                // https://developer.android.com/reference/android/view/PixelCopy
                requester.requestSurface(layer.view, bitmap, handler) { code ->
                    if (finished.get()) return@requestSurface
                    if (isCancelled()) {
                        finish(PixelCopy.ERROR_TIMEOUT)
                        return@requestSurface
                    }
                    if (code == PixelCopy.SUCCESS) {
                        val copy = SurfaceCopy(bitmap = bitmap, destRect = rect, aboveWindow = layer.aboveWindow)
                        if (layer.aboveWindow) above += copy else below += copy
                    }
                    // ERROR_SOURCE_NO_DATA, ERROR_TIMEOUT, ERROR_SOURCE_INVALID and any other code
                    // only drop this surface. The frame keeps the window content.
                    if (remaining.decrementAndGet() == 0) {
                        finish(PixelCopy.SUCCESS)
                    }
                }
            } catch (_: IllegalArgumentException) {
                // Released or invalid surface: skip it and keep the frame.
                if (remaining.decrementAndGet() == 0) {
                    finish(PixelCopy.SUCCESS)
                }
            } catch (_: SecurityException) {
                if (remaining.decrementAndGet() == 0) {
                    finish(PixelCopy.SUCCESS)
                }
            }
        }

        if (isCancelled()) {
            finish(PixelCopy.ERROR_TIMEOUT)
        }
    }

    /** Paint black, then below surfaces, then the window (SRC_OVER), then on-top surfaces. */
    fun compose(
        dest: Bitmap,
        windowBitmap: Bitmap,
        below: List<SurfaceCopy>,
        above: List<SurfaceCopy>,
    ) {
        require(windowBitmap.width == dest.width && windowBitmap.height == dest.height) {
            "Window copy must match the capture size"
        }
        val canvas = Canvas(dest)
        canvas.drawColor(Color.BLACK)
        val paint = Paint().apply {
            isFilterBitmap = false
            xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_OVER)
        }
        for (copy in below) {
            canvas.drawBitmap(copy.bitmap, null, copy.destRect, paint)
        }
        canvas.drawBitmap(windowBitmap, 0f, 0f, paint)
        for (copy in above) {
            canvas.drawBitmap(copy.bitmap, null, copy.destRect, paint)
        }
    }

    /** Map a window-space rectangle onto the capture size, rounded and at least 1 px. */
    @Suppress("ReturnCount")
    fun scaledRect(
        bounds: Rect,
        decorWidth: Int,
        decorHeight: Int,
        destWidth: Int,
        destHeight: Int,
    ): Rect {
        if (decorWidth <= 0 || decorHeight <= 0 || destWidth <= 0 || destHeight <= 0) return Rect()
        val scaleX = destWidth.toFloat() / decorWidth.toFloat()
        val scaleY = destHeight.toFloat() / decorHeight.toFloat()
        val left = (bounds.left * scaleX).roundToInt().coerceIn(0, destWidth - 1)
        val top = (bounds.top * scaleY).roundToInt().coerceIn(0, destHeight - 1)
        val right = (bounds.right * scaleX).roundToInt().coerceIn(left + 1, destWidth)
        val bottom = (bounds.bottom * scaleY).roundToInt().coerceIn(top + 1, destHeight)
        return Rect(left, top, right, bottom)
    }

    /** Every shown, laid-out SurfaceView below [root] in draw order. */
    fun collectSurfaceViews(root: View): List<SurfaceView> {
        val found = ArrayList<SurfaceView>()
        fun visit(view: View) {
            if (view is SurfaceView && view.isShown && view.width > 0 && view.height > 0) {
                found += view
            }
            if (view is ViewGroup) {
                for (index in 0 until view.childCount) {
                    visit(view.getChildAt(index))
                }
            }
        }
        visit(root)
        return found
    }

    /** A SurfaceView can only be copied when its holder has a valid Surface. */
    fun isSurfaceCopyable(view: SurfaceView): Boolean = view.holder?.surface?.isValid == true

    /** Window-space bounds of [view], clipped to [decorView]. Null when nothing is left. */
    fun boundsInWindow(view: View, decorView: View): Rect? {
        val location = IntArray(2)
        view.getLocationInWindow(location)
        val bounds = Rect(
            location[0],
            location[1],
            location[0] + view.width,
            location[1] + view.height,
        )
        if (!bounds.intersect(0, 0, decorView.width, decorView.height)) return null
        return bounds.takeUnless { it.isEmpty }
    }

    private fun takeBuffer(
        existing: Bitmap?,
        width: Int,
        height: Int,
        owned: MutableList<Bitmap>,
        keep: Boolean,
        store: (Bitmap) -> Unit,
    ): Bitmap {
        if (existing != null && !existing.isRecycled && existing.width == width && existing.height == height) {
            return existing
        }
        if (existing != null && !existing.isRecycled) {
            existing.recycle()
        }
        val created = createBitmap(width, height)
        if (keep) {
            owned += created
        } else {
            store(created)
        }
        return created
    }

    /** A layer with the bitmap that receives its copy and the rectangle that bitmap fills. */
    private class PlannedCopy(
        val layer: SurfaceLayer,
        val bitmap: Bitmap,
        val destRect: Rect,
    )
}