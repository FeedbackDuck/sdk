package com.eslamx.feedbackduck

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import androidx.core.graphics.createBitmap
import androidx.core.graphics.scale
import java.io.ByteArrayOutputStream
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class EditorTool {
    PEN,
    BOX,
    HIDE,
}

internal data class ImagePoint(
    val x: Float,
    val y: Float,
)

internal sealed interface ScreenshotMark {
    data class Pen(val points: List<ImagePoint>) : ScreenshotMark
    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float) : ScreenshotMark
    data class Hide(val left: Float, val top: Float, val right: Float, val bottom: Float) : ScreenshotMark
}

internal class EncodedScreenshot(
    val jpegBytes: ByteArray,
    val previewBitmap: Bitmap?,
)

internal object ScreenshotMarks {
    const val MARK_COLOR_ARGB = 0xFFE5484D.toInt()
    const val HIDE_COLOR_ARGB = 0xFF000000.toInt()
    const val MIN_RECT_IMAGE_PX = 8f
    private const val MIN_STROKE_PX = 3f
    private const val STROKE_LONG_SIDE_RATIO = 0.006f

    /** Stroke width in image pixels: 0.6% of the image long side, minimum 3 px. */
    fun strokeWidthPx(imageWidth: Int, imageHeight: Int): Float {
        val longSide = max(imageWidth, imageHeight).toFloat()
        return max(MIN_STROKE_PX, longSide * STROKE_LONG_SIDE_RATIO)
    }

    /** Clamp a view-space coordinate to the view bounds and convert to image pixels. */
    fun toImagePoint(
        viewX: Float,
        viewY: Float,
        viewWidth: Float,
        viewHeight: Float,
        imageWidth: Int,
        imageHeight: Int,
    ): ImagePoint {
        if (viewWidth <= 0f || viewHeight <= 0f || imageWidth <= 0 || imageHeight <= 0) {
            return ImagePoint(0f, 0f)
        }
        val clampedX = viewX.coerceIn(0f, viewWidth)
        val clampedY = viewY.coerceIn(0f, viewHeight)
        return ImagePoint(
            x = (clampedX / viewWidth) * imageWidth.toFloat(),
            y = (clampedY / viewHeight) * imageHeight.toFloat(),
        )
    }

    /** Build a normalized Box or Hide mark in image pixels, dropping rectangles smaller than 8x8 px. */
    fun buildRectMark(
        tool: EditorTool,
        start: ImagePoint,
        end: ImagePoint,
        imageWidth: Int,
        imageHeight: Int,
    ): ScreenshotMark? {
        if (tool != EditorTool.BOX && tool != EditorTool.HIDE) return null
        val maxX = imageWidth.toFloat().coerceAtLeast(0f)
        val maxY = imageHeight.toFloat().coerceAtLeast(0f)
        val left = min(start.x, end.x).coerceIn(0f, maxX)
        val right = max(start.x, end.x).coerceIn(0f, maxX)
        val top = min(start.y, end.y).coerceIn(0f, maxY)
        val bottom = max(start.y, end.y).coerceIn(0f, maxY)
        if ((right - left) < MIN_RECT_IMAGE_PX || (bottom - top) < MIN_RECT_IMAGE_PX) {
            return null
        }
        return when (tool) {
            EditorTool.BOX -> ScreenshotMark.Box(left = left, top = top, right = right, bottom = bottom)
            EditorTool.HIDE -> ScreenshotMark.Hide(left = left, top = top, right = right, bottom = bottom)
            EditorTool.PEN -> null
        }
    }

    /** Snap Hide bounds outward (floor left/top, ceil right/bottom) and grow by 2 px per side. */
    fun snapHideRect(
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        imageWidth: Int,
        imageHeight: Int,
    ): ScreenshotMark.Hide {
        val maxX = imageWidth.toFloat().coerceAtLeast(0f)
        val maxY = imageHeight.toFloat().coerceAtLeast(0f)
        val rawLeft = min(left, right)
        val rawRight = max(left, right)
        val rawTop = min(top, bottom)
        val rawBottom = max(top, bottom)
        return ScreenshotMark.Hide(
            left = (floor(rawLeft.toDouble()).toFloat() - HIDE_EXPAND_PX).coerceIn(0f, maxX),
            top = (floor(rawTop.toDouble()).toFloat() - HIDE_EXPAND_PX).coerceIn(0f, maxY),
            right = (ceil(rawRight.toDouble()).toFloat() + HIDE_EXPAND_PX).coerceIn(0f, maxX),
            bottom = (ceil(rawBottom.toDouble()).toFloat() + HIDE_EXPAND_PX).coerceIn(0f, maxY),
        )
    }

    /** Scale mark coordinates proportionally when re-rendering at a smaller ladder step. */
    fun scaleMarks(marks: List<ScreenshotMark>, scaleX: Float, scaleY: Float): List<ScreenshotMark> {
        if (marks.isEmpty() || (scaleX == 1f && scaleY == 1f)) return marks
        return marks.map { mark ->
            when (mark) {
                is ScreenshotMark.Pen -> ScreenshotMark.Pen(
                    mark.points.map { ImagePoint(it.x * scaleX, it.y * scaleY) },
                )
                is ScreenshotMark.Box -> ScreenshotMark.Box(
                    left = mark.left * scaleX,
                    top = mark.top * scaleY,
                    right = mark.right * scaleX,
                    bottom = mark.bottom * scaleY,
                )
                is ScreenshotMark.Hide -> ScreenshotMark.Hide(
                    left = mark.left * scaleX,
                    top = mark.top * scaleY,
                    right = mark.right * scaleX,
                    bottom = mark.bottom * scaleY,
                )
            }
        }
    }

    private const val HIDE_EXPAND_PX = 2f
}

internal object ScreenshotBitmapCodec {
    private val PRIMARY_QUALITY_STEPS = intArrayOf(75, 65, 55, 50)
    private const val FALLBACK_LONG_SIDE = 1200
    private val FALLBACK_QUALITY_STEPS = intArrayOf(60, 50, 40)

    /** Scale proportionally so the long side is at most [maxLongSide]. */
    fun scaleToMaxLongSide(
        source: Bitmap,
        maxLongSide: Int = FeedbackLimits.CAPTURE_MAX_LONG_SIDE,
    ): Bitmap {
        val width = source.width
        val height = source.height
        if (width <= 0 || height <= 0) return source
        val (targetWidth, targetHeight) = scaledSize(width, height, maxLongSide)
        if (targetWidth == width && targetHeight == height) return source
        return source.scale(targetWidth, targetHeight)
    }

    /** The proportional size that [scaleToMaxLongSide] produces, without allocating a bitmap. */
    fun scaledSize(
        width: Int,
        height: Int,
        maxLongSide: Int = FeedbackLimits.CAPTURE_MAX_LONG_SIDE,
    ): Pair<Int, Int> {
        if (width <= 0 || height <= 0) return width to height
        val longSide = max(width, height)
        if (longSide <= maxLongSide) return width to height
        val scale = maxLongSide.toFloat() / longSide.toFloat()
        return (width * scale).roundToInt().coerceIn(1, maxLongSide) to
            (height * scale).roundToInt().coerceIn(1, maxLongSide)
    }

    /** Draw marks in order onto a fresh bitmap copy without mutating [source]. */
    fun burnMarks(source: Bitmap, marks: List<ScreenshotMark>): Bitmap {
        val width = source.width.coerceAtLeast(1)
        val height = source.height.coerceAtLeast(1)
        val output = createBitmap(width, height)
        val canvas = Canvas(output)
        canvas.drawBitmap(source, 0f, 0f, null)

        val strokeWidth = ScreenshotMarks.strokeWidthPx(width, height)
        val penPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ScreenshotMarks.MARK_COLOR_ARGB
            style = Paint.Style.STROKE
            this.strokeWidth = strokeWidth
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ScreenshotMarks.MARK_COLOR_ARGB
            style = Paint.Style.FILL
        }
        val boxPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ScreenshotMarks.MARK_COLOR_ARGB
            style = Paint.Style.STROKE
            this.strokeWidth = strokeWidth
            strokeJoin = Paint.Join.ROUND
        }
        val hidePaint = Paint().apply {
            color = ScreenshotMarks.HIDE_COLOR_ARGB
            style = Paint.Style.FILL
            isAntiAlias = false
        }

        marks.forEach { mark ->
            when (mark) {
                is ScreenshotMark.Pen -> drawPenMark(canvas, mark, strokeWidth, penPaint, dotPaint)
                is ScreenshotMark.Box -> canvas.drawRect(mark.left, mark.top, mark.right, mark.bottom, boxPaint)
                is ScreenshotMark.Hide -> {
                    val snapped = ScreenshotMarks.snapHideRect(
                        left = mark.left,
                        top = mark.top,
                        right = mark.right,
                        bottom = mark.bottom,
                        imageWidth = width,
                        imageHeight = height,
                    )
                    canvas.drawRect(snapped.left, snapped.top, snapped.right, snapped.bottom, hidePaint)
                }
            }
        }
        return output
    }

    private fun drawPenMark(
        canvas: Canvas,
        mark: ScreenshotMark.Pen,
        strokeWidth: Float,
        penPaint: Paint,
        dotPaint: Paint,
    ) {
        val points = mark.points
        if (points.isEmpty()) return
        if (points.size == 1) {
            canvas.drawCircle(points[0].x, points[0].y, strokeWidth / 2f, dotPaint)
            return
        }
        val path = Path().apply {
            moveTo(points[0].x, points[0].y)
            for (index in 1 until points.size) {
                lineTo(points[index].x, points[index].y)
            }
        }
        canvas.drawPath(path, penPaint)
    }

    /** Encode JPEG without metadata following the exact contract quality ladder, or null if oversized. */
    @Suppress("ReturnCount")
    fun encodeJpeg(
        bitmap: Bitmap,
        maxBytes: Int = FeedbackLimits.MAX_SCREENSHOT_BYTES,
    ): ByteArray? {
        val steps = listOf(
            FeedbackLimits.CAPTURE_MAX_LONG_SIDE to PRIMARY_QUALITY_STEPS,
            FALLBACK_LONG_SIDE to FALLBACK_QUALITY_STEPS,
        )
        for ((maxLongSide, qualities) in steps) {
            val scaled = scaleToMaxLongSide(bitmap, maxLongSide)
            try {
                for (quality in qualities) {
                    val candidate = compressJpeg(scaled, quality)
                    if (candidate.size in 1..maxBytes) {
                        return candidate
                    }
                }
            } finally {
                if (scaled !== bitmap) {
                    scaled.recycle()
                }
            }
        }
        return null
    }

    /** Burn marks into a copy and encode via the ladder, returning null if encoding fails. */
    @Suppress("ReturnCount")
    fun burnAndEncode(
        source: Bitmap,
        marks: List<ScreenshotMark>,
        maxBytes: Int = FeedbackLimits.MAX_SCREENSHOT_BYTES,
    ): EncodedScreenshot? {
        val srcWidth = source.width.coerceAtLeast(1)
        val srcHeight = source.height.coerceAtLeast(1)
        val steps = listOf(
            FeedbackLimits.CAPTURE_MAX_LONG_SIDE to PRIMARY_QUALITY_STEPS,
            FALLBACK_LONG_SIDE to FALLBACK_QUALITY_STEPS,
        )
        for ((maxLongSide, qualities) in steps) {
            val scaledSource = scaleToMaxLongSide(source, maxLongSide)
            val scaledMarks = ScreenshotMarks.scaleMarks(
                marks = marks,
                scaleX = scaledSource.width.toFloat() / srcWidth.toFloat(),
                scaleY = scaledSource.height.toFloat() / srcHeight.toFloat(),
            )
            val burned = burnMarks(scaledSource, scaledMarks)
            if (scaledSource !== source) {
                scaledSource.recycle()
            }
            try {
                for (quality in qualities) {
                    val jpegBytes = compressJpeg(burned, quality)
                    if (jpegBytes.size in 1..maxBytes) {
                        val decodedPreview = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size)
                            ?: continue
                        return EncodedScreenshot(
                            jpegBytes = jpegBytes,
                            previewBitmap = decodedPreview,
                        )
                    }
                }
            } finally {
                burned.recycle()
            }
        }
        return null
    }

    private fun compressJpeg(bitmap: Bitmap, quality: Int): ByteArray {
        val out = ByteArrayOutputStream()
        if (!bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)) {
            return ByteArray(0)
        }
        return stripJpegMetadata(out.toByteArray()) ?: ByteArray(0)
    }

    /**
     * Allowlist-based fail-closed JPEG metadata stripper:
     * keeps SOI, APP0, DQT, SOFn (C0-C3, C5-C7, C9-CB, CD-CF), DHT (C4), DRI (DD),
     * SOS (DA) + scan data (with stuffed 0x00 and RST0-7), and EOI (D9).
     * Strips APP1-APP15 and COM, drops trailing bytes after EOI, and fails closed
     * (returns null) on any unknown marker or malformed structure.
     */
    @Suppress("ReturnCount", "LoopWithTooManyJumpStatements")
    internal fun stripJpegMetadata(bytes: ByteArray): ByteArray? {
        if (bytes.size < 4) return null
        if ((bytes[0].toInt() and 0xFF) != JPEG_PREFIX || (bytes[1].toInt() and 0xFF) != JPEG_SOI) {
            return null
        }
        val out = ByteArrayOutputStream(bytes.size)
        out.write(JPEG_PREFIX)
        out.write(JPEG_SOI)

        var index = 2
        var sawEoi = false
        while (index < bytes.size) {
            if ((bytes[index].toInt() and 0xFF) != JPEG_PREFIX) return null
            while (index < bytes.size && (bytes[index].toInt() and 0xFF) == JPEG_PREFIX) {
                index += 1
            }
            if (index >= bytes.size) return null
            val marker = bytes[index].toInt() and 0xFF
            index += 1

            if (marker == 0x00 || marker == JPEG_SOI) return null
            if (marker == JPEG_EOI) {
                out.write(JPEG_PREFIX)
                out.write(JPEG_EOI)
                sawEoi = true
                break
            }
            if (marker == JPEG_TEM || marker in JPEG_RST0..JPEG_RST7) {
                return null
            }

            if (index + 1 >= bytes.size) return null
            val length = ((bytes[index].toInt() and 0xFF) shl 8) or (bytes[index + 1].toInt() and 0xFF)
            if (length < 2 || index + length > bytes.size) return null

            val isMetadata = marker in JPEG_APP1..JPEG_APP15 || marker == JPEG_COM
            if (!isMetadata) {
                if (!isKeptJpegMarker(marker)) return null
                out.write(JPEG_PREFIX)
                out.write(marker)
                out.write(bytes, index, length)
            }
            index += length

            if (marker == JPEG_SOS) {
                val scanStart = index
                var foundNextMarker = false
                while (index < bytes.size) {
                    if ((bytes[index].toInt() and 0xFF) != JPEG_PREFIX) {
                        index += 1
                        continue
                    }
                    val markerStart = index
                    var ffRun = index
                    while (ffRun < bytes.size && (bytes[ffRun].toInt() and 0xFF) == JPEG_PREFIX) {
                        ffRun += 1
                    }
                    if (ffRun >= bytes.size) return null
                    val nextByte = bytes[ffRun].toInt() and 0xFF
                    if (nextByte == 0x00) {
                        if (ffRun != markerStart + 1) return null
                        index = ffRun + 1
                    } else if (nextByte in JPEG_RST0..JPEG_RST7) {
                        index = ffRun + 1
                    } else {
                        out.write(bytes, scanStart, markerStart - scanStart)
                        index = markerStart
                        foundNextMarker = true
                        break
                    }
                }
                if (!foundNextMarker) return null
            }
        }
        return if (sawEoi) out.toByteArray() else null
    }

    private fun isKeptJpegMarker(marker: Int): Boolean = when (marker) {
        JPEG_APP0,
        JPEG_DQT,
        JPEG_DHT,
        JPEG_DRI,
        JPEG_SOS,
        in 0xC0..0xC3,
        in 0xC5..0xC7,
        in 0xC9..0xCB,
        in 0xCD..0xCF,
        -> true
        else -> false
    }

    private const val JPEG_PREFIX = 0xFF
    private const val JPEG_SOI = 0xD8
    private const val JPEG_EOI = 0xD9
    private const val JPEG_SOS = 0xDA
    private const val JPEG_DQT = 0xDB
    private const val JPEG_DRI = 0xDD
    private const val JPEG_DHT = 0xC4
    private const val JPEG_COM = 0xFE
    private const val JPEG_TEM = 0x01
    private const val JPEG_RST0 = 0xD0
    private const val JPEG_RST7 = 0xD7
    private const val JPEG_APP0 = 0xE0
    private const val JPEG_APP1 = 0xE1
    private const val JPEG_APP15 = 0xEF
}
