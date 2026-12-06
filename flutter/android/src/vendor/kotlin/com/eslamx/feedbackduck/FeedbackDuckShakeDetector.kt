package com.eslamx.feedbackduck

import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock
import kotlin.math.sqrt

/**
 * Detects a phone shake (2 peaks >= 2.7 g within 1 s, 1.5 s debounce).
 * Register only while the host lifecycle is RESUMED.
 */
internal class FeedbackDuckShakeDetector(
    private val sensorManager: SensorManager?,
    private val onShake: () -> Unit,
    private val thresholdMps2: Float = DEFAULT_THRESHOLD_G * SensorManager.GRAVITY_EARTH,
    private val peakWindowMillis: Long = DEFAULT_PEAK_WINDOW_MILLIS,
    private val minPeakGapMillis: Long = DEFAULT_MIN_PEAK_GAP_MILLIS,
    private val debounceMillis: Long = DEFAULT_DEBOUNCE_MILLIS,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) : SensorEventListener {
    @Volatile
    private var registered = false
    private var lastPeakAt = -peakWindowMillis
    private var lastShakeAt = -debounceMillis

    /** Return true when the device has an accelerometer and the listener is active. */
    @Synchronized
    fun start(): Boolean {
        if (registered) return true
        val manager = sensorManager ?: return false
        val sensor = manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return false
        lastPeakAt = -peakWindowMillis
        lastShakeAt = -debounceMillis
        registered = manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        return registered
    }

    @Synchronized
    fun stop() {
        if (!registered) return
        sensorManager?.unregisterListener(this)
        registered = false
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!registered || event.sensor.type != Sensor.TYPE_ACCELEROMETER) return
        onAccelerationSample(event.values[0], event.values[1], event.values[2])
    }

    internal fun onAccelerationSample(x: Float, y: Float, z: Float) {
        val magnitude = sqrt(x * x + y * y + z * z)
        if (magnitude < thresholdMps2) return
        val now = clock()
        if (now - lastShakeAt < debounceMillis) return
        val elapsedSinceFirstPeak = now - lastPeakAt
        if (lastPeakAt >= 0L && elapsedSinceFirstPeak in minPeakGapMillis..peakWindowMillis) {
            lastPeakAt = -peakWindowMillis
            lastShakeAt = now
            onShake()
        } else if (lastPeakAt < 0L || elapsedSinceFirstPeak > peakWindowMillis) {
            lastPeakAt = now
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    companion object {
        const val DEFAULT_THRESHOLD_G = 2.7f
        const val DEFAULT_PEAK_WINDOW_MILLIS = 1_000L
        const val DEFAULT_MIN_PEAK_GAP_MILLIS = 80L
        const val DEFAULT_DEBOUNCE_MILLIS = 1_500L
    }
}
