package com.fmthings.fmlink_usb

import io.flutter.embedding.engine.plugins.FlutterPlugin

class FmLinkUsbPlugin : FlutterPlugin {
    private var host: UsbMidiHost? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        host = UsbMidiHost(binding.applicationContext, binding.binaryMessenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        host?.dispose()
        host = null
    }
}
