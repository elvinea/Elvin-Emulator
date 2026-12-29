package com.elvinea.emulator

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.*
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.*
import java.util.UUID
import kotlin.concurrent.thread

object NetStatus { const val CALLING = 0; const val MET = 1; const val STARTING = 2; const val RUNNING = 3; const val ENDED = 4 }
object NetReason { const val OK = 0; const val LEFT = 1; const val LOST = 2; const val VERSION = 3; const val SYSTEM = 4; const val NO_GAME = 5; const val DRIFT = 6; const val REFUSED = 7; const val FAILED = 8 }

/** The engine's side of a conversation with another phone. Safe to call after it's closed. */
class NetBox(private var n: Long) {
    private var users = 0
    private val lock = Object()
    fun <T> use(f: (Long) -> T): T? {
        val h = synchronized(lock) { if (n == 0L) return null; users++; n }
        try { return f(h) } finally { synchronized(lock) { users--; lock.notifyAll() } }
    }
    fun close() {
        val h = synchronized(lock) { val x = n; n = 0; while (users > 0) lock.wait(); x }
        if (h != 0L) Native.netClose(h)
    }
    val status get() = use { Native.netStatus(it) } ?: NetStatus.ENDED
    val reason get() = use { Native.netReason(it) } ?: NetReason.LOST
    fun peer(what: Int) = use { String(Native.netPeer(it, what)) } ?: ""
}

/** Carries bytes between this phone and the other one. */
interface Wire { fun run(box: NetBox, open: () -> Unit = {}); fun stop() }

/** Over the internet, straight from phone to phone. */
class FarWire private constructor(private var w: Long) : Wire {
    class Note(val reply: Boolean, val system: String, val name: String)
    companion object {
        const val ONLINE = 1; const val DOOR = 2; const val STRICT = 4; const val SHARED = 8
        /** No [invite] to host. Null if the invite makes no sense. */
        fun open(invite: String?, gateway: String, sys: Int, name: String): FarWire? = Native.wireOpen(invite?.toByteArray(), gateway.toByteArray(), sys, name.toByteArray()).let { if (it == 0L) null else FarWire(it) }
        fun read(t: String): Note? = Native.wireRead(t.toByteArray())?.let { Note(it[0].toInt() == 2, when (it[1].toInt()) { 1 -> "GB"; 2 -> "GBA"; else -> "NDS" }, String(it, 2, it.size - 2)) }
        fun link(code: String) = "https://elvinea.github.io/Elvin-Emulator/join.html#$code"
    }
    @Synchronized private fun <T> use(d: T, f: (Long) -> T): T = if (w == 0L) d else f(w)
    val connected get() = use(false) { Native.wireStatus(it) == 2 }
    val doors get() = use(0) { Native.wireDoors(it) }
    /** What to send to the other person, once it's ready. */
    val code get() = use<String?>(null) { Native.wireCode(it)?.let { b -> String(b) } }
    fun reply(t: String) = use(0) { Native.wireReply(it, t.toByteArray()) }
    fun wake() = use(Unit) { Native.wireWake(it) }
    override fun run(box: NetBox, open: () -> Unit) = use(Unit) { h -> box.use { Native.wireRun(h, it) }; Unit }
    /** Waits for the line to close, and the router's door with it, so not for the main thread. */
    override fun stop() { val h = synchronized(this) { val x = w; w = 0; x }; if (h != 0L) Native.wireClose(h) }
}

/** Over anything with streams. */
class StreamWire(private val pipe: Closeable, private val input: () -> InputStream, private val output: () -> OutputStream) : Wire {
    override fun run(box: NetBox, open: () -> Unit) {
        thread(name = "link in", isDaemon = true) {
            try {
                open()
                thread(name = "link out", isDaemon = true, priority = Thread.MAX_PRIORITY) {
                    try {
                        val o = output(); val b = ByteArray(4096)
                        while (true) { val k = box.use { Native.netTake(it, b, 200) } ?: -1; if (k < 0) break; if (k > 0) { o.write(b, 0, k); o.flush() } }
                    } catch (e: IOException) { box.use { Native.netDrop(it) } }
                    Thread.sleep(500)   // let the goodbye arrive
                    stop()
                }
                val i = input(); val b = ByteArray(16384)
                while (true) { val k = i.read(b); if (k < 0) break; if (k > 0) box.use { Native.netFeed(it, b, k) } }
            } catch (e: IOException) {} catch (e: SecurityException) {}
            box.use { Native.netDrop(it) }
        }
    }
    override fun stop() { try { pipe.close() } catch (e: IOException) {} }
}

/** Finding the other phone, agreeing to link, and swapping what each needs. Use from the main thread. */
class LinkSession(private val c: Context, val game: Game, val rom: Rom, private val scope: CoroutineScope) {
    class Peer(val id: String, val name: String, val blue: Boolean)
    sealed interface Phase { data object Idle : Phase; data object Hosting : Phase; data object Inviting : Phase; data object Looking : Phase; class Calling(val name: String) : Phase; class Asked(val name: String, val title: String) : Phase; class Starting(val name: String) : Phase; data object Running : Phase; class Ended(val why: String) : Phase }
    companion object {
        /** For tests: don't ask the router or the internet anything. */
        var near = false
        /** The one waiting for a reply link, if any. */
        var inviting: LinkSession? = null; private set
        const val SERVICE = "_gameshelf._tcp"; const val PORT = 47815
        val BLUE: UUID = UUID.fromString("7A1C0E52-3D7B-4B0A-9C55-6E6F5D1B2A10"); val PSM: UUID = UUID.fromString("7A1C0E52-3D7B-4B0A-9C55-6E6F5D1B2A11")
        val blueWorks get() = Build.VERSION.SDK_INT >= 31
        val bluePermissions = if (Build.VERSION.SDK_INT >= 31) arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE) else emptyArray()
        fun name(c: Context) = Prefs.of(c).getString("linkName", "") ?: ""
        fun why(r: Int, who: String): String {
            val w = who.ifEmpty { "The other phone" }
            return when (r) {
                NetReason.LEFT, NetReason.OK -> "$w left."
                NetReason.VERSION -> "The two phones have different versions of this app. Update both, then try again."
                NetReason.SYSTEM -> "$w's game is for a different console, so the two can't link."
                NetReason.NO_GAME -> "$w doesn't have a copy of your game. You both need a copy of both games."
                NetReason.DRIFT -> "The two phones stopped agreeing, so the link was stopped to protect your saves."
                NetReason.REFUSED -> "$w said no."
                NetReason.FAILED -> "The link couldn't start. Try again."
                else -> "The connection to ${who.ifEmpty { "the other phone" }} was lost."
            }
        }
        fun localAddress(): String? = try {
            NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback && !it.name.startsWith("rmnet") && !it.name.startsWith("ccmni") && !it.name.startsWith("tun") }
                .sortedBy { if (it.name.startsWith("wlan")) 0 else 1 }.flatMap { it.inetAddresses.toList() }.firstOrNull { it is Inet4Address && it.isSiteLocalAddress }?.hostAddress
        } catch (e: SocketException) { null }
    }

    var phase by mutableStateOf<Phase>(Phase.Idle); private set
    val peers = mutableStateListOf<Peer>()
    var address by mutableStateOf<String?>(null); private set
    var trouble by mutableStateOf<String?>(null); private set
    /** Over the internet: the link to send, how good the way in looks, and whether the other phone's taking a while. */
    var link by mutableStateOf<String?>(null); private set
    var doors by mutableStateOf(0); private set
    var slow by mutableStateOf(false); private set
    var replied by mutableStateOf(false); private set
    /** Told once, when the player's own game should start. */
    var onReady: () -> Unit = {}
    var box: NetBox? = null; private set
    private var host = false
    private var wire: Wire? = null
    private var server: ServerSocket? = null
    private var watch: Job? = null
    private var far: FarWire? = null
    private var farWatch: Job? = null
    private val nsd = c.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var registered: NsdManager.RegistrationListener? = null
    private var browsing: NsdManager.DiscoveryListener? = null
    private val found = HashMap<String, NsdServiceInfo>()
    private var blue: Blue? = null
    private val main = Handler(Looper.getMainLooper())
    private val name get() = name(c).trim().ifEmpty { "Player" }

    // ---- finding each other ----
    fun startHosting(useBlue: Boolean) {
        finish(null); host = true; phase = Phase.Hosting; trouble = null
        val s = try { try { ServerSocket(PORT) } catch (e: IOException) { ServerSocket(0) } } catch (e: IOException) { trouble = "The network isn't available. Check Wi-Fi is on."; null }
        server = s
        if (s != null) {
            address = localAddress()?.let { if (s.localPort == PORT) it else "$it:${s.localPort}" }
            thread(isDaemon = true) { try { while (true) { val k = s.accept(); main.post { if (box == null && phase == Phase.Hosting) met(net(k)) else k.close() } } } catch (e: IOException) {} }
            registered = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(i: NsdServiceInfo) {}
                override fun onRegistrationFailed(i: NsdServiceInfo, e: Int) {}
                override fun onServiceUnregistered(i: NsdServiceInfo) {}
                override fun onUnregistrationFailed(i: NsdServiceInfo, e: Int) {}
            }.also { l -> runCatching { nsd.registerService(NsdServiceInfo().apply { serviceName = name; serviceType = SERVICE; port = s.localPort }, NsdManager.PROTOCOL_DNS_SD, l) } }
        }
        if (useBlue) startBlue()
    }
    fun startLooking(useBlue: Boolean) {
        finish(null); host = false; phase = Phase.Looking; trouble = null
        browsing = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStartDiscoveryFailed(t: String, e: Int) { main.post { trouble = "This phone couldn't look for others on the network. Type the number shown on the other phone instead." } }
            override fun onStopDiscoveryFailed(t: String, e: Int) {}
            override fun onServiceFound(i: NsdServiceInfo) { main.post { if (phase == Phase.Looking && peers.none { it.id == i.serviceName }) { found[i.serviceName] = i; peers += Peer(i.serviceName, i.serviceName, false) } } }
            override fun onServiceLost(i: NsdServiceInfo) { main.post { found.remove(i.serviceName); peers.removeAll { it.id == i.serviceName && !it.blue } } }
        }.also { l -> runCatching { nsd.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, l) } }
        if (useBlue) startBlue()
    }
    private fun startBlue() {
        if (!blueWorks) { trouble = "Linking over Bluetooth needs Android 12 or newer."; return }
        blue = Blue(c, host, name, { id, n -> main.post { if (phase == Phase.Looking && peers.none { it.id == id }) peers += Peer(id, n, true) } },
            { s -> main.post { if (box == null && (phase == Phase.Hosting || phase is Phase.Calling)) met(StreamWire(s, { s.inputStream }, { s.outputStream })) else runCatching { s.close() } } },
            { t -> main.post { if (phase is Phase.Calling) finish(t) else trouble = t } }).also { it.start() }
    }
    private fun net(s: Socket) = StreamWire(s, { s.getInputStream() }, { s.getOutputStream() }).also { runCatching { s.tcpNoDelay = true } }
    fun join(p: Peer) {
        phase = Phase.Calling(p.name)
        if (p.blue) { blue?.connect(p.id); return }
        val i = found[p.id] ?: return finish("That phone's gone. Try again.")
        @Suppress("DEPRECATION")
        nsd.resolveService(i, object : NsdManager.ResolveListener {
            override fun onResolveFailed(x: NsdServiceInfo, e: Int) { main.post { if (phase is Phase.Calling) finish("Couldn't connect to ${p.name}. Try typing the number shown on their phone.") } }
            override fun onServiceResolved(x: NsdServiceInfo) { val h = x.host; main.post { if (phase is Phase.Calling && box == null && h != null) call(InetSocketAddress(h, x.port)) } }
        })
    }
    /** For networks that stop phones finding each other: the number shown on the host's screen. */
    fun join(address: String) {
        val p = address.trim().split(":")
        if (!Regex("""\d{1,3}(\.\d{1,3}){3}""").matches(p[0]) || (p.size > 1 && p[1].toIntOrNull() !in 1..65535)) { trouble = "Type the number exactly as it's shown on the other phone, like 192.168.1.20."; return }
        phase = Phase.Calling(p[0]); call(InetSocketAddress(p[0], p.getOrNull(1)?.toInt() ?: PORT))
    }
    private fun call(a: InetSocketAddress) { val s = Socket(); met(net(s)) { s.connect(a, 8000); s.tcpNoDelay = true } }

    // ---- over the internet ----
    fun startInviting() { finish(null); host = true; trouble = null; phase = Phase.Inviting; inviting = this; reach(null) }
    fun joinInvite(t: String) {
        val n = FarWire.read(t)
        if (n == null) { trouble = "There's no invite in that. Copy the whole link they sent."; return }
        if (n.reply) { trouble = "That's a reply, not an invite. Ask them to tap Host online and send you the link."; return }
        if (n.system != (if (rom.isDs) "NDS" else if (rom.system == "GBA") "GBA" else "GB")) { trouble = "${n.name.ifEmpty { "They" }}'s game is for a different console, so the two can't link. Pick another game."; return }
        finish(null); host = false; trouble = null; phase = Phase.Calling(n.name.ifEmpty { "the other phone" }); reach(t)
    }
    private fun reach(invite: String?) {
        link = null; doors = 0; slow = false; replied = false
        // The router's address, so the app can ask it to let the other phone in
        val gate = if (near) "near" else runCatching { val m = c.getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager; m.getLinkProperties(m.activeNetwork)?.routes?.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address && !it.gateway!!.isAnyLocalAddress }?.gateway?.hostAddress }.getOrNull() ?: ""
        val f = FarWire.open(invite, gate, if (rom.isDs) 3 else if (rom.system == "GBA") 2 else 1, name) ?: return finish("That invite couldn't be read. Ask for a new one.")
        far = f
        farWatch = scope.launch(Dispatchers.Main) {
            val t = android.os.SystemClock.elapsedRealtime()
            while (true) {
                delay(100)
                if (far !== f || box != null) break
                if (f.connected) { met(f); break }
                link = f.code?.let(FarWire::link); doors = f.doors
                val late = android.os.SystemClock.elapsedRealtime() - t
                if (late > 8000) slow = true
                if (late > 1800_000) { finish("Nobody joined, so the invite was closed."); break }
            }
        }
    }
    /** The app's back at the front: check the line's still there. */
    fun wake() { far?.wake() }
    /** The link the other person sent back. Says what's wrong with it in [trouble], if anything. */
    fun reply(t: String): Boolean {
        val f = far
        if (phase != Phase.Inviting || f == null) return false
        when (f.reply(t)) {
            1 -> { replied = true; trouble = null; return true }
            2 -> trouble = "That reply is for an older invite. Send them this one."
            else -> trouble = if (FarWire.read(t) == null) "There's no reply in that. Copy the whole link they sent back." else "That's an invite, not a reply."
        }
        return false
    }

    // ---- agreeing ----
    private fun met(w: Wire, open: () -> Unit = {}) {
        val b = NetBox(Native.netNew(host, name.toByteArray(), if (rom.isDs) 3 else if (rom.system == "GBA") 2 else 1, (rom.info["sha1"] ?: "").toByteArray(), game.title.toByteArray()))
        box = b; wire = w
        w.run(b, open)
        watch = scope.launch(Dispatchers.Main) {
            while (true) {
                withContext(Dispatchers.IO) { b.use { Native.netIdle(it, false) } }
                if (box !== b) break
                val s = b.status
                if (s == NetStatus.ENDED) { finish(why(b.reason, b.peer(0))); break }
                if (s == NetStatus.MET) { if (phase == Phase.Hosting || phase == Phase.Inviting) phase = Phase.Asked(b.peer(0), b.peer(1)) else if (phase is Phase.Calling) { accept(); if (rom.isDs) break } }
                if (s == NetStatus.RUNNING) { stopFinding(); phase = Phase.Running; onReady(); break }
                delay(20)
            }
        }
    }
    fun accept() {
        val b = box ?: return
        val who = b.peer(0); val title = b.peer(1); val sha = b.peer(2)
        phase = Phase.Starting(who)
        if (rom.isDs) { watch?.cancel(); stopFinding(); onReady(); return }   // the DS game opens first, then says it's ready
        scope.launch(Dispatchers.Main) {
            val other = if (sha == rom.info["sha1"]) rom else withContext(Dispatchers.IO) { Game.find(c, sha, rom.system) }
            if (box !== b) return@launch
            if (other == null) { b.use { Native.netLeave(it, NetReason.NO_GAME) }; finish("$who is playing $title, and this phone doesn't have the same version of it. You both need a copy of both games."); return@launch }
            withContext(Dispatchers.IO) {
                Vault.keep(game)
                val save = runCatching { game.save.readBytes() }.getOrDefault(ByteArray(0)); val state = game.auto.read() ?: ByteArray(0)
                b.use { Native.netStart(it, rom.data, save, state, other.data) }
            }
        }
    }
    fun refuse() { box?.use { Native.netLeave(it, NetReason.REFUSED) }; finish(null) }
    /** Back to the start. [why] is shown to the player. */
    fun finish(why: String?) {
        watch?.cancel(); watch = null
        farWatch?.cancel(); farWatch = null
        far?.let { f -> if (box == null) thread(isDaemon = true) { f.stop() } }; far = null   // it never became a conversation
        stopFinding()
        val b = box; val w = wire
        box = null; wire = null
        b?.use { Native.netLeave(it, NetReason.OK) }
        if (b != null) thread(isDaemon = true) { Thread.sleep(700); w?.stop(); b.close() }   // give the goodbye a moment to leave
        phase = if (why == null) Phase.Idle else Phase.Ended(why)
    }
    private fun stopFinding() {
        if (inviting === this) inviting = null
        link = null; slow = false; replied = false
        runCatching { server?.close() }; server = null
        registered?.let { l -> runCatching { nsd.unregisterService(l) } }; registered = null
        browsing?.let { l -> runCatching { nsd.stopServiceDiscovery(l) } }; browsing = null
        blue?.stop(); blue = null
        peers.clear(); found.clear(); address = null
    }
}

/** Finding and opening a Bluetooth channel. The host advertises, the other phone looks. Works with the iPhone app too. */
@SuppressLint("MissingPermission", "NewApi")
private class Blue(private val c: Context, private val host: Boolean, private val name: String, private val found: (String, String) -> Unit, private val opened: (BluetoothSocket) -> Unit, private val trouble: (String) -> Unit) {
    private val adapter = (c.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    private var server: BluetoothServerSocket? = null
    private var gatts: BluetoothGattServer? = null
    private var gatt: BluetoothGatt? = null
    private var over = false
    private val shout = object : AdvertiseCallback() { override fun onStartFailure(e: Int) { trouble("Bluetooth couldn't start on this phone.") } }
    private val hear = object : ScanCallback() {
        override fun onScanResult(t: Int, r: ScanResult) { found(r.device.address, r.scanRecord?.getServiceData(ParcelUuid(LinkSession.BLUE))?.let { String(it) } ?: r.scanRecord?.deviceName ?: "Another phone") }
        override fun onScanFailed(e: Int) { trouble("Bluetooth couldn't look for phones.") }
    }
    fun start() {
        try {
            if (adapter?.isEnabled != true) { trouble("Bluetooth is off. Turn it on to link that way."); return }
            val id = ParcelUuid(LinkSession.BLUE)
            if (!host) { adapter.bluetoothLeScanner?.startScan(listOf(ScanFilter.Builder().setServiceUuid(id).build()), ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), hear); return }
            val s = adapter.listenUsingInsecureL2capChannel(); server = s
            thread(isDaemon = true) { try { opened(s.accept()) } catch (e: IOException) {} }
            val psm = byteArrayOf(s.psm.toByte(), (s.psm shr 8).toByte())
            gatts = (c.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).openGattServer(c, object : BluetoothGattServerCallback() {
                override fun onCharacteristicReadRequest(d: BluetoothDevice, r: Int, offset: Int, ch: BluetoothGattCharacteristic) { gatts?.sendResponse(d, r, BluetoothGatt.GATT_SUCCESS, offset, psm.drop(offset).toByteArray()) }
            })
            gatts?.addService(BluetoothGattService(LinkSession.BLUE, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply { addCharacteristic(BluetoothGattCharacteristic(LinkSession.PSM, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)) })
            var short = name; while (short.toByteArray().size > 10) short = short.dropLast(1)   // an advert only has room for a little
            adapter.bluetoothLeAdvertiser?.startAdvertising(AdvertiseSettings.Builder().setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).setConnectable(true).build(),
                AdvertiseData.Builder().addServiceUuid(id).build(), AdvertiseData.Builder().addServiceData(id, short.toByteArray()).build(), shout) ?: trouble("This phone can't host over Bluetooth. Swap round and join instead.")
        } catch (e: SecurityException) { trouble("This app isn't allowed to use Bluetooth. You can change that in the phone's settings.") } catch (e: IOException) { trouble("Bluetooth couldn't start on this phone.") }
    }
    fun connect(id: String) {
        runCatching { adapter.bluetoothLeScanner?.stopScan(hear) }
        val sorry = "Couldn't connect over Bluetooth. Move the phones closer and try again."
        gatt = adapter.getRemoteDevice(id).connectGatt(c, false, object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, s: Int, now: Int) { if (now == BluetoothProfile.STATE_CONNECTED) { g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH); g.discoverServices() } else if (!over && s != BluetoothGatt.GATT_SUCCESS) trouble(sorry) }
            override fun onServicesDiscovered(g: BluetoothGatt, s: Int) { g.getService(LinkSession.BLUE)?.getCharacteristic(LinkSession.PSM)?.let { g.readCharacteristic(it) } ?: trouble(sorry) }
            private fun got(g: BluetoothGatt, v: ByteArray?) {
                if (over) return
                if (v == null || v.size < 2) { trouble(sorry); return }
                over = true
                thread(isDaemon = true) { try { val k = g.device.createInsecureL2capChannel((v[0].toInt() and 255) or ((v[1].toInt() and 255) shl 8)); k.connect(); opened(k) } catch (e: IOException) { trouble(sorry) } }
            }
            override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, v: ByteArray, s: Int) = got(g, v)
            @Deprecated("Android 12") @Suppress("DEPRECATION")
            override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, s: Int) { if (Build.VERSION.SDK_INT < 33) got(g, ch.value) }
        }, BluetoothDevice.TRANSPORT_LE)
    }
    /** Stops looking. The open channel carries on by itself, but it needs [gatt] left alone. */
    fun stop() {
        runCatching { adapter?.bluetoothLeScanner?.stopScan(hear) }; runCatching { adapter?.bluetoothLeAdvertiser?.stopAdvertising(shout) }
        runCatching { server?.close() }; if (!over) runCatching { gatt?.close() }; runCatching { gatts?.close() }; over = true
    }
}
