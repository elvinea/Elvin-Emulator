package com.elvinea.emulator

import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

enum class Key(val mask: Int, val label: String, val spoken: String) {
    A(1, "A", "A button"), B(2, "B", "B button"), SELECT(4, "SELECT", "Select"), START(8, "START", "Start"),
    R(256, "R", "R button"), L(512, "L", "L button"), X(1024, "X", "X button"), Y(2048, "Y", "Y button"), DPAD(0, "", "Direction pad"), FAST(0, "", "Fast forward"), MENU(0, "", "Game menu"), SWAP(0, "", "Change screen sizes")
}
const val RIGHT = 16; const val LEFT = 32; const val UP = 64; const val DOWN = 128

data class Box(val x: Float, val y: Float, val w: Float, val h: Float) {
    val right get() = x + w
    val bottom get() = y + h
    val cx get() = x + w / 2
    val cy get() = y + h / 2
    fun has(px: Float, py: Float, extraX: Float = 0f, extraY: Float = extraX) = px >= x - extraX && px <= right + extraX && py >= y - extraY && py <= bottom + extraY
    fun hits(o: Box) = x < o.right && o.x < right && y < o.bottom && o.y < bottom
}

/** Where the picture and buttons go, in dp. Pure maths, so the tests can check every phone size. */
class PadLayout(w: Float, h: Float, left: Float, top: Float, right: Float, bottom: Float, gba: Boolean, pad: Boolean = true, ds: Int = -1, private val pair: Float = 0f) {
    val screen: Box
    /** The DS's touchscreen. null for the other consoles. */
    var lower: Box? = null; private set
    val keys = LinkedHashMap<Key, Box>()
    private val shape = if (pair > 0) pair else 0.75f   // a picture's height over its width
    private val shoulders = pair == 0f || gba
    /* [pair] is set when two games are linked: their pictures are laid out like a DS's screens.
       [ds] is -1 for other consoles, otherwise 0 equal screens, 1 the bottom one bigger, 2 the top one bigger. */
    init { if (ds >= 0) screen = twoScreens(w, h, left, top, right, bottom, pad, ds) else {
        val ratio = if (gba) 240f / 160 else 160f / 144
        fun mid(x: Float, y: Float, bw: Float, bh: Float) = Box(x - bw / 2, y - bh / 2, bw, bh)
        fun fit(b: Box): Box { val fw = min(b.w, b.h * ratio); return mid(b.cx, b.cy, fw, fw / ratio) }
        val aw = w - left - right; val ah = h - top - bottom
        val x1 = w - right; val y1 = h - bottom
        if (h >= w) {
            val bar = 52f
            keys[Key.MENU] = mid(left + 34, top + bar / 2, 48f, 48f)
            keys[Key.FAST] = mid(x1 - 34, top + bar / 2, 48f, 48f)
            if (!pad) screen = fit(Box(0f, top + bar, w, ah - bar)) else {
                val sh = min(w / ratio, max(ah - 356, 120f))
                screen = Box((w - sh * ratio) / 2, top + bar, sh * ratio, sh)
                val low = y1 - 34; val from = screen.bottom
                val d = min(158f, aw * 0.40f); val ab = min(76f, aw * 0.19f)
                if (gba) {
                    keys[Key.L] = Box(left + 14, from + 12, aw * 0.27f, 46f)
                    keys[Key.R] = Box(x1 - 14 - aw * 0.27f, from + 12, aw * 0.27f, 46f)
                }
                val c = (left + x1) / 2
                keys[Key.SELECT] = mid(c - 46, low, 80f, 42f)
                keys[Key.START] = mid(c + 46, low, 80f, 42f)
                val m = (from + (if (gba) 62 else 4) + low - 24) / 2
                keys[Key.DPAD] = mid(left + 16 + d / 2, m, d, d)
                keys[Key.A] = mid(x1 - 18 - ab / 2, m - ab * 0.42f, ab, ab)
                keys[Key.B] = mid(x1 - 30 - ab * 1.5f, m + ab * 0.42f, ab, ab)
            }
        } else {
            screen = fit(Box(0f, 0f, w, h))
            keys[Key.MENU] = mid(left + 34, top + 34, 48f, 48f)
            keys[Key.FAST] = mid(x1 - 34, top + 34, 48f, 48f)
            if (pad) {
                val d = min(150f, h * 0.40f); val ab = min(72f, h * 0.19f)
                if (gba) {
                    keys[Key.L] = mid(left + 112, top + 34, 92f, 46f)
                    keys[Key.R] = mid(x1 - 112, top + 34, 92f, 46f)
                }
                val m = top + 34 + (ah - 34) * 0.46f
                keys[Key.DPAD] = mid(left + 12 + d / 2, m, d, d)
                keys[Key.A] = mid(x1 - 8 - ab / 2, m - ab * 0.5f, ab, ab)
                keys[Key.B] = mid(x1 - 16 - ab * 1.5f, m + ab * 0.42f, ab, ab)
                keys[Key.SELECT] = mid(left + 12 + d / 2, y1 - 26, 80f, 42f)
                keys[Key.START] = mid(x1 - 12 - ab, y1 - 26, 80f, 42f)
            }
        }
    } }

    private fun twoScreens(w: Float, h: Float, left: Float, top: Float, right: Float, bottom: Float, pad: Boolean, mode: Int): Box {
        fun mid(x: Float, y: Float, bw: Float, bh: Float) = Box(x - bw / 2, y - bh / 2, bw, bh)
        fun diamond(x: Float, y: Float, s: Float) {
            if (pair > 0) { val b = s * 0.46f; keys[Key.A] = mid(x + s * 0.25f, y - s * 0.16f, b, b); keys[Key.B] = mid(x - s * 0.25f, y + s * 0.16f, b, b); return }
            val b = s * 0.36f; val o = s * 0.32f
            keys[Key.A] = mid(x + o, y, b, b); keys[Key.Y] = mid(x - o, y, b, b)
            keys[Key.X] = mid(x, y - o, b, b); keys[Key.B] = mid(x, y + o, b, b)
        }
        val aw = w - left - right; val ah = h - top - bottom; val x1 = w - right; val c = (left + x1) / 2
        if (h >= w) {
            val bar = 50f; val padH = if (pad) 210f else 0f
            keys[Key.MENU] = mid(left + 34, top + bar / 2, 46f, 46f)
            keys[Key.SWAP] = mid(c, top + bar / 2, 46f, 46f)
            keys[Key.FAST] = mid(x1 - 34, top + bar / 2, 46f, 46f)
            val room = ah - bar - padH - 2
            val big = min(w * shape, if (mode == 0) room / 2 else room * 0.64f); val small = min(big, room - big)
            val h1 = if (mode == 1) small else big; val h2 = if (mode == 1) big else small
            lower = Box((w - h2 / shape) / 2, top + bar + h1 + 2, h2 / shape, h2)
            if (pad) {
                val foot = h - bottom - 12; val d = min(140f, aw * 0.37f); val m = foot - 72
                if (shoulders) keys[Key.L] = Box(left + 12, foot - 194, aw * 0.27f, 40f)
                if (shoulders) keys[Key.R] = Box(x1 - 12 - aw * 0.27f, foot - 194, aw * 0.27f, 40f)
                keys[Key.DPAD] = mid(left + 10 + d / 2, m, d, d)
                diamond(x1 - 8 - d / 2, m, d)
                val gap = min(76f, aw - 2 * d - 26)
                keys[Key.SELECT] = mid(c, m - 25, gap, 42f)
                keys[Key.START] = mid(c, m + 25, gap, 42f)
            }
            return Box((w - h1 / shape) / 2, top + bar, h1 / shape, h1)
        }
        val big = min(h / shape, aw * (if (mode == 0) 0.5f else 0.64f)); val small = min(big, aw - big)
        val w1 = if (mode == 1) small else big; val w2 = if (mode == 1) big else small
        val x = c - (w1 + w2) / 2
        lower = Box(x + w1, 0f, w2, w2 * shape)
        val foot = h - bottom - 8; val d = min(136f, h * 0.40f); val row = foot - 20
        val sel = min(70f, max(44f, (aw - 2 * d - 40 - 156) / 2))
        keys[Key.SWAP] = mid(c, row, 40f, 40f)
        keys[Key.MENU] = mid(c - 46, row, 40f, 40f)
        keys[Key.FAST] = mid(c + 46, row, 40f, 40f)
        if (pad) {
            keys[Key.SELECT] = mid(c - 72 - sel / 2, row, sel, 40f)
            keys[Key.START] = mid(c + 72 + sel / 2, row, sel, 40f)
            keys[Key.DPAD] = mid(left + 8 + d / 2, foot - d / 2, d, d)
            diamond(x1 - 8 - d / 2, foot - d / 2, d)
            if (shoulders) keys[Key.L] = Box(left + 8, foot - d - 52, 84f, 42f)
            if (shoulders) keys[Key.R] = Box(x1 - 92, foot - d - 52, 84f, 42f)
        }
        return Box(x, 0f, w1, w1 * shape)
    }

    /** Where on the touchscreen a point is, 0-1 each way, clamped to its edges. */
    fun stylus(x: Float, y: Float) = lower?.let { ((x - it.x) / it.w).coerceIn(0f, 0.999f) to ((y - it.y) / it.h).coerceIn(0f, 0.999f) }

    /** What a finger here is pressing. Between A and B it presses both. */
    fun at(x: Float, y: Float): Int {
        var m = 0
        for ((k, b) in keys) if (k.mask != 0) {
            val on = if (k == Key.A || k == Key.B || k == Key.X || k == Key.Y) hypot(x - b.cx, y - b.cy) < b.w * 0.72f else b.has(x, y, 6f, 8f)
            if (on) m = m or k.mask
        }
        return m
    }
    companion object {
        /** Which way a touch near the pad is pushing, with a small dead zone in the middle. */
        fun direction(x: Float, y: Float, b: Box, fourWay: Boolean = false, was: Int = 0): Int {
            val dx = x - b.cx; val dy = y - b.cy
            return if (hypot(dx, dy) <= b.w * 0.11f) 0 else direction(dx, dy, fourWay, was)
        }
        /** Thumbs lean, so the straight directions get two thirds of the circle and diagonals only the narrow gaps between.
         *  Once a direction is held it takes a clear change to leave it, so it can't flicker. [y] points down. */
        fun direction(x: Float, y: Float, fourWay: Boolean, was: Int): Int {
            val angle = (atan2(y, x) * 180 / PI.toFloat() + 360) % 360
            fun off(a: Int) = kotlin.math.abs(angle - a).let { min(it, 360 - it) }
            val sides = listOf(RIGHT to 0, DOWN to 90, LEFT to 180, UP to 270)
            sides.firstOrNull { it.first == was }?.let { if (off(it.second) <= (if (fourWay) 53 else 36)) return it.first }
            val near = sides.sortedBy { off(it.second) }
            return if (fourWay || off(near[0].second) <= 30) near[0].first else near[0].first or near[1].first
        }
    }
}
