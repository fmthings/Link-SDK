package com.fmthings.instrument_inputs

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.Looper
import android.util.Size
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ThereminDepthHost(private val activity: Activity, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    companion object { const val PERMISSION_CODE = 4732 }

    private data class Camera(val id: String, val size: Size, val orientation: Int)
    private val manager = activity.getSystemService(CameraManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val capability = MethodChannel(messenger, "fm_link/theremin_capabilities")
    private val stream = EventChannel(messenger, "fm_link/theremin_depth")
    private var sink: EventChannel.EventSink? = null
    private var device: CameraDevice? = null
    private var reader: ImageReader? = null
    private var session: CameraCaptureSession? = null
    private var requestingPermission = false
    private val timeout = Runnable { fail("capture") }

    init {
        capability.setMethodCallHandler { call, result ->
            if (call.method == "hasTrueDepth") result.success(frontDepth() != null)
            else result.notImplemented()
        }
        stream.setStreamHandler(this)
    }

    private fun frontDepth(): Camera? = try {
        manager?.cameraIdList?.firstNotNullOfOrNull { id ->
            val info = manager.getCameraCharacteristics(id)
            val caps = info[CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES]
            if (info[CameraCharacteristics.LENS_FACING] != CameraCharacteristics.LENS_FACING_FRONT ||
                caps?.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_DEPTH_OUTPUT) != true) {
                return@firstNotNullOfOrNull null
            }
            val size = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]
                ?.getOutputSizes(ImageFormat.DEPTH16)?.minByOrNull { it.width.toLong() * it.height }
            size?.let { Camera(id, it, info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0) }
        }
    } catch (_: CameraAccessException) { null }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        if (activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            start()
        } else if (!requestingPermission) {
            requestingPermission = true
            activity.requestPermissions(arrayOf(Manifest.permission.CAMERA), PERMISSION_CODE)
        }
    }

    fun permissionResult() {
        requestingPermission = false
        if (sink == null) return
        if (activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) start()
        else fail("permission")
    }

    @SuppressLint("MissingPermission")
    private fun start() {
        if (reader != null) return
        val camera = frontDepth() ?: return fail("unavailable")
        try {
            val source = ImageReader.newInstance(camera.size.width, camera.size.height, ImageFormat.DEPTH16, 2)
            reader = source
            main.postDelayed(timeout, 5000)
            source.setOnImageAvailableListener({
                if (reader === source) source.acquireLatestImage()?.use { image ->
                    val rotation = activity.windowManager.defaultDisplay.rotation
                    val degrees = (camera.orientation + rotation * 90) % 360
                    sink?.success(listOf(rotation >= 2, sample(image, degrees)))
                    main.removeCallbacks(timeout)
                    main.postDelayed(timeout, 3000)
                }
            }, main)
            (manager ?: return fail("unavailable")).openCamera(camera.id, object : CameraDevice.StateCallback() {
                override fun onOpened(opened: CameraDevice) {
                    if (reader !== source) { opened.close(); return }
                    device = opened
                    try {
                        configure(opened, source)
                    } catch (_: CameraAccessException) { fail("capture") }
                      catch (_: IllegalStateException) { fail("capture") }
                }
                override fun onDisconnected(opened: CameraDevice) = lost(opened)
                override fun onError(opened: CameraDevice, error: Int) = lost(opened)
                private fun lost(opened: CameraDevice) {
                    opened.close()
                    if (reader === source) fail("capture")
                }
            }, main)
        } catch (_: SecurityException) { fail("permission") }
          catch (_: CameraAccessException) { fail("capture") }
          catch (_: IllegalArgumentException) { fail("capture") }
    }

    private fun configure(opened: CameraDevice, source: ImageReader) {
        val request = opened.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(source.surface)
        }.build()
        opened.createCaptureSession(listOf(source.surface), object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(active: CameraCaptureSession) {
                if (reader !== source) { active.close(); return }
                session = active
                try { active.setRepeatingRequest(request, null, main) }
                catch (_: CameraAccessException) { fail("capture") }
                catch (_: IllegalStateException) { fail("capture") }
            }
            override fun onConfigureFailed(active: CameraCaptureSession) {
                active.close()
                if (reader === source) fail("capture")
            }
        }, main)
    }

    // Sample the mirrored screen's left half. DEPTH16 packs confidence above the 13-bit range.
    private fun sample(image: Image, degrees: Int): ByteArray {
        val plane = image.planes[0]
        val data = plane.buffer.order(ByteOrder.nativeOrder())
        val output = ByteBuffer.allocate(24 * 36 * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (row in 0 until 36) for (column in 0 until 24) {
            val x = 1 - (column + 0.5) / 48
            val y = (row + 0.5) / 36
            val u = when (degrees) {
                90 -> y
                180 -> 1 - x
                270 -> 1 - y
                else -> x
            }
            val v = when (degrees) {
                90 -> 1 - x
                180 -> 1 - y
                270 -> x
                else -> y
            }
            val offset = (v * image.height).toInt() * plane.rowStride +
                (u * image.width).toInt() * plane.pixelStride
            val packed = data.getShort(offset).toInt() and 0xffff
            val mm = if (packed ushr 13 == 1) 0 else packed and 0x1fff
            output.putShort(mm.toShort())
        }
        return output.array()
    }

    private fun fail(code: String) {
        sink?.error(code, null, null)
        stop()
    }

    private fun stop() {
        sink = null
        main.removeCallbacks(timeout)
        session?.close()
        session = null
        device?.close()
        device = null
        reader?.close()
        reader = null
    }

    override fun onCancel(arguments: Any?) = stop()

    fun dispose() {
        stop()
        stream.setStreamHandler(null)
        capability.setMethodCallHandler(null)
    }
}
