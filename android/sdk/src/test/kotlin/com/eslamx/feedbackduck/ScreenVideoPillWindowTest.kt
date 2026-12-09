package com.eslamx.feedbackduck

import android.os.Looper
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.savedstate.findViewTreeSavedStateRegistryOwner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.GraphicsMode

/**
 * The stop pill lives in its own PopupWindow. Compose resolves the window recomposer from the
 * popup root view, so that root must carry the ViewTree owners (FeedbackDuck/sdk#19).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenVideoPillWindowTest {
    @Test
    fun showAttachesPillContentAndDismissRemovesRootOwners() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val pill = ScreenVideoPillWindow(
            activity = activity,
            darkTheme = false,
            theme = FeedbackDuckTheme.Default,
            startedAtMillis = SystemClock.elapsedRealtime(),
            clock = SystemClock::elapsedRealtime,
            stopLabel = "Stop",
            recordingLabel = "Recording",
            onStop = {},
        )

        pill.show()
        // The first traversal attaches the ComposeView. Without owners on the popup root this
        // throws IllegalStateException: ViewTreeLifecycleOwner not found from PopupDecorView.
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        val compose = pill.composeViewForTesting()
        assertNotNull(compose)
        assertTrue(compose!!.isAttachedToWindow)
        assertTrue(compose.hasComposition)
        val root = compose.rootView
        val owners = pill.ownersForTesting()
        assertNotNull(owners)
        assertSame(owners, root.findViewTreeLifecycleOwner())
        assertSame(owners, root.findViewTreeSavedStateRegistryOwner())
        assertEquals(Lifecycle.State.RESUMED, owners!!.lifecycle.currentState)

        pill.dismiss()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(root.findViewTreeLifecycleOwner())
        assertNull(root.findViewTreeSavedStateRegistryOwner())
        assertEquals(Lifecycle.State.DESTROYED, owners.lifecycle.currentState)
        assertFalse(compose.hasComposition)
        assertNull(pill.composeViewForTesting())
    }

    @Test
    fun dismissWithoutShowIsANoOp() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val pill = ScreenVideoPillWindow(
            activity = controller.get(),
            darkTheme = false,
            theme = FeedbackDuckTheme.Default,
            startedAtMillis = SystemClock.elapsedRealtime(),
            clock = SystemClock::elapsedRealtime,
            stopLabel = "Stop",
            recordingLabel = "Recording",
            onStop = {},
        )

        pill.dismiss()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(pill.composeViewForTesting())
        assertNull(pill.ownersForTesting())
    }

    @Test
    fun reShowAfterDismissInstallsFreshOwners() {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val pill = ScreenVideoPillWindow(
            activity = controller.get(),
            darkTheme = false,
            theme = FeedbackDuckTheme.Default,
            startedAtMillis = SystemClock.elapsedRealtime(),
            clock = SystemClock::elapsedRealtime,
            stopLabel = "Stop",
            recordingLabel = "Recording",
            onStop = {},
        )

        pill.show()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        val firstOwners = pill.ownersForTesting()
        assertNotNull(firstOwners)
        pill.dismiss()
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        pill.show()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        val compose = pill.composeViewForTesting()
        assertNotNull(compose)
        assertTrue(compose!!.isAttachedToWindow)
        assertTrue(compose.hasComposition)
        val root = compose.rootView
        val secondOwners = pill.ownersForTesting()
        assertNotNull(secondOwners)
        assertNotSame(firstOwners, secondOwners)
        assertSame(secondOwners, root.findViewTreeLifecycleOwner())
        assertEquals(Lifecycle.State.DESTROYED, firstOwners!!.lifecycle.currentState)

        pill.dismiss()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(root.findViewTreeLifecycleOwner())
        assertEquals(Lifecycle.State.DESTROYED, secondOwners!!.lifecycle.currentState)
    }
}
