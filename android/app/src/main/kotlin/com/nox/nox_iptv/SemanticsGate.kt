package com.nox.nox_iptv

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.engine.FlutterEngine

class SemanticsGate(private val context: Context, private val engine: () -> FlutterEngine?) {
    private val handler = Handler(Looper.getMainLooper())
    private val manager =
        context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
    private var lastOff: Boolean? = null

    private val stateListener =
        AccessibilityManager.AccessibilityStateChangeListener { schedule() }
    private val servicesListener: Any? =
        if (Build.VERSION.SDK_INT >= 33) {
            AccessibilityManager.AccessibilityServicesStateChangeListener { schedule() }
        } else {
            null
        }

    fun start() {
        manager.addAccessibilityStateChangeListener(stateListener)
        if (Build.VERSION.SDK_INT >= 33) {
            manager.addAccessibilityServicesStateChangeListener(
                servicesListener as AccessibilityManager.AccessibilityServicesStateChangeListener
            )
        }
        schedule()
    }

    fun stop() {
        handler.removeCallbacksAndMessages(null)
        manager.removeAccessibilityStateChangeListener(stateListener)
        if (Build.VERSION.SDK_INT >= 33) {
            manager.removeAccessibilityServicesStateChangeListener(
                servicesListener as AccessibilityManager.AccessibilityServicesStateChangeListener
            )
        }
    }

    fun schedule() {
        handler.removeCallbacksAndMessages(null)

        handler.post { apply() }
    }

    private fun apply() {
        val channel = engine()?.accessibilityChannel ?: return
        if (!manager.isEnabled) {
            lastOff = null
            return
        }
        val services = try {
            manager.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
        } catch (_: Exception) {
            return
        }
        val readsScreen = manager.isTouchExplorationEnabled || services.any {
            it.capabilities and AccessibilityServiceInfo.CAPABILITY_CAN_RETRIEVE_WINDOW_CONTENT != 0
        }
        if (readsScreen) {
            channel.onAndroidAccessibilityEnabled()
        } else {
            channel.onAndroidAccessibilityDisabled()
        }
        val off = !readsScreen
        if (off != lastOff) {
            lastOff = off
            val names = services.joinToString { it.resolveInfo?.serviceInfo?.name?.substringAfterLast('.') ?: "?" }
            Log.i("VesperSemantics", "${if (off) "off" else "on"} (services: $names)")
        }
    }
}
