package com.eslamx.feedbackduck

import android.hardware.SensorManager
import org.junit.Assert.assertEquals
import org.junit.Test

class FeedbackDuckShakeDetectorTest {
    @Test
    fun requiresTwoPeaksWithinOneSecondAndEnforcesDebounce() {
        var now = 0L
        var shakes = 0
        val detector = FeedbackDuckShakeDetector(
            sensorManager = null,
            onShake = { shakes += 1 },
            clock = { now },
        )
        val highG = 2.8f * SensorManager.GRAVITY_EARTH

        // Single peak does not fire
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(0, shakes)

        // Too soon (20 ms): still part of first impulse
        now = 20L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(0, shakes)

        // Second peak within 1 s (250 ms): fires
        now = 250L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(1, shakes)

        // During 1.5 s debounce window: ignored
        now = 1_000L
        detector.onAccelerationSample(highG, 0f, 0f)
        now = 1_400L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(1, shakes)

        // After debounce window, two peaks > 1 s apart do not fire until second pair within 1 s
        now = 2_000L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(1, shakes)

        now = 3_200L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(1, shakes)

        now = 3_400L
        detector.onAccelerationSample(highG, 0f, 0f)
        assertEquals(2, shakes)
    }
}
