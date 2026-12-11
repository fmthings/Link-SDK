package com.fmthings.instrument_inputs

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.media.*
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.*
import kotlin.math.*

internal class FluteBreathHost(private val activity: Activity, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    companion object { const val PERMISSION_CODE = 4733 }
    private val channel = EventChannel(messenger, "fm_link/flute_breath")
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    @Volatile private var recorder: AudioRecord? = null
    private var asking = false

    init { channel.setStreamHandler(this) }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        sink = events
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) start()
        else if (!asking) {
            events.success(listOf(0.0, "permission"))
            asking = true
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_CODE)
        }
    }
    fun permissionResult() {
        asking = false
        if (sink == null || recorder != null) return
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) start()
        else sink?.success(listOf(0.0, "denied"))
    }

    @SuppressLint("MissingPermission")
    private fun start() {
        val rate = 48000
        val size = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        try {
            check(size > 0)
            val audio = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT, maxOf(size, rate / 10 * 2))
            try {
                val manager = activity.getSystemService(AudioManager::class.java)
                val mic = manager?.getDevices(AudioManager.GET_DEVICES_INPUTS)?.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BUILTIN_MIC
                }
                check(mic != null && audio.setPreferredDevice(mic))
                audio.startRecording()
                check(audio.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            } catch (e: Exception) { audio.release(); throw e }
            recorder = audio
            Thread({ capture(audio, rate) }, "Flute capture").start()
        } catch (_: Exception) { sink?.success(listOf(0.0, "unavailable")) }
    }

    private fun capture(audio: AudioRecord, rate: Int) {
        val pcm = ShortArray(rate / 50)
        val detector = BreathDetector(rate)
        var last: List<Any>? = null
        var lastSent = 0L
        try {
            while (recorder === audio) {
                var count = 0
                while (count < pcm.size && recorder === audio) {
                    val read = audio.read(pcm, count, pcm.size - count)
                    if (read <= 0) return
                    count += read
                }
                if (recorder !== audio || audio.routedDevice?.type != AudioDeviceInfo.TYPE_BUILTIN_MIC) return
                val reading = detector.measure(pcm)
                val now = android.os.SystemClock.elapsedRealtime()
                if (reading != last || now - lastSent >= 250) {
                    main.post { if (recorder === audio) sink?.success(reading) }
                    last = reading
                    lastSent = now
                }
            }
        } catch (_: IllegalStateException) {
            // A recorder can become invalid when its input route disappears.
        } finally {
            synchronized(audio) { audio.release() }
            main.post {
                if (recorder === audio) { recorder = null; sink?.success(listOf(0.0, "interrupted")) }
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        val old = recorder ?: return
        recorder = null
        synchronized(old) { runCatching { old.stop() } }
    }
    fun dispose() { onCancel(null); channel.setStreamHandler(null) }
}

/** 20 ms windows, half-second room calibration and periodic voice suppression, as on iOS. */
private class BreathDetector(rate: Int) {
    private val stride = maxOf(1, rate / 6000)
    private val band = DoubleArray((rate / 50 + stride - 1) / stride)
    private val lags = maxOf(2, rate / stride / 370)..minOf(band.size / 2, rate / stride / 85)
    private val highPass = 1 - exp(-2 * PI * 70 / rate)
    private val lowPass = 1 - exp(-2 * PI * 4200 / rate)
    private val voicePass = 1 - exp(-2 * PI * 1500 / rate)
    private var dc = 0.0; private var filtered = 0.0; private var voiced = 0.0
    private var countdown = 25
    private var calibration = 0.0
    private var floor = -62.0
    private var envelope = 0.0

    fun measure(pcm: ShortArray): List<Any> {
        var power = 0.0
        for (i in pcm.indices) {
            val v = pcm[i] / 32768.0
            dc += highPass * (v - dc)
            filtered += lowPass * (v - dc - filtered)
            voiced += voicePass * (filtered - voiced)
            power += filtered * filtered
            if (i % stride == 0) band[i / stride] = voiced
        }
        val mean = power / pcm.size
        if (countdown > 0) {
            calibration += mean
            if (--countdown == 0) floor = (10 * log10(maxOf(1e-12, calibration / 25))).coerceIn(-80.0, -30.0)
            return listOf(0.0, "calibrating")
        }
        val db = 10 * log10(maxOf(1e-12, mean))
        var peak = 0.0
        if (db > floor + 4) for (lag in lags) {
            var product = 0.0; var a = 0.0; var b = 0.0
            for (i in lag until band.size) {
                product += band[i] * band[i-lag]
                a += band[i] * band[i]
                b += band[i-lag] * band[i-lag]
            }
            peak = maxOf(peak, product / sqrt(maxOf(1e-20, a*b)))
        }
        val tonal = ((peak - .45) / .45).coerceIn(0.0, 1.0)
        val signal = maxOf(0.0, (db - maxOf(-64.0, floor + 7)) / 32) * .7 * (1 - .98 * tonal)
        val target = ((signal - .10) / .90).coerceIn(0.0, 1.0)
        if (db < floor + 4) floor += .015 * (maxOf(-80.0, db) - floor)
        envelope += (1 - exp(-20.0 / (if (target > envelope) 25 else 140))) * (target - envelope)
        if (target == 0.0 && envelope < .003) envelope = 0.0
        return listOf(envelope, "ready")
    }
}
