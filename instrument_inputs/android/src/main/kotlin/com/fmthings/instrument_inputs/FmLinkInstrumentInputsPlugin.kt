package com.fmthings.instrument_inputs

import android.app.Activity
import android.app.Application.ActivityLifecycleCallbacks
import android.os.Bundle
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener

class FmLinkInstrumentInputsPlugin : FlutterPlugin, ActivityAware {
    private lateinit var engine: FlutterPlugin.FlutterPluginBinding
    private var inputs: Inputs? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        engine = binding
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = onDetachedFromActivity()

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        inputs = Inputs(binding, engine)
    }

    override fun onDetachedFromActivity() {
        inputs?.dispose()
        inputs = null
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    private class Inputs(
        private val binding: ActivityPluginBinding,
        engine: FlutterPlugin.FlutterPluginBinding
    ) : ActivityLifecycleCallbacks, RequestPermissionsResultListener {
        private val activity = binding.activity
        private val motion = InstrumentMotion(activity, engine.binaryMessenger)
        private val flute = FluteBreathHost(activity, engine.binaryMessenger)
        private val depth = ThereminDepthHost(activity, engine.binaryMessenger)

        init {
            binding.addRequestPermissionsResultListener(this)
            activity.application.registerActivityLifecycleCallbacks(this)
        }

        override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray): Boolean {
            when (code) {
                FluteBreathHost.PERMISSION_CODE -> flute.permissionResult()
                ThereminDepthHost.PERMISSION_CODE -> depth.permissionResult()
                else -> return false
            }
            return true
        }

        override fun onActivityStopped(stopped: Activity) {
            if (stopped != activity) return
            motion.stop()
            flute.onCancel(null)
        }

        override fun onActivityCreated(activity: Activity, state: Bundle?) {}
        override fun onActivityStarted(activity: Activity) {}
        override fun onActivityResumed(activity: Activity) {}
        override fun onActivityPaused(activity: Activity) {}
        override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
        override fun onActivityDestroyed(activity: Activity) {}

        fun dispose() {
            binding.removeRequestPermissionsResultListener(this)
            activity.application.unregisterActivityLifecycleCallbacks(this)
            motion.dispose()
            flute.dispose()
            depth.dispose()
        }
    }
}
