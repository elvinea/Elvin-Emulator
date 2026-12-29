package com.elvinea.emulator

import android.graphics.Bitmap
import android.os.Process
import java.util.concurrent.locks.LockSupport
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Runs a game: a thread that steps the engine in real time, plus sound. It can also run two games joined by a link cable.
 *  [h] is one game, [pair] two on this phone, [net] two phones. A DS game linked to another phone has both [h] and [net]. */
class Emulator private constructor(private val h: Long, private val pair: Long, private val net: NetBox?, private val game: Game, private val partner: Game?, private val sound: Boolean) {
    /** How the linking part went, told once when it's over. Called on the game thread, like [onWaiting]. */
    @Volatile var onLinkEnd: ((Int) -> Unit)? = null
    /** True while a linked game is waiting to hear from the other phone. */
    @Volatile var onWaiting: ((Boolean) -> Unit)? = null
    private val solo get() = h != 0L
    /** The two linked games, whichever way they're linked. */
    private val both = if (pair != 0L) pair else if (h == 0L) net?.use { Native.netLink(it) } ?: 0L else 0L
    private val side = if (pair != 0L || net == null) 0 else net.use { Native.netSide(it) } ?: 0
    val linked = pair != 0L || net != null
    @Volatile private var held = 0
    @Volatile private var over = false
    private var pairSaves = 0
    /** Which of two linked games the buttons work, and which you hear. */
    var chosen = 0; set(v) { field = v; if (pair != 0L) lock.withLock { if (!stopped) Native.linkListen(pair, v) } }
    /** Called on the game thread with each finished picture. The bitmap stays untouched for at least one more frame. */
    @Volatile var onFrame: ((Bitmap) -> Unit)? = null
    @Volatile private var paused = true
    @Volatile private var stopped = false
    @Volatile var speed = 1
    private val lock = ReentrantLock()       // held while the engine is stepping or being changed
    private val soundLock = Any()
    private val fps = if (solo) Native.fps(h) else Native.linkFps(both)
    val isDs = solo && Native.isDs(h)
    /** How fast the game has been running, as a percentage of a real console. */
    @Volatile var measured: Int? = null; private set
    private var pics = arrayOf<Bitmap>()
    private var turn = 0
    private val thread = Thread(::loop, "emulator").apply { start() }

    companion object {
        fun open(g: Game, rom: Rom, cheats: String, sound: Boolean): Emulator? {
            g.save.parentFile?.mkdirs()
            val h = if (rom.isDs) Native.openFile(g.path.path.toByteArray(), g.save.path.toByteArray()) else Native.open(rom.data, g.save.path.toByteArray())
            if (h == 0L) return null
            Native.cheats(h, cheats.toByteArray())
            return Emulator(h, 0, null, g, null, sound)
        }
        /** Your side of a game linked to another phone. */
        fun open(c: android.content.Context, g: Game, rom: Rom, net: NetBox, sound: Boolean): Emulator? {
            g.save.parentFile?.mkdirs()
            if (!rom.isDs) return if ((net.use { Native.netLink(it) } ?: 0L) == 0L) null else Emulator(0, 0, net, g, null, sound)
            val p = Prefs.of(c); var id = p.getInt("dsIdentity", 0)
            if (id == 0) { id = (1..0xFFFFFE).random(); p.edit().putInt("dsIdentity", id).apply() }
            Native.dsIdentity(id)
            val h = Native.openFile(g.path.path.toByteArray(), g.save.path.toByteArray())
            Native.dsIdentity(0)
            if (h == 0L) return null
            net.use { Native.netStartDs(it, h) }
            return Emulator(h, 0, net, g, null, sound)
        }
        /** Two games on this phone, joined by a cable. */
        fun open(a: Game, ra: Rom, b: Game, rb: Rom, sound: Boolean): Emulator? {
            val l = Native.linkNew()
            fun put(side: Int, g: Game, r: Rom): Boolean {
                val now = System.currentTimeMillis()
                val clock = (now + if (r.system == "GBA") java.util.TimeZone.getDefault().getOffset(now) else 0) / 1000
                return Native.linkLoad(l, side, r.data, try { g.save.readBytes() } catch (e: java.io.IOException) { ByteArray(0) }, g.auto.read() ?: ByteArray(0), clock)
            }
            if (!put(0, a, ra) || !put(1, b, rb) || !Native.linkStart(l)) { Native.linkClose(l); return null }
            return Emulator(0, l, null, a, b, sound)
        }
    }

    fun play() {
        if (stopped || !paused) return
        paused = false
        synchronized(soundLock) { startSound() }
        LockSupport.unpark(thread)
    }
    private fun startSound() { if (sound) Native.soundStart(if (solo) h else both, !solo) }
    fun pause() {
        paused = true
        synchronized(soundLock) { Native.soundStop() }
        if (stopped) return
        held = 0
        lock.withLock { if (solo) { Native.keys(h, 0); Native.touch(h, false, 0, 0); Native.flush(h) } }  // also waits for the current frame to finish
    }
    /** Stops the game and closes the save file. */
    fun close() {
        if (stopped) return
        pause()
        stopped = true
        LockSupport.unpark(thread)
        thread.join()
        net?.use { Native.netLeave(it, NetReason.OK) }
        lock.withLock {
            if (solo) { if (net != null) Native.dsUnlink(h); Native.close(h) }
            else if (net != null) net.use { Native.netFinish(it); storeNet(it); store(side, game) }
            else {
                // Let a save that's under way settle first
                var i = 0
                while (i < 900 && (i < 90 || Native.linkSaving(pair))) { Native.linkFrame(pair, 0, 0, false); i++ }
                storePair(); store(0, game); partner?.let { store(1, it) }
                Native.linkClose(pair)
            }
        }
    }
    /** Call from the main thread, like close(). */
    fun keys(k: Int) { held = k; if (!stopped && solo) Native.keys(h, k) }
    /** Stylus on the DS's bottom screen, 0-1 each way. null lifts it. */
    fun touch(p: Pair<Float, Float>?) { if (!stopped && solo) Native.touch(h, p != null, ((p?.first ?: 0f) * 256).toInt(), ((p?.second ?: 0f) * 192).toInt()) }
    fun blow() { if (!stopped) Native.blow(h, 120) }
    fun shutLid() { if (!stopped) Native.shutLid(h, 90) }
    fun reset() { lock.withLock { if (!stopped && solo) Native.reset(h) } }
    fun cheats(t: String) { lock.withLock { if (!stopped && solo) Native.cheats(h, t.toByteArray()) } }

    fun save(s: Slot): Boolean = try {
        lock.withLock {
            if (stopped || !solo) return false
            val d = Native.saveState(h) ?: return false
            d to picture().let { if (isDs) Bitmap.createBitmap(it, 0, 0, 256, 192) else it }
        }.let { (d, p) -> s.write(d, p) }
        true
    } catch (e: java.io.IOException) { false }
    fun load(s: Slot): Boolean {
        val d = s.read() ?: return false
        return lock.withLock { !stopped && solo && Native.loadState(h, d) }
    }

    // ---- saves from linked games ----
    private fun write(g: Game, d: ByteArray?) { if (d != null) try { g.save.writeSafely(d) } catch (e: java.io.IOException) {} }
    private fun storeNet(n: Long) = write(game, Native.netSave(n))
    private fun storePair() {
        val k = Native.linkSaves(pair)
        if (k == pairSaves) return
        pairSaves = k
        write(game, Native.linkSave(pair, 0)); partner?.let { write(it, Native.linkSave(pair, 1)) }
    }
    /** Where each game had got to, so it carries on from there next time. */
    private fun store(side: Int, g: Game) {
        val d = Native.linkState(both, side) ?: return
        val z = Native.linkSize(both, side)
        try { g.auto.write(d, Bitmap.createBitmap(z shr 16, z and 0xFFFF, Bitmap.Config.ARGB_8888).also { Native.linkDraw(both, side, it, 0) }) } catch (e: java.io.IOException) {}
    }

    /** Runs the next picture's worth. False if there was nothing to do yet. */
    private fun step(): Boolean {
        if (solo) {
            if (net != null && !over && (net.use { Native.netFrame(it, 0, true) } ?: 2) == 2) ended(net)
            val n = speed.coerceAtLeast(1)
            for (i in 1..n) Native.frame(h, sound && i == n)
            return true
        }
        val k = held
        if (pair != 0L) { Native.linkFrame(pair, if (chosen == 0) k else 0, if (chosen == 1) k else 0, sound); storePair(); return true }
        if (net == null || over) return false
        return when (net.use { n -> Native.netFrame(n, k, sound).also { if (it == 1) storeNet(n) } } ?: 2) { 1 -> true; 2 -> { ended(net); false }; else -> false }
    }
    private fun ended(n: NetBox) { over = true; onLinkEnd?.invoke(n.reason) }
    private fun shape() = if (solo) Native.size(h) else Native.linkSize(both, side).let { if (pair != 0L) it + (it and 0xFFFF) else it }   // two games: one above the other
    private fun draw(b: Bitmap) { if (solo) Native.draw(h, b) else if (pair != 0L) { Native.linkDraw(pair, 0, b, 0); Native.linkDraw(pair, 1, b, b.height / 2) } else Native.linkDraw(both, side, b, 0) }
    private fun picture(): Bitmap { val z = shape(); return Bitmap.createBitmap(z shr 16, z and 0xFFFF, Bitmap.Config.ARGB_8888).also { draw(it) } }

    private fun loop() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        val step = 1e9 / fps
        var next = System.nanoTime().toDouble()
        var mark = next; var count = 0; var since = 0L; var told = false
        while (!stopped) {
            if (paused) { LockSupport.parkNanos(250_000_000); next = System.nanoTime().toDouble(); mark = next; count = 0; net?.use { Native.netIdle(it, true) }; continue }
            val shown = lock.withLock {
                if (!step()) null else {
                val z = shape()
                if (pics.isEmpty() || pics[0].width != z shr 16 || pics[0].height != z and 0xFFFF) pics = Array(3) { Bitmap.createBitmap(z shr 16, z and 0xFFFF, Bitmap.Config.ARGB_8888) }
                turn = (turn + 1) % 3
                pics[turn].also { draw(it) }
                }
            }
            if (shown == null) {
                // Waiting for the other phone
                val now = System.nanoTime()
                if (since == 0L) since = now
                if (!told && now - since > 600_000_000) { told = true; onWaiting?.invoke(true) }
                LockSupport.parkNanos(1_000_000)
                continue
            }
            since = 0
            if (told) { told = false; onWaiting?.invoke(false) }
            onFrame?.invoke(shown)
            if (sound && Native.soundLost()) synchronized(soundLock) { if (!paused && Native.soundLost()) startSound() }
            if (++count == 120) { val now = System.nanoTime().toDouble(); measured = minOf(100, Math.round(120 * step / (now - mark) * 100).toInt()); mark = now; count = 0 }
            next += step
            val wait = next - System.nanoTime()
            if (wait > 0) { val until = next.toLong(); while (!stopped) { val left = until - System.nanoTime(); if (left <= 0) break; LockSupport.parkNanos(left) } } else if (wait < -1e8) next = System.nanoTime().toDouble()
        }
    }
}
