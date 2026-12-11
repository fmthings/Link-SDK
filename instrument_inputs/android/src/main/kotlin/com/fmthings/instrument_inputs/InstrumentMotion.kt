package com.fmthings.instrument_inputs

import android.app.Activity
import android.content.pm.PackageManager
import android.hardware.*
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Process
import io.flutter.plugin.common.*
import kotlin.math.*

internal class InstrumentMotion(private val activity: Activity, messenger: BinaryMessenger) {
    private val sensors = activity.getSystemService(SensorManager::class.java)
    private val rotation = sensors?.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
        ?: sensors?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private val gyro = sensors?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val capabilities = MethodChannel(messenger, "fm_link/instrument_inputs")
    private val inputs = listOf(
        MotionInput(messenger, "orbit_motion", rotation, false),
        MotionInput(messenger, "shaker_motion", gyro, true)
    )

    init {
        capabilities.setMethodCallHandler { call, result ->
            if (call.method != "available") result.notImplemented()
            else result.success(buildList {
                if (rotation != null) add("Orbit")
                if (gyro != null) add("Shaker")
                if (activity.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE)) add("Flute")
            })
        }
    }

    fun stop() = inputs.forEach { it.onCancel(null) }
    fun dispose() {
        stop()
        inputs.forEach { it.channel.setStreamHandler(null) }
        capabilities.setMethodCallHandler(null)
    }

    private inner class MotionInput(messenger: BinaryMessenger, name: String, val sensor: Sensor?, val shaker: Boolean)
        : EventChannel.StreamHandler, SensorEventListener {
        val channel = EventChannel(messenger, "fm_link/$name")
        private var sink: EventChannel.EventSink? = null
        private var audio: ShakerSound? = null
        private var direction: DoubleArray? = null
        private var lastLevel = 0
        private val q = FloatArray(4)

        init { channel.setStreamHandler(this) }

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            onCancel(null)
            if (sensor == null || sensors?.registerListener(this, sensor, if (shaker) 8333 else 16667) != true) {
                events.error("unavailable", "Motion sensor unavailable.", null)
                return
            }
            sink = events
            if (shaker) audio = runCatching { ShakerSound() }.getOrNull()
        }

        override fun onSensorChanged(event: SensorEvent) {
            val events = sink ?: return
            if (!shaker) {
                SensorManager.getQuaternionFromVector(q, event.values)
                val display = activity.windowManager.defaultDisplay.rotation
                val left = display < 2
                // Normalize natural-landscape tablets to the portrait device axes expected by Orbit.
                val half = (display * 90 - (if (left) 90 else -90)) * PI / 360
                val s = sin(half); val c = cos(half)
                events.success(listOf(q[1]*c + q[2]*s, q[2]*c - q[1]*s, q[3]*c + q[0]*s,
                    q[0]*c - q[3]*s, event.timestamp / 1e9, left))
                return
            }
            val (x, y, z) = event.values
            val speed = sqrt((x*x + y*y + z*z).toDouble())
            var accent = false
            if (speed <= 0.28) direction = null
            else if (speed >= 0.65) {
                val old = direction
                accent = old == null || (x*old[0] + y*old[1] + z*old[2]) / speed < -0.35
                if (accent) direction = doubleArrayOf(x/speed, y/speed, z/speed)
            }
            val level = if (direction == null) 0.0 else ((speed - 0.28) / 7).coerceIn(0.0, 1.0)
            audio?.update(sqrt(level), accent)
            val gate = ceil(level * 32).toInt()
            if (gate != lastLevel) { lastLevel = gate; events.success(gate) }
        }
        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        override fun onCancel(arguments: Any?) {
            sensors?.unregisterListener(this)
            sink = null
            audio?.stop()
            audio = null
            direction = null
            lastLevel = 0
        }
    }
}

private class ShakerSound {
    @Volatile private var playing = true
    @Volatile private var target = 0.0
    @Volatile private var stroke = 0
    private val rate = 48000
    private val track = AudioTrack(AudioManager.STREAM_MUSIC, rate, AudioFormat.CHANNEL_OUT_MONO,
        AudioFormat.ENCODING_PCM_16BIT, maxOf(960, AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO,
        AudioFormat.ENCODING_PCM_16BIT)), AudioTrack.MODE_STREAM)

    init {
        Thread({
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
                track.play()
                val buffer = ShortArray(240)
                var previous = 0
                var envelope = 0.0; var accent = 0.0
                var fast = 0.0; var slow = 0.0; var grain = 0.0
                var random = 0x71a3482b
                while (playing) {
                    val level = target
                    val next = stroke
                    if (previous != next) { previous = next; accent = 1.0 }
                    if (level == 0.0) accent = 0.0
                    for (i in buffer.indices) {
                        envelope += (level - envelope) * .012
                        accent *= .9978
                        random = 1664525 * random + 1013904223
                        val noise = random / 2147483648.0
                        fast += (noise - fast) * .44
                        slow += (noise - slow) * .07
                        if (envelope > .0001 && noise > 1 - envelope * .025) grain = 1.0
                        grain *= .986
                        buffer[i] = ((fast - slow) * envelope * (.18 + .56*grain + .37*accent) * 32767)
                            .toInt().coerceIn(-32768, 32767).toShort()
                    }
                    if (track.write(buffer, 0, buffer.size) < 0) break
                }
            } catch (_: IllegalStateException) { /* Audio route was lost. */ }
            finally { track.release() }
        }, "Shaker audio").start()
    }
    fun update(level: Double, accent: Boolean) { target = level; if (accent) stroke++ }
    fun stop() { playing = false }
}
