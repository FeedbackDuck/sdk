package com.eslamx.feedbackduck

import android.app.Activity
import android.content.Context
import android.graphics.RectF
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.findViewTreeSavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import java.util.WeakHashMap

/**
 * Full-screen transparent overlay container that passes touches outside the floating bubble
 * directly to underlying Flutter, React Native, or Android views.
 */
internal class FeedbackDuckOverlayContainer(context: Context) : FrameLayout(context) {
    private val bubbleBounds = RectF()
    private var isBubbleVisible = false
    private var handlingBubbleTouch = false

    fun updateBubbleBounds(left: Float, top: Float, right: Float, bottom: Float, visible: Boolean) {
        isBubbleVisible = visible
        if (visible) {
            bubbleBounds.set(left, top, right, bottom)
        } else {
            bubbleBounds.setEmpty()
        }
    }

    internal fun isPointInBubbleForTesting(x: Float, y: Float): Boolean =
        isBubbleVisible && !bubbleBounds.isEmpty && bubbleBounds.contains(x, y)

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean = when (ev.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
            val hit = isBubbleVisible && !bubbleBounds.isEmpty && bubbleBounds.contains(ev.x, ev.y)
            handlingBubbleTouch = hit
            if (hit) super.dispatchTouchEvent(ev) else false
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
            if (!handlingBubbleTouch) {
                false
            } else {
                handlingBubbleTouch = false
                super.dispatchTouchEvent(ev)
            }
        }
        else -> if (handlingBubbleTouch) super.dispatchTouchEvent(ev) else false
    }
}

/**
 * Provides LifecycleOwner and SavedStateRegistryOwner for ComposeView when hosted on a plain
 * Activity or FlutterActivity that does not install ViewTree owners on its decor view.
 */
internal class OverlayActivityOwners : LifecycleOwner, SavedStateRegistryOwner {
    private val lifecycleRegistry = LifecycleRegistry(this)
    private val savedStateRegistryController = SavedStateRegistryController.create(this)

    override val lifecycle: Lifecycle
        get() = lifecycleRegistry

    override val savedStateRegistry: SavedStateRegistry
        get() = savedStateRegistryController.savedStateRegistry

    init {
        savedStateRegistryController.performAttach()
        savedStateRegistryController.performRestore(null)
    }

    fun moveToState(targetState: Lifecycle.State) {
        if (lifecycleRegistry.currentState == Lifecycle.State.DESTROYED) return
        lifecycleRegistry.currentState = targetState
    }
}

internal object FeedbackDuckOverlayManager {
    private class AttachedOverlay(
        val container: FeedbackDuckOverlayContainer,
        val composeView: ComposeView,
        val owners: OverlayActivityOwners?,
        val decorRoot: ViewGroup,
        val installedLifecycleOnDecor: Boolean,
        val installedSavedStateOnDecor: Boolean,
    )

    private val attachedOverlays = WeakHashMap<Activity, AttachedOverlay>()

    fun attach(activity: Activity, currentState: Lifecycle.State) {
        if (activity.isFinishing || activity.isDestroyed) return
        val existing = attachedOverlays[activity]
        if (existing != null && existing.container.isAttachedToWindow) return
        if (existing != null) {
            detach(activity)
        }

        val decorRoot = resolveOverlayParent(activity) ?: return
        var installedLifecycleOnDecor = false
        var installedSavedStateOnDecor = false
        var owners: OverlayActivityOwners? = null

        val existingLifecycleOwner = decorRoot.findViewTreeLifecycleOwner()
        val existingSavedStateOwner = decorRoot.findViewTreeSavedStateRegistryOwner()

        if (existingLifecycleOwner == null && existingSavedStateOwner == null &&
            activity is LifecycleOwner && activity is SavedStateRegistryOwner
        ) {
            decorRoot.setViewTreeLifecycleOwner(activity)
            decorRoot.setViewTreeSavedStateRegistryOwner(activity)
        } else if (existingLifecycleOwner == null || existingSavedStateOwner == null) {
            val fallbackOwners = OverlayActivityOwners().apply {
                moveToState(resolveInitialState(activity, currentState, decorRoot))
            }
            owners = fallbackOwners
            if (existingLifecycleOwner == null) {
                decorRoot.setViewTreeLifecycleOwner(fallbackOwners)
                installedLifecycleOnDecor = true
            }
            if (existingSavedStateOwner == null) {
                decorRoot.setViewTreeSavedStateRegistryOwner(fallbackOwners)
                installedSavedStateOnDecor = true
            }
        }

        val container = FeedbackDuckOverlayContainer(activity)
        val composeView = ComposeView(activity).apply {
            consumeWindowInsets = false
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnDetachedFromWindow)
            if (owners != null) {
                setViewTreeLifecycleOwner(owners)
                setViewTreeSavedStateRegistryOwner(owners)
            }
            setContent {
                val configVersion by FeedbackDuck.configVersion.collectAsStateWithLifecycle()
                val strings = remember(configVersion) {
                    FeedbackDuck.currentStrings()
                        ?: FeedbackDuckStrings(activity.applicationContext, "", emptyMap())
                }
                CompositionLocalProvider(LocalFeedbackDuckStrings provides strings) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .semantics { testTagsAsResourceId = true },
                    ) {
                        FeedbackDuckOverlayContent(
                            darkTheme = isSystemInDarkTheme(),
                            overlayContext = activity,
                            onBubbleBoundsChanged = { left, top, right, bottom, visible ->
                                container.updateBubbleBounds(left, top, right, bottom, visible)
                            },
                        )
                    }
                }
            }
        }

        if (owners != null) {
            container.setViewTreeLifecycleOwner(owners)
            container.setViewTreeSavedStateRegistryOwner(owners)
        }
        container.addView(
            composeView,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        decorRoot.addView(
            container,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        attachedOverlays[activity] = AttachedOverlay(
            container = container,
            composeView = composeView,
            owners = owners,
            decorRoot = decorRoot,
            installedLifecycleOnDecor = installedLifecycleOnDecor,
            installedSavedStateOnDecor = installedSavedStateOnDecor,
        )
    }

    fun detach(activity: Activity) {
        val attached = attachedOverlays.remove(activity) ?: return
        attached.composeView.disposeComposition()
        (attached.container.parent as? ViewGroup)?.removeView(attached.container)
        val owners = attached.owners
        if (owners != null) {
            if (attached.installedLifecycleOnDecor && attached.decorRoot.findViewTreeLifecycleOwner() === owners) {
                attached.decorRoot.setViewTreeLifecycleOwner(null)
            }
            if (attached.installedSavedStateOnDecor &&
                attached.decorRoot.findViewTreeSavedStateRegistryOwner() === owners
            ) {
                attached.decorRoot.setViewTreeSavedStateRegistryOwner(null)
            }
            owners.moveToState(Lifecycle.State.DESTROYED)
        }
    }

    fun onActivityLifecycleStateChanged(activity: Activity, state: Lifecycle.State) {
        val attached = attachedOverlays[activity] ?: return
        if (state == Lifecycle.State.DESTROYED) {
            detach(activity)
        } else {
            attached.owners?.moveToState(state)
        }
    }

    fun isAttached(activity: Activity): Boolean = attachedOverlays.containsKey(activity)

    internal fun containerForTesting(activity: Activity): FeedbackDuckOverlayContainer? =
        attachedOverlays[activity]?.container

    internal fun composeViewForTesting(activity: Activity): ComposeView? =
        attachedOverlays[activity]?.composeView

    internal fun ownersForTesting(activity: Activity): OverlayActivityOwners? =
        attachedOverlays[activity]?.owners

    fun resetForTesting() {
        val activities = attachedOverlays.keys.toList()
        activities.forEach(::detach)
        attachedOverlays.clear()
    }

    private fun resolveOverlayParent(activity: Activity): ViewGroup? =
        (activity.window?.decorView as? ViewGroup)
            ?: (activity.findViewById<View>(android.R.id.content)?.parent as? ViewGroup)

    private fun resolveInitialState(
        activity: Activity,
        trackedState: Lifecycle.State,
        decorRoot: ViewGroup,
    ): Lifecycle.State {
        if (activity is LifecycleOwner) {
            val ownerState = activity.lifecycle.currentState
            if (ownerState != Lifecycle.State.INITIALIZED) return ownerState
        }
        if (trackedState != Lifecycle.State.INITIALIZED) return trackedState
        return if (decorRoot.isAttachedToWindow) Lifecycle.State.STARTED else Lifecycle.State.CREATED
    }
}
