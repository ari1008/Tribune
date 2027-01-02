// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package com.ari1008.tribune.tailnet

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.os.Build
import androidx.core.content.edit
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.testControl
import kotlin.concurrent.thread
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.Response
import okhttp3.Dns
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.SocketAddress
import javax.net.SocketFactory

/** A machine of the person's private Tailscale network. */
@Serializable
data class Machine(val name: String, val address: String, val online: Boolean = true, /** Not through a relay of Tailscale's, which is slow. */ val direct: Boolean = false) {
    fun isNamed(host: String) = host == address || host.equals(name, true) || (host.endsWith(".ts.net", true) && host.startsWith("$name.", true))
}

@Serializable
data class TailnetStatus(val state: String = "Stopped", val signIn: String? = null, val address: String? = null, val error: String? = null, val machines: List<Machine> = emptyList()) {
    val isRunning get() = state == "Running"
}

/**
 * The app's own way into the person's private network: the node lives in the app, so there is no VPN on the device and
 * no other app is concerned. Nothing goes through it but what is asked of the machines the person chose.
 */
class Tailnet(private val context: Context, private val vault: Vault) {
    private val saved = context.getSharedPreferences("tailnet", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }
    val isAvailable get() = Node.isAvailable
    private val _isOn = MutableStateFlow(saved.getBoolean("on", false))
    val isOn = _isOn.asStateFlow()
    private val _status = MutableStateFlow(TailnetStatus())
    val status = _status.asStateFlow()
    private val _chosen = MutableStateFlow(saved.getString("machines", null)?.let { runCatching { json.decodeFromString<List<Machine>>(it) }.getOrNull() } ?: emptyList())
    /** The machines reached through Tailscale: none until the person says so. */
    val chosen = _chosen.asStateFlow()
    @Volatile private var hasStarted = false
    private var watch: ConnectivityManager.NetworkCallback? = null

    fun startIfOn() { if (_isOn.value) start() }
    fun turnOn() { _isOn.value = true; saved.edit { putBoolean("on", true) }; start() }

    fun choose(machine: Machine, isOn: Boolean) {
        _chosen.value = _chosen.value.filter { it.address != machine.address } + if (isOn) listOf(machine) else emptyList()
        saved.edit { putString("machines", json.encodeToString(_chosen.value)) }
    }

    /** This device leaves the network, and nothing of it stays here. */
    suspend fun turnOff() {
        _isOn.value = false; _chosen.value = emptyList()
        saved.edit { clear() }
        watch?.let { manager?.unregisterNetworkCallback(it) }; watch = null
        withContext(Dispatchers.IO) { if (hasStarted) Node.leave() }
        hasStarted = false
        vault.write(KEYS, null)
        _status.value = TailnetStatus()
    }

    /** Runs for as long as a page shows it. */
    suspend fun follow() {
        while (true) {
            if (hasStarted) _status.value = withContext(Dispatchers.IO) { read() }
            delay(1_000)
        }
    }
    private fun read() = runCatching { json.decodeFromString<TailnetStatus>(Node.status()) }.getOrDefault(TailnetStatus())

    private val manager get() = context.getSystemService(ConnectivityManager::class.java)

    private fun start() {
        if (hasStarted || !isAvailable) return
        hasStarted = true
        Node.interfaces(cards(null))
        val name = "tribune-" + Build.MODEL.lowercase().filter { it in 'a'..'z' || it in '0'..'9' }
        Node.start(context.filesDir.resolve("tailnet").apply { mkdirs() }.path, name, testControl(context), vault.read(KEYS).orEmpty())
        thread(name = "tailnet keys", isDaemon = true) {
            val seen = intArrayOf(0)
            while (true) {
                val keys = Node.nextKeys(seen) ?: break
                if (_isOn.value) vault.write(KEYS, keys)
            }
        }
        watch = object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) { Node.interfaces(cards(properties.interfaceName)); Node.wake() }
        }.also { manager?.registerDefaultNetworkCallback(it) }
    }

    /** The network interfaces, the one that leads to the internet first. */
    private fun cards(main: String?): String {
        val lead = main ?: manager?.let { it.getLinkProperties(it.activeNetwork) }?.interfaceName
        return runCatching { NetworkInterface.getNetworkInterfaces()?.toList() }.getOrNull().orEmpty().filter { runCatching { it.isUp }.getOrDefault(false) }
            .sortedByDescending { it.name == lead }
            .joinToString("\n") { card -> "${card.name}|${card.index}|${runCatching { card.mtu }.getOrDefault(1500)}|" + card.interfaceAddresses.joinToString(",") { "${it.address.hostAddress?.substringBefore('%')}/${it.networkPrefixLength}" } }
    }

    // Requests

    /** The same address through the chosen machine's door, or null for all that goes straight. Https too: no certificate would match. */
    internal fun door(url: HttpUrl): HttpUrl? {
        if (!hasStarted || url.isHttps) return null
        val machine = _chosen.value.firstOrNull { it.isNamed(url.host) } ?: return null
        val port = Node.open(machine.address, url.port)
        return if (port == 0) null else url.newBuilder().host("127.0.0.1").port(port).build()
    }

    val route = Interceptor { chain ->
        val asked = chain.request()
        val door = door(asked.url) ?: return@Interceptor chain.proceed(asked)
        // The answer keeps the address asked for: what follows is found from it.
        val answer: Response = chain.proceed(asked.newBuilder().url(door).header("Host", asked.url.host + ":" + asked.url.port).build())
        answer.newBuilder().request(asked).build()
    }

    /** For https, which has to keep its own address all the way: the name leads to the machine, and the socket to the door. */
    val names = object : Dns {
        override fun lookup(hostname: String): List<InetAddress> {
            val machine = (if (hasStarted) _chosen.value else emptyList()).firstOrNull { it.isNamed(hostname) } ?: return Dns.SYSTEM.lookup(hostname)
            return listOf(InetAddress.getByAddress(hostname, InetAddress.getByName(machine.address).address))
        }
    }
    val sockets: SocketFactory = Detour { address, port ->
        if (hasStarted && _chosen.value.any { it.address == address.hostAddress }) Node.open(address.hostAddress.orEmpty(), port) else 0
    }

    private companion object { const val KEYS = "tailnet" }
}

/** Sockets that go through a port of this device when [door] gives one, and straight on when it gives 0. */
internal class Detour(private val door: (InetAddress, Int) -> Int) : SocketFactory() {
    override fun createSocket(): Socket = object : Socket() {
        override fun connect(endpoint: SocketAddress, timeout: Int) {
            val asked = endpoint as? InetSocketAddress
            val port = asked?.address?.let { door(it, asked.port) } ?: 0
            super.connect(if (port == 0) endpoint else InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), timeout)
        }
        override fun connect(endpoint: SocketAddress) = connect(endpoint, 0)
    }
    private fun to(address: SocketAddress, from: SocketAddress? = null) = createSocket().apply { if (from != null) bind(from); connect(address) }
    override fun createSocket(host: String, port: Int) = to(InetSocketAddress(host, port))
    override fun createSocket(host: String, port: Int, localHost: InetAddress?, localPort: Int) = to(InetSocketAddress(host, port), InetSocketAddress(localHost, localPort))
    override fun createSocket(host: InetAddress, port: Int) = to(InetSocketAddress(host, port))
    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress?, localPort: Int) = to(InetSocketAddress(address, port), InetSocketAddress(localAddress, localPort))
}
