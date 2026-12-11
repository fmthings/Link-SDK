package com.fmthings.fmlink_usb

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbManager
import android.hardware.usb.UsbDevice
import android.media.midi.*
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

internal class UsbMidiHost(private val context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(MidiManager::class.java)
    private val channel = MethodChannel(messenger, "fm_link/usb_control")
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var connection: Connection? = null
    private var heartbeat: ScheduledFuture<*>? = null

    private val changes = object : MidiManager.DeviceCallback() {
        override fun onDeviceRemoved(info: MidiDeviceInfo) {
            connection?.removed(info.id)
        }
    }

    init {
        manager?.registerDeviceCallback(changes, main)
        channel.setMethodCallHandler { call, result ->
            worker.execute {
                try {
                    val value: Any? = when (call.method) {
                        "devices" -> devices().map { mapOf("id" to it.id.toString(), "name" to "FM Link USB MIDI") }
                        "open" -> { open(requireNotNull(call.argument<String>("path"))); null }
                        "exchange" -> requireNotNull(connection) { "USB disconnected" }.exchange(call.arguments as ByteArray)
                        "connected" -> connection?.attached ?: false
                        "close" -> { close(); null }
                        else -> { main.post { result.notImplemented() }; return@execute }
                    }
                    main.post { result.success(value) }
                } catch (error: Exception) {
                    main.post { result.error("USB_CONTROL", error.message ?: "USB MIDI error", null) }
                }
            }
        }
    }

    private fun devices(): List<MidiDeviceInfo> {
        val midi = manager ?: return emptyList()
        val devices = if (Build.VERSION.SDK_INT >= 33)
            midi.getDevicesForTransport(MidiManager.TRANSPORT_MIDI_BYTE_STREAM).toList()
        else midi.devices.toList()
        return devices.filter { info ->
            val usb = info.properties.getParcelable<UsbDevice>(MidiDeviceInfo.PROPERTY_USB_DEVICE)
            info.type == MidiDeviceInfo.TYPE_USB && info.inputPortCount == 1 && info.outputPortCount == 1 &&
                (info.properties.getString(MidiDeviceInfo.PROPERTY_PRODUCT) == "Link USB" ||
                 (usb?.vendorId == 0x303a && (usb.productId == 0x4008 || usb.productId == 0x4009)))
        }
    }

    private fun open(path: String) {
        close()
        val info = devices().singleOrNull { it.id.toString() == path } ?: error("Link USB is disconnected.")
        if (Build.VERSION.SDK_INT >= 34 &&
            context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            val usbDevice = requireNotNull(
                info.properties.getParcelable(MidiDeviceInfo.PROPERTY_USB_DEVICE, UsbDevice::class.java)
            ) { "USB permission cannot be requested for this device." }
            authorizeUsb(usbDevice)
        }
        val future = CompletableFuture<MidiDevice?>()
        manager!!.openDevice(info, { if (!future.complete(it)) it?.close() }, main)
        val device = try { future.get(5, TimeUnit.SECONDS) } catch (e: TimeoutException) {
            if (!future.cancel(false)) future.getNow(null)?.close()
            error("Opening Link USB timed out.")
        } ?: error("Could not open Link USB.")
        val link = Connection(device)
        try {
            link.open()
            connection = link
            heartbeat = worker.scheduleWithFixedDelay({
                if (!link.alive()) close()
            }, 2, 2, TimeUnit.SECONDS)
        } catch (e: Exception) { link.close(); throw e }
    }

    // Android 14 checks the actual USB grant when starting a connectedDevice service.
    private fun authorizeUsb(device: UsbDevice) {
        val usb = context.getSystemService(UsbManager::class.java)
        if (usb.hasPermission(device)) return
        val action = "${context.packageName}.USB_PERMISSION"
        val answered = CompletableFuture<Unit>()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) { answered.complete(Unit) }
        }
        context.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        try {
            val intent = Intent(action).setPackage(context.packageName)
            usb.requestPermission(device, PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE))
            answered.get(60, TimeUnit.SECONDS)
            check(usb.hasPermission(device)) { "USB permission was not granted." }
        } finally { context.unregisterReceiver(receiver) }
    }

    private fun close() {
        heartbeat?.cancel(false)
        heartbeat = null
        connection?.close()
        connection = null
    }

    fun dispose() {
        manager?.unregisterDeviceCallback(changes)
        channel.setMethodCallHandler(null)
        worker.execute { close() }
        worker.shutdown()
    }

    private class Connection(private val device: MidiDevice) : MidiReceiver() {
        private val wire = ControlSysEx(1 + SecureRandom().nextInt((1 shl 28) - 1))
        private var input: MidiInputPort? = null
        private var output: MidiOutputPort? = null
        private var lastReply = 0L
        @Volatile private var detached = false
        private var operation = 0
        private var expected = byteArrayOf()
        private var reply: CompletableFuture<ByteArray>? = null

        @Synchronized fun removed(id: Int) {
            if (device.info.id == id) {
                detached = true
                reply?.completeExceptionally(IllegalStateException("Link USB was disconnected."))
            }
        }

        fun open() {
            output = device.openOutputPort(0) ?: error("USB MIDI output unavailable.")
            output!!.connect(this)
            input = device.openInputPort(0) ?: error("USB MIDI input is busy or disconnected.")
        }

        @Synchronized override fun onSend(data: ByteArray, offset: Int, count: Int, timestamp: Long) {
            val pending = reply ?: return
            for (i in offset until offset + count) {
                wire.receive(data[i].toInt() and 255, operation, expected)?.let { pending.complete(it); return }
            }
        }

        private fun transact(op: Int, frame: ByteArray = byteArrayOf()): ByteArray {
            val port = input ?: error("USB disconnected.")
            val pending = CompletableFuture<ByteArray>()
            val bytes = wire.packet(op, frame)
            synchronized(this) {
                check(!detached) { "Link USB was disconnected." }
                wire.reset()
                operation = op
                expected = frame
                reply = pending
            }
            try {
                port.send(bytes, 0, bytes.size)
                val handshake = op == 1 && frame[5].toInt() == 1
                if (handshake) {
                    try { return pending.get(500, TimeUnit.MILLISECONDS) }
                    catch (_: TimeoutException) { port.send(bytes, 0, bytes.size) }
                }
                return pending.get(if (handshake) 2500L else if (op == 1) 3000L else 800L, TimeUnit.MILLISECONDS)
            } catch (_: TimeoutException) { error("Link USB did not acknowledge the request.") }
            finally { synchronized(this) { reply = null } }
        }

        fun exchange(frame: ByteArray): ByteArray {
            require(frame.size in 20..276) { "Invalid Control frame." }
            return transact(1, frame).also { lastReply = SystemClock.elapsedRealtime() }
        }
        val attached get() = !detached
        fun alive(): Boolean = !detached && (SystemClock.elapsedRealtime() - lastReply < 1750 ||
            runCatching { transact(3) }.isSuccess)
        fun close() {
            if (!detached && lastReply > 0) runCatching { transact(2) }
            runCatching { input?.close() }
            runCatching { output?.close() }
            runCatching { device.close() }
            input = null
            output = null
        }
    }
}
