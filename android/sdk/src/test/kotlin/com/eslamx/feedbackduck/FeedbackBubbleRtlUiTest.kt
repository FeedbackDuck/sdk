package com.eslamx.feedbackduck

import android.app.Application
import android.content.Context
import android.graphics.RectF
import android.view.MotionEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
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
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.GraphicsMode

/**
 * Floating bubble placement, drag direction, snapping, tap gating, and hit-bounds in RTL and LTR
 * layouts (FeedbackDuck/sdk#41).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FeedbackBubbleRtlUiTest {
    @get:Rule
    val composeRule = createComposeRule()

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        File(context.noBackupFilesDir, "feedback-duck").deleteRecursively()
        FeedbackDuck.resetForTesting()
        runBlocking {
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(
                    endpoint = TEST_ENDPOINT,
                    appId = "demo-android",
                    appName = "Demo",
                    bubble = FeedbackDuckTrigger.On,
                    shake = FeedbackDuckTrigger.Off,
                ),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
            ).join()
        }
        // Clear any pending started activity from prior tests.
        Shadows.shadowOf(context as Application).clearNextStartedActivities()
    }

    @After
    fun tearDown() {
        FeedbackDuck.resetForTesting()
    }

    private fun mountBubble(
        direction: LayoutDirection,
        initialPosition: BubblePosition? = null,
    ): MountedBubble {
        if (initialPosition != null) {
            FeedbackDuck.currentPrefs()!!.setBubblePosition(initialPosition)
        }
        val reportedBounds = RectF()
        var reportedVisible = false
        var densityScale = 1f
        val strings = FeedbackDuckStrings(context.applicationContext, "Demo", emptyMap())
        composeRule.setContent {
            densityScale = LocalDensity.current.density
            CompositionLocalProvider(
                LocalFeedbackDuckStrings provides strings,
                LocalLayoutDirection provides direction,
            ) {
                Box(
                    modifier = Modifier
                        .size(CONTAINER_WIDTH_DP.dp, CONTAINER_HEIGHT_DP.dp)
                        .semantics { testTag = "bubble.container" },
                ) {
                    FeedbackDuckOverlayContent(
                        darkTheme = false,
                        overlayContext = context,
                        onBubbleBoundsChanged = { left, top, right, bottom, visible ->
                            reportedVisible = visible
                            if (visible) {
                                reportedBounds.set(left, top, right, bottom)
                            } else {
                                reportedBounds.setEmpty()
                            }
                        },
                    )
                }
            }
        }
        composeRule.waitForIdle()
        return MountedBubble(
            density = densityScale,
            reportedBounds = reportedBounds,
            isReportedVisible = { reportedVisible },
        )
    }

    private fun bubbleBoundsPx(): Rect =
        composeRule.onNodeWithTag("feedback.bubble").fetchSemanticsNode().boundsInRoot

    private fun containerBoundsPx(): Rect =
        composeRule.onNodeWithTag("bubble.container").fetchSemanticsNode().boundsInRoot

    @Test
    fun rtlDefaultTrailingPositionRendersOnPhysicalLeftEdge() {
        val mounted = mountBubble(
            direction = LayoutDirection.Rtl,
            initialPosition = BubblePosition(isTrailing = true),
        )
        val container = containerBoundsPx()
        val bubble = bubbleBoundsPx()
        val expectedLeft = container.left + 12f * mounted.density

        assertEquals(
            "In RTL, trailing default position must rest on physical left edge",
            expectedLeft,
            bubble.left,
            2f,
        )
        assertTrue(mounted.isReportedVisible())
        assertEquals(bubble.left, mounted.reportedBounds.left, 2f)
        assertEquals(bubble.right, mounted.reportedBounds.right, 2f)

        val overlayContainer = FeedbackDuckOverlayContainer(context)
        overlayContainer.updateBubbleBounds(
            left = mounted.reportedBounds.left,
            top = mounted.reportedBounds.top,
            right = mounted.reportedBounds.right,
            bottom = mounted.reportedBounds.bottom,
            visible = true,
        )
        assertTrue(overlayContainer.isPointInBubbleForTesting(bubble.center.x, bubble.center.y))
        val mirroredRightX = container.right - 24f * mounted.density
        assertFalse(overlayContainer.isPointInBubbleForTesting(mirroredRightX, bubble.center.y))
        val passThroughDown = MotionEvent.obtain(0L, 0L, MotionEvent.ACTION_DOWN, mirroredRightX, bubble.center.y, 0)
        assertFalse(overlayContainer.dispatchTouchEvent(passThroughDown))
        passThroughDown.recycle()
    }

    @Test
    fun rtlDragRightMovesBubbleRightAndSnapsToRightEdge() {
        val mounted = mountBubble(
            direction = LayoutDirection.Rtl,
            initialPosition = BubblePosition(isTrailing = true),
        )
        val container = containerBoundsPx()
        val start = bubbleBoundsPx()
        val expectedRightEdgeLeft = container.right - (12f + BubbleMarkMetrics.BUBBLE_DIAMETER_DP) * mounted.density

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            down(center)
            repeat(4) { moveBy(Offset(x = 25f * mounted.density, y = 0f)) }
        }
        composeRule.waitForIdle()

        val mid = bubbleBoundsPx()
        assertTrue(
            "Dragging right in RTL must move bubble right (start=${start.left}, mid=${mid.left})",
            mid.left > start.left + 40f * mounted.density,
        )

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            repeat(6) { moveBy(Offset(x = 30f * mounted.density, y = 0f)) }
            up()
        }
        composeRule.waitForIdle()

        val snapped = bubbleBoundsPx()
        assertEquals(
            "Releasing on physical right side in RTL must snap to physical right edge",
            expectedRightEdgeLeft,
            snapped.left,
            2f,
        )
        assertFalse(
            "Physical right edge in RTL corresponds to leading (isTrailing = false)",
            FeedbackDuck.currentPrefs()!!.bubblePosition().isTrailing,
        )
        assertEquals(snapped.left, mounted.reportedBounds.left, 2f)
        assertNull(
            "Dragging must not open the feedback form",
            Shadows.shadowOf(context as Application).nextStartedActivity,
        )
    }

    @Test
    fun rtlDragLeftFromRightEdgeMovesBubbleLeftAndSnapsToLeftEdge() {
        val mounted = mountBubble(
            direction = LayoutDirection.Rtl,
            initialPosition = BubblePosition(isTrailing = false),
        )
        val container = containerBoundsPx()
        val start = bubbleBoundsPx()
        val expectedLeftEdge = container.left + 12f * mounted.density
        val expectedRightEdgeLeft = container.right - (12f + BubbleMarkMetrics.BUBBLE_DIAMETER_DP) * mounted.density

        assertEquals(
            "In RTL, leading position (isTrailing = false) must start on physical right edge",
            expectedRightEdgeLeft,
            start.left,
            2f,
        )

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            down(center)
            repeat(4) { moveBy(Offset(x = -25f * mounted.density, y = 0f)) }
        }
        composeRule.waitForIdle()

        val mid = bubbleBoundsPx()
        assertTrue(
            "Dragging left in RTL must move bubble left (start=${start.left}, mid=${mid.left})",
            mid.left < start.left - 40f * mounted.density,
        )

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            repeat(6) { moveBy(Offset(x = -30f * mounted.density, y = 0f)) }
            up()
        }
        composeRule.waitForIdle()

        val snapped = bubbleBoundsPx()
        assertEquals(
            "Releasing on physical left side in RTL must snap to physical left edge",
            expectedLeftEdge,
            snapped.left,
            2f,
        )
        assertTrue(
            "Physical left edge in RTL corresponds to trailing (isTrailing = true)",
            FeedbackDuck.currentPrefs()!!.bubblePosition().isTrailing,
        )
        assertEquals(snapped.left, mounted.reportedBounds.left, 2f)
        assertNull(
            "Dragging must not open the feedback form",
            Shadows.shadowOf(context as Application).nextStartedActivity,
        )
    }

    @Test
    fun rtlVerticalDragMidScreenMovesBubbleWithoutOpeningForm() {
        val mounted = mountBubble(
            direction = LayoutDirection.Rtl,
            initialPosition = BubblePosition(isTrailing = true, verticalFraction = 0.55f),
        )
        val start = bubbleBoundsPx()

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            down(center)
            moveBy(Offset(x = 0f, y = -20f * mounted.density))
        }
        composeRule.waitForIdle()
        repeat(4) {
            composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
                moveBy(Offset(x = 0f, y = -20f * mounted.density))
            }
            composeRule.waitForIdle()
        }
        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            up()
        }
        composeRule.waitForIdle()

        val ended = bubbleBoundsPx()
        assertTrue(
            "Dragging upward must move bubble upward (start=${start.top}, ended=${ended.top})",
            ended.top < start.top - 40f * mounted.density,
        )
        assertNull(
            "Releasing a vertical mid-screen drag must not trigger tap to open the form",
            Shadows.shadowOf(context as Application).nextStartedActivity,
        )
    }

    @Test
    fun rtlTapWithoutDragOpensForm() {
        mountBubble(
            direction = LayoutDirection.Rtl,
            initialPosition = BubblePosition(isTrailing = true),
        )

        composeRule.onNodeWithTag("feedback.bubble").performClick()
        composeRule.waitForIdle()

        assertNotNull(
            "A clean tap in RTL must open the feedback form",
            Shadows.shadowOf(context as Application).nextStartedActivity,
        )
    }

    @Test
    fun ltrRestingDragAndSnapStayUnchanged() {
        val mounted = mountBubble(
            direction = LayoutDirection.Ltr,
            initialPosition = BubblePosition(isTrailing = true),
        )
        val container = containerBoundsPx()
        val expectedLeftEdge = container.left + 12f * mounted.density
        val expectedRightEdgeLeft = container.right - (12f + BubbleMarkMetrics.BUBBLE_DIAMETER_DP) * mounted.density

        val start = bubbleBoundsPx()
        assertEquals(expectedRightEdgeLeft, start.left, 2f)

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            down(center)
            repeat(4) { moveBy(Offset(x = -25f * mounted.density, y = 0f)) }
        }
        composeRule.waitForIdle()

        val mid = bubbleBoundsPx()
        assertTrue(
            "Dragging left in LTR must move bubble left (start=${start.left}, mid=${mid.left})",
            mid.left < start.left - 40f * mounted.density,
        )

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            repeat(6) { moveBy(Offset(x = -30f * mounted.density, y = 0f)) }
            up()
        }
        composeRule.waitForIdle()

        val leftSnapped = bubbleBoundsPx()
        assertEquals(expectedLeftEdge, leftSnapped.left, 2f)
        assertFalse(FeedbackDuck.currentPrefs()!!.bubblePosition().isTrailing)

        composeRule.onNodeWithTag("feedback.bubble").performTouchInput {
            down(center)
            repeat(10) { moveBy(Offset(x = 30f * mounted.density, y = 0f)) }
            up()
        }
        composeRule.waitForIdle()

        val rightSnapped = bubbleBoundsPx()
        assertEquals(expectedRightEdgeLeft, rightSnapped.left, 2f)
        assertTrue(FeedbackDuck.currentPrefs()!!.bubblePosition().isTrailing)
        assertNull(
            "Dragging in LTR must not open the feedback form",
            Shadows.shadowOf(context as Application).nextStartedActivity,
        )
    }

    private data class MountedBubble(
        val density: Float,
        val reportedBounds: RectF,
        val isReportedVisible: () -> Boolean,
    )

    companion object {
        private const val CONTAINER_WIDTH_DP = 320f
        private const val CONTAINER_HEIGHT_DP = 470f
    }
}
