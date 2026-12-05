package com.eslamx.feedbackduck

internal object BubbleMarkMetrics {
    const val BUBBLE_DIAMETER_DP = 52f
    const val MARK_BOX_SIZE_DP = 36.5f
    const val MARK_OFFSET_X_DP = -0.7f
    const val MARK_OFFSET_Y_DP = 0.55f
}

internal data class BubbleSnapBounds(
    val containerWidthPx: Float,
    val containerHeightPx: Float,
    val bubbleSizePx: Float,
    val edgeMarginPx: Float,
    val topSafePx: Float,
    val bottomSafePx: Float,
    val bottomInsetPx: Float,
    val isRtl: Boolean,
    val startSafePx: Float = 0f,
    val endSafePx: Float = 0f,
) {
    val leftSafePx: Float
        get() = if (isRtl) endSafePx else startSafePx

    val rightSafePx: Float
        get() = if (isRtl) startSafePx else endSafePx

    val leftEdgeX: Float
        get() = leftSafePx + edgeMarginPx

    val rightEdgeX: Float
        get() = (containerWidthPx - rightSafePx - edgeMarginPx - bubbleSizePx).coerceAtLeast(leftEdgeX)

    val minTopY: Float
        get() = topSafePx + edgeMarginPx

    val maxTopY: Float
        get() = (containerHeightPx - bottomSafePx - bottomInsetPx - bubbleSizePx).coerceAtLeast(minTopY)
}

internal data class BubbleSnapResult(
    val xPx: Float,
    val yPx: Float,
    val position: BubblePosition,
)

internal object BubbleSnapMath {
    fun resolveOffset(position: BubblePosition, bounds: BubbleSnapBounds): Pair<Float, Float> {
        val isRightSide = if (bounds.isRtl) !position.isTrailing else position.isTrailing
        val x = if (isRightSide) bounds.rightEdgeX else bounds.leftEdgeX
        val rawTop = bounds.containerHeightPx * position.verticalFraction - bounds.bubbleSizePx / 2f
        val y = rawTop.coerceIn(bounds.minTopY, bounds.maxTopY)
        return x to y
    }

    fun clampDragOffset(xPx: Float, yPx: Float, bounds: BubbleSnapBounds): Pair<Float, Float> {
        val clampedX = xPx.coerceIn(bounds.leftEdgeX, bounds.rightEdgeX)
        val clampedY = yPx.coerceIn(bounds.minTopY, bounds.maxTopY)
        return clampedX to clampedY
    }

    fun snapOnRelease(currentXPx: Float, currentYPx: Float, bounds: BubbleSnapBounds): BubbleSnapResult {
        val centerX = currentXPx + bounds.bubbleSizePx / 2f
        val midpointX = (bounds.leftEdgeX + bounds.rightEdgeX + bounds.bubbleSizePx) / 2f
        val isRightSide = centerX >= midpointX
        val snappedX = if (isRightSide) bounds.rightEdgeX else bounds.leftEdgeX
        val snappedY = currentYPx.coerceIn(bounds.minTopY, bounds.maxTopY)
        val isTrailing = if (bounds.isRtl) !isRightSide else isRightSide
        val fraction = if (bounds.containerHeightPx > 0f) {
            ((snappedY + bounds.bubbleSizePx / 2f) / bounds.containerHeightPx).coerceIn(0f, 1f)
        } else {
            BubblePosition.DEFAULT_VERTICAL_FRACTION
        }
        return BubbleSnapResult(
            xPx = snappedX,
            yPx = snappedY,
            position = BubblePosition(isTrailing = isTrailing, verticalFraction = fraction),
        )
    }
}
