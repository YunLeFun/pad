package `fun`.yunle.pad.client

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import `fun`.yunle.pad.protocol.PadServiceConstants
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.ArrayDeque
import java.util.concurrent.Executors

data class DiscoveredHost(
    val name: String,
    val hostAddress: String,
    val port: Int,
    val isManual: Boolean = false,
    val platform: String? = null
) {
    val id: String get() = name
    val isWindows: Boolean get() = platform.equals("windows", ignoreCase = true)
}

/**
 * Discovers `_yunpad._tcp` hosts over mDNS/Bonjour with Wifi multicast lock
 * and API-safe resolution serialization.
 */
class NsdHostDiscovery(context: Context) {
    private val appContext = context.applicationContext
    private val nsdManager = appContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val wifiManager = appContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private var multicastLock: WifiManager.MulticastLock? = null

    private val _hosts = MutableStateFlow<List<DiscoveredHost>>(emptyList())
    val hosts: StateFlow<List<DiscoveredHost>> = _hosts.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    private val hostMap = LinkedHashMap<String, DiscoveredHost>()
    private val callbackExecutor = Executors.newSingleThreadExecutor()
    private val api34Callbacks = HashMap<String, NsdManager.ServiceInfoCallback>()
    private val resolveQueue = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var active = false

    @Synchronized
    fun start() {
        if (active) return
        active = true
        _error.value = null
        acquireMulticastLock()

        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {
                _error.value = "局域网发现启动失败 ($errorCode)"
                stop()
            }

            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}

            override fun onDiscoveryStarted(serviceType: String?) {
                _error.value = null
            }

            override fun onDiscoveryStopped(serviceType: String?) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo?) {
                if (serviceInfo == null) return
                val type = serviceInfo.serviceType.orEmpty()
                if (!type.contains("_yunpad._tcp")) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    registerInfoCallback(serviceInfo)
                } else {
                    enqueueLegacyResolve(serviceInfo)
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo?) {
                val name = serviceInfo?.serviceName ?: return
                synchronized(this@NsdHostDiscovery) {
                    hostMap.remove(name)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        api34Callbacks.remove(name)?.let { cb ->
                            try {
                                nsdManager.unregisterServiceInfoCallback(cb)
                            } catch (_: Throwable) {
                            }
                        }
                    }
                    publishHosts()
                }
            }
        }
        discoveryListener = listener
        try {
            nsdManager.discoverServices(
                "${PadServiceConstants.BONJOUR_TCP_TYPE}.",
                NsdManager.PROTOCOL_DNS_SD,
                listener
            )
        } catch (e: Throwable) {
            _error.value = "无法启动局域网发现：${e.message}"
            active = false
            releaseMulticastLock()
        }
    }

    @Synchronized
    fun stop() {
        active = false
        val listener = discoveryListener
        discoveryListener = null
        if (listener != null) {
            try {
                nsdManager.stopServiceDiscovery(listener)
            } catch (_: Throwable) {
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            api34Callbacks.values.forEach { cb ->
                try {
                    nsdManager.unregisterServiceInfoCallback(cb)
                } catch (_: Throwable) {
                }
            }
            api34Callbacks.clear()
        }
        resolveQueue.clear()
        resolving = false
        hostMap.clear()
        _hosts.value = emptyList()
        releaseMulticastLock()
    }

    @Suppress("NewApi")
    private fun registerInfoCallback(serviceInfo: NsdServiceInfo) {
        val name = serviceInfo.serviceName ?: return
        synchronized(this) {
            if (!active || api34Callbacks.containsKey(name)) return
            val cb = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}

                override fun onServiceUpdated(info: NsdServiceInfo) {
                    val addr = info.hostAddresses
                        .firstOrNull { !it.isLoopbackAddress && !it.isLinkLocalAddress }
                        ?: info.hostAddresses.firstOrNull()
                    val ip = addr?.hostAddress ?: return
                    val port = info.port
                    if (port <= 0) return
                    val platform = extractPlatform(info)
                    synchronized(this@NsdHostDiscovery) {
                        if (!active) return
                        hostMap[info.serviceName] = DiscoveredHost(info.serviceName, ip, port, platform = platform)
                        publishHosts()
                    }
                }

                override fun onServiceLost() {
                    synchronized(this@NsdHostDiscovery) {
                        hostMap.remove(name)
                        publishHosts()
                    }
                }

                override fun onServiceInfoCallbackUnregistered() {}
            }
            api34Callbacks[name] = cb
            try {
                nsdManager.registerServiceInfoCallback(serviceInfo, callbackExecutor, cb)
            } catch (_: Throwable) {
                api34Callbacks.remove(name)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun enqueueLegacyResolve(serviceInfo: NsdServiceInfo) {
        synchronized(this) {
            if (!active) return
            resolveQueue.add(serviceInfo)
            drainLegacyResolveQueue()
        }
    }

    @Suppress("DEPRECATION")
    private fun drainLegacyResolveQueue() {
        if (resolving || !active) return
        val next = resolveQueue.pollFirst() ?: return
        resolving = true
        try {
            nsdManager.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) {
                    synchronized(this@NsdHostDiscovery) {
                        resolving = false
                        drainLegacyResolveQueue()
                    }
                }

                override fun onServiceResolved(info: NsdServiceInfo?) {
                    synchronized(this@NsdHostDiscovery) {
                        if (active && info != null) {
                            val ip = info.host?.hostAddress
                            if (!ip.isNullOrBlank() && info.port > 0) {
                                hostMap[info.serviceName] = DiscoveredHost(
                                    name = info.serviceName,
                                    hostAddress = ip,
                                    port = info.port,
                                    platform = extractPlatform(info)
                                )
                                publishHosts()
                            }
                        }
                        resolving = false
                        drainLegacyResolveQueue()
                    }
                }
            })
        } catch (_: Throwable) {
            resolving = false
            drainLegacyResolveQueue()
        }
    }

    private fun extractPlatform(info: NsdServiceInfo): String? {
        return try {
            info.attributes["os"]?.toString(Charsets.UTF_8)?.trim()?.lowercase()?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            null
        }
    }

    private fun publishHosts() {
        _hosts.value = hostMap.values.sortedBy { it.name.lowercase() }
    }

    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        try {
            multicastLock = wifiManager.createMulticastLock("yunpad-nsd").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Throwable) {
        }
        multicastLock = null
    }
}
