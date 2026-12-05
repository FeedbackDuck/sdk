package com.eslamx.feedbackduck

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BubbleSnapMathTest {
    private val defaultBounds = BubbleSnapBounds(
        containerWidthPx = 400f,
        containerHeightPx = 800f,
        bubbleSizePx = 52f,
        edgeMarginPx = 12f,
        topSafePx = 40f,
        bottomSafePx = 20f,
        bottomInsetPx = 100f,
        isRtl = false,
    )

    @Test
    fun defaultPositionStartsAtTrailingEdgeAndFiftyFivePercentHeight() {
        val (x, y) = BubbleSnapMath.resolveOffset(BubblePosition(), defaultBounds)
        // Right edge: 400 - 12 - 52 = 336
        assertEquals(336f, x, 0.01f)
        // 800 * 0.55 - 26 = 414
        assertEquals(414f, y, 0.01f)
    }

    @Test
    fun rtlTrailingStartsOnLeftEdge() {
        val rtlBounds = defaultBounds.copy(isRtl = true)
        val (x, _) = BubbleSnapMath.resolveOffset(BubblePosition(isTrailing = true), rtlBounds)
        assertEquals(12f, x, 0.01f)
    }

    @Test
    fun releaseSnapsToNearestSideEdgeAndClampsVerticalBounds() {
        // Near left edge and above top safe area (minTop = 40 + 12 = 52)
        val leftTop = BubbleSnapMath.snapOnRelease(currentXPx = 60f, currentYPx = 0f, bounds = defaultBounds)
        assertEquals(12f, leftTop.xPx, 0.01f)
        assertEquals(52f, leftTop.yPx, 0.01f)
        assertFalse(leftTop.position.isTrailing)

        // Near right edge and inside bottom inset (maxTop = 800 - 20 - 100 - 52 = 628)
        val rightBottom = BubbleSnapMath.snapOnRelease(currentXPx = 300f, currentYPx = 760f, bounds = defaultBounds)
        assertEquals(336f, rightBottom.xPx, 0.01f)
        assertEquals(628f, rightBottom.yPx, 0.01f)
        assertTrue(rightBottom.position.isTrailing)
    }

    @Test
    fun ltrStartAndEndSafeInsetsShiftClampAndSnapEdges() {
        val insetBounds = defaultBounds.copy(startSafePx = 44f, endSafePx = 18f, isRtl = false)
        // Left edge = startSafe(44) + margin(12) = 56
        assertEquals(56f, insetBounds.leftEdgeX, 0.01f)
        // Right edge = 400 - endSafe(18) - margin(12) - bubble(52) = 318
        assertEquals(318f, insetBounds.rightEdgeX, 0.01f)

        val clamped = BubbleSnapMath.clampDragOffset(xPx = 10f, yPx = 200f, bounds = insetBounds)
        assertEquals(56f, clamped.first, 0.01f)
        val clampedRight = BubbleSnapMath.clampDragOffset(xPx = 390f, yPx = 200f, bounds = insetBounds)
        assertEquals(318f, clampedRight.first, 0.01f)

        // Midpoint = (56 + 318 + 52) / 2 = 213. Center at 180 + 26 = 206 (< 213) snaps left.
        val snapLeft = BubbleSnapMath.snapOnRelease(currentXPx = 180f, currentYPx = 200f, bounds = insetBounds)
        assertEquals(56f, snapLeft.xPx, 0.01f)
        assertFalse(snapLeft.position.isTrailing)
    }

    @Test
    fun rtlSwapsStartAndEndSafeInsetsAndTrailingDirection() {
        val rtlInsetBounds = defaultBounds.copy(startSafePx = 44f, endSafePx = 18f, isRtl = true)
        // In RTL: left is end (18 + 12 = 30), right is start (400 - 44 - 12 - 52 = 292)
        assertEquals(30f, rtlInsetBounds.leftEdgeX, 0.01f)
        assertEquals(292f, rtlInsetBounds.rightEdgeX, 0.01f)

        // Trailing in RTL resolves to leftEdgeX (30)
        val (trailingX, _) = BubbleSnapMath.resolveOffset(BubblePosition(isTrailing = true), rtlInsetBounds)
        assertEquals(30f, trailingX, 0.01f)

        // Snapping near left edge in RTL records isTrailing = true
        val snapLeft = BubbleSnapMath.snapOnRelease(currentXPx = 20f, currentYPx = 200f, bounds = rtlInsetBounds)
        assertEquals(30f, snapLeft.xPx, 0.01f)
        assertTrue(snapLeft.position.isTrailing)

        // Snapping near right edge in RTL records isTrailing = false
        val snapRight = BubbleSnapMath.snapOnRelease(currentXPx = 350f, currentYPx = 200f, bounds = rtlInsetBounds)
        assertEquals(292f, snapRight.xPx, 0.01f)
        assertFalse(snapRight.position.isTrailing)
    }

    @Test
    fun bubbleMarkMetricsSizeMarkToThirtyDpWithOpticalCentering() {
        assertEquals(52f, BubbleMarkMetrics.BUBBLE_DIAMETER_DP, 0.01f)
        val visibleWidthDp = BubbleMarkMetrics.MARK_BOX_SIZE_DP * (420f / 512f)
        assertEquals(30f, visibleWidthDp, 0.2f)
        assertTrue(BubbleMarkMetrics.MARK_OFFSET_X_DP < 0f)
        assertTrue(BubbleMarkMetrics.MARK_OFFSET_Y_DP > 0f)
        assertEquals(-0.7f, BubbleMarkMetrics.MARK_OFFSET_X_DP, 0.01f)
        assertEquals(0.55f, BubbleMarkMetrics.MARK_OFFSET_Y_DP, 0.01f)
    }
}
