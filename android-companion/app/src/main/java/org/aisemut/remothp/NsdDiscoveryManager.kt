package org.aisemut.remothp

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.net.Inet4Address

data class DiscoveredMac(
    val name: String,
    val host: String,
    val port: Int
)

/**
 * Discovers RemotHP macOS receivers advertising `_remothp._tcp.` over Bonjour/mDNS.
 */
class NsdDiscoveryManager(
    context: Context,
    private val onMacsUpdated: (List<DiscoveredMac>) -> Unit
) {
    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val discovered = LinkedHashMap<String, DiscoveredMac>()
    private var discoveryListener: NsdManager.DiscoveryListener? = null

    fun start() {
        stop()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stop()
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                stop()
            }

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!serviceInfo.serviceType.contains("_remothp._tcp")) return
                @Suppress("DEPRECATION")
                nsdManager.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                    override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                    override fun onServiceResolved(resolved: NsdServiceInfo) {
                        @Suppress("DEPRECATION")
                        val addr = resolved.host ?: return
                        // Ignore IPv6 link-local addresses which break Socket.connect without scope
                        if (addr !is Inet4Address && addr.isLinkLocalAddress) return
                        val ip = addr.hostAddress ?: return
                        val mac = DiscoveredMac(
                            name = resolved.serviceName,
                            host = ip,
                            port = resolved.port
                        )
                        synchronized(discovered) {
                            discovered[mac.name] = mac
                        }
                        notifyListeners()
                    }
                })
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                synchronized(discovered) {
                    discovered.remove(serviceInfo.serviceName)
                }
                notifyListeners()
            }
        }
        discoveryListener = listener
        try {
            nsdManager.discoverServices("_remothp._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
        }
    }

    fun stop() {
        val listener = discoveryListener ?: return
        discoveryListener = null
        try {
            nsdManager.stopServiceDiscovery(listener)
        } catch (_: Exception) {
        }
    }

    private fun notifyListeners() {
        val snapshot = synchronized(discovered) { discovered.values.toList() }
        mainHandler.post { onMacsUpdated(snapshot) }
    }
}
