package com.elvinea.emulator

import android.graphics.Bitmap
import android.os.Process
import java.util.concurrent.locks.LockSupport
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Runs one game: a thread that steps the engine in real time, plus sound. */
class Emulator private constructor(private val h: Long, private val sound: Boolean) {
    /** Called on the game thread with each finished picture. The bitmap stays untouched for at least one more frame. */
    @Volatile var onFrame: ((Bitmap) -> Unit)? = null
    @Volatile private var paused = true
    @Volatile private var stopped = false
    @Volatile var speed = 1
    private val lock = ReentrantLock()       // held while the engine is stepping or being changed
    private val soundLock = Any()
    private val fps = Native.fps(h)
    val isDs = Native.isDs(h)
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
            return Emulator(h, sound)
        }
    }

    fun play() {
        if (stopped || !paused) return
        paused = false
        synchronized(soundLock) { if (sound) Native.soundStart(h) }
        LockSupport.unpark(thread)
    }
    fun pause() {
        paused = true
        synchronized(soundLock) { Native.soundStop() }
        if (stopped) return
        lock.withLock { Native.keys(h, 0); Native.touch(h, false, 0, 0); Native.flush(h) }  // also waits for the current frame to finish
    }
    /** Stops the game and closes the save file. */
    fun close() {
        if (stopped) return
        pause()
        stopped = true
        LockSupport.unpark(thread)
        thread.join()
        lock.withLock { Native.close(h) }
    }
    /** Call from the main thread, like close(). */
    fun keys(k: Int) { if (!stopped) Native.keys(h, k) }
    /** Stylus on the DS's bottom screen, 0-1 each way. null lifts it. */
    fun touch(p: Pair<Float, Float>?) { if (!stopped) Native.touch(h, p != null, ((p?.first ?: 0f) * 256).toInt(), ((p?.second ?: 0f) * 192).toInt()) }
    fun blow() { if (!stopped) Native.blow(h, 120) }
    fun shutLid() { if (!stopped) Native.shutLid(h, 90) }
    fun reset() { lock.withLock { if (!stopped) Native.reset(h) } }
    fun cheats(t: String) { lock.withLock { if (!stopped) Native.cheats(h, t.toByteArray()) } }

    fun save(s: Slot): Boolean = try {
        lock.withLock {
            if (stopped) return false
            val d = Native.saveState(h) ?: return false
            d to picture().let { if (isDs) Bitmap.createBitmap(it, 0, 0, 256, 192) else it }
        }.let { (d, p) -> s.write(d, p) }
        true
    } catch (e: java.io.IOException) { false }
    fun load(s: Slot): Boolean {
        val d = s.read() ?: return false
        return lock.withLock { !stopped && Native.loadState(h, d) }
    }

    private fun picture(): Bitmap { val z = Native.size(h); return Bitmap.createBitmap(z shr 16, z and 0xFFFF, Bitmap.Config.ARGB_8888).also { Native.draw(h, it) } }

    private fun loop() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        val step = 1e9 / fps
        var next = System.nanoTime().toDouble()
        var mark = next; var count = 0
        while (!stopped) {
            if (paused) { LockSupport.parkNanos(250_000_000); next = System.nanoTime().toDouble(); mark = next; count = 0; continue }
            val shown = lock.withLock {
                val n = speed.coerceAtLeast(1)
                for (i in 1..n) Native.frame(h, sound && i == n)
                val z = Native.size(h)
                if (pics.isEmpty() || pics[0].width != z shr 16 || pics[0].height != z and 0xFFFF) pics = Array(3) { Bitmap.createBitmap(z shr 16, z and 0xFFFF, Bitmap.Config.ARGB_8888) }
                turn = (turn + 1) % 3
                pics[turn].also { Native.draw(h, it) }
            }
            onFrame?.invoke(shown)
            if (sound && Native.soundLost()) synchronized(soundLock) { if (!paused && Native.soundLost()) Native.soundStart(h) }
            if (++count == 120) { val now = System.nanoTime().toDouble(); measured = minOf(100, Math.round(120 * step / (now - mark) * 100).toInt()); mark = now; count = 0 }
            next += step
            val wait = next - System.nanoTime()
            if (wait > 0) { val until = next.toLong(); while (!stopped) { val left = until - System.nanoTime(); if (left <= 0) break; LockSupport.parkNanos(left) } } else if (wait < -1e8) next = System.nanoTime().toDouble()
        }
    }
}
