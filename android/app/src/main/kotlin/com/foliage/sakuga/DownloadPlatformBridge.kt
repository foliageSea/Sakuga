package com.foliage.sakuga

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class DownloadPlatformBridge(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val methodChannel = MethodChannel(messenger, "com.foliage.sakuga/downloads")
    private val eventChannel = EventChannel(messenger, "com.foliage.sakuga/downloads/events")
    private val connectivity =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile
    private var defaultNetwork: Network? = null

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
        activeInstance = this
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getNetworkType" -> result.success(currentNetworkType())
            "getAvailableStorageBytes" -> result.success(availableStorageBytes())
            "updateForegroundNotification" -> {
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                val intent = Intent(context, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_UPDATE
                    putExtra(DownloadForegroundService.EXTRA_TITLE, args["title"] as? String ?: "Sakuga")
                    putExtra(DownloadForegroundService.EXTRA_SUBTITLE, args["subtitle"] as? String ?: "")
                    putExtra(DownloadForegroundService.EXTRA_PROGRESS, (args["progress"] as? Number)?.toInt() ?: 0)
                    putExtra(DownloadForegroundService.EXTRA_MAX, (args["max"] as? Number)?.toInt() ?: 100)
                    putExtra(DownloadForegroundService.EXTRA_INDETERMINATE, args["indeterminate"] as? Boolean ?: false)
                    putExtra(DownloadForegroundService.EXTRA_PAUSED, args["paused"] as? Boolean ?: false)
                    putExtra(DownloadForegroundService.EXTRA_WAITING_WIFI, args["waitingWifi"] as? Boolean ?: false)
                }
                try {
                    context.startForegroundService(intent)
                } catch (_: Exception) {
                    // Ignore foreground service start restrictions when app is backgrounded.
                }
                result.success(null)
            }
            "stopForegroundNotification" -> {
                val intent = Intent(context, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_STOP
                }
                try {
                    context.startService(intent)
                } catch (_: Exception) {
                }
                result.success(null)
            }
            "showCompletedNotification" -> {
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                val title = args["title"] as? String ?: "Sakuga"
                val body = args["body"] as? String ?: ""
                try {
                    DownloadForegroundService.showCompleted(context, title, body)
                } catch (_: Exception) {
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        registerNetworkCallback()
        emitEvent("network", currentNetworkType())
    }

    override fun onCancel(arguments: Any?) {
        unregisterNetworkCallback()
        eventSink = null
    }

    private fun registerNetworkCallback() {
        if (networkCallback != null) return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                defaultNetwork = network
                emitEvent("network", classifyNetwork(network))
            }

            override fun onLost(network: Network) {
                if (defaultNetwork == network) {
                    defaultNetwork = null
                }
                emitEvent("network", currentNetworkType())
            }

            override fun onUnavailable() {
                defaultNetwork = null
                emitEvent("network", "none")
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                defaultNetwork = network
                emitEvent("network", classifyCapabilities(caps))
            }
        }
        networkCallback = callback
        try {
            connectivity.registerDefaultNetworkCallback(callback)
        } catch (_: Exception) {
            networkCallback = null
        }
    }

    private fun unregisterNetworkCallback() {
        val cb = networkCallback ?: return
        networkCallback = null
        defaultNetwork = null
        try {
            connectivity.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        }
    }

    private fun currentNetworkType(): String {
        return try {
            val active = connectivity.activeNetwork ?: defaultNetwork ?: return "none"
            classifyNetwork(active)
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun classifyNetwork(network: Network): String {
        return try {
            val caps = connectivity.getNetworkCapabilities(network) ?: return "none"
            classifyCapabilities(caps)
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun classifyCapabilities(caps: NetworkCapabilities): String {
        // Wi-Fi and Ethernet are considered online even on LAN-only networks
        // (e.g. home NAS without public internet or OEMs with delayed validation).
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        ) {
            return "wifi"
        }
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) {
            return if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                "cellular"
            } else {
                "none"
            }
        }
        // VPNs (Clash, Mihomo, Tailscale, WireGuard, etc.) often omit
        // NET_CAPABILITY_INTERNET or underlying transport flags on some Android
        // versions/OEMs. Never treat an active VPN as offline; inspect other
        // active networks so Wi-Fi-only download rules still work accurately.
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
            return underlyingTransportForVpn()
        }
        if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
            return "unknown"
        }
        return "none"
    }

    @Suppress("DEPRECATION")
    private fun underlyingTransportForVpn(): String {
        return try {
            var hasCellular = false
            for (net in connectivity.allNetworks) {
                val c = connectivity.getNetworkCapabilities(net) ?: continue
                if (c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
                if (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                ) {
                    return "wifi"
                }
                if (c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                    c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                ) {
                    hasCellular = true
                }
            }
            if (hasCellular) "cellular" else "unknown"
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun availableStorageBytes(): Long? {
        return try {
            val dir = context.getExternalFilesDir(null) ?: context.filesDir
            StatFs(dir.absolutePath).availableBytes
        } catch (_: Exception) {
            null
        }
    }

    private fun emitEvent(type: String, value: String) {
        mainHandler.post {
            eventSink?.success(mapOf("type" to type, "value" to value))
        }
    }

    fun close() {
        unregisterNetworkCallback()
        eventSink = null
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        if (activeInstance === this) {
            activeInstance = null
        }
    }

    companion object {
        @Volatile
        private var activeInstance: DownloadPlatformBridge? = null

        fun emitAction(action: String) {
            activeInstance?.emitEvent("action", action)
        }
    }
}
