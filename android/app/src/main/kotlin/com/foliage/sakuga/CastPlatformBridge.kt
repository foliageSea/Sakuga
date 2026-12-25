package com.foliage.sakuga

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class CastPlatformBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private val methodChannel = MethodChannel(messenger, "com.foliage.sakuga/cast")
    private val eventChannel = EventChannel(messenger, "com.foliage.sakuga/cast/events")
    private var multicastLock: WifiManager.MulticastLock? = null
    private var lockCount = 0

    init {
        activeBridge = this
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    acquireMulticastLock()
                    result.success(null)
                }
                "releaseMulticastLock" -> {
                    releaseMulticastLock()
                    result.success(null)
                }
                "updateForegroundNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    val title = args?.get("title") as? String ?: "Sakuga"
                    val subtitle = args?.get("subtitle") as? String ?: ""
                    val playing = args?.get("playing") as? Boolean ?: true
                    updateForegroundNotification(title, subtitle, playing)
                    result.success(null)
                }
                "stopForegroundNotification" -> {
                    stopForegroundNotification()
                    result.success(null)
                }
                "getNativeLibraryDir" -> {
                    result.success(context.applicationInfo.nativeLibraryDir)
                }
                else -> result.notImplemented()
            }
        }
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    private fun acquireMulticastLock() {
        try {
            lockCount++
            if (multicastLock == null) {
                val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifi?.createMulticastLock("sakuga-dlna-ssdp")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Exception) {}
    }

    private fun releaseMulticastLock() {
        try {
            if (lockCount > 0) lockCount--
            if (lockCount == 0 && multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun updateForegroundNotification(
        title: String,
        subtitle: String,
        playing: Boolean,
    ) {
        try {
            val intent = Intent(context, CastForegroundService::class.java).apply {
                action = CastForegroundService.ACTION_UPDATE
                putExtra(CastForegroundService.EXTRA_TITLE, title)
                putExtra(CastForegroundService.EXTRA_SUBTITLE, subtitle)
                putExtra(CastForegroundService.EXTRA_PLAYING, playing)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (_: Exception) {}
    }

    private fun stopForegroundNotification() {
        try {
            val intent = Intent(context, CastForegroundService::class.java).apply {
                action = CastForegroundService.ACTION_STOP
            }
            context.startService(intent)
        } catch (_: Exception) {}
    }

    fun close() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
        multicastLock = null
        lockCount = 0
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        if (activeBridge === this) {
            activeBridge = null
            eventSink = null
        }
    }

    companion object {
        private val mainHandler = Handler(Looper.getMainLooper())
        @Volatile
        private var activeBridge: CastPlatformBridge? = null
        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        fun emitAction(action: String) {
            mainHandler.post {
                eventSink?.success(mapOf("type" to "action", "value" to action))
            }
        }
    }
}
