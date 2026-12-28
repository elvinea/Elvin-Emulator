package com.elvinea.emulator

import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class Key(val mask: Int, val label: String, val spoken: String) {
    A(1, "A", "A button"), B(2, "B", "B button"), SELECT(4, "SELECT", "Select"), START(8, "START", "Start"),
    R(256, "R", "R button"), L(512, "L", "L button"), DPAD(0, "", "Direction pad"), FAST(0, "", "Fast forward"), MENU(0, "", "Game menu")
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
class PadLayout(w: Float, h: Float, left: Float, top: Float, right: Float, bottom: Float, gba: Boolean, pad: Boolean = true) {
    val screen: Box
    val keys = LinkedHashMap<Key, Box>()
    init {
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
    }

    /** What a finger here is pressing. Between A and B it presses both. */
    fun at(x: Float, y: Float): Int {
        var m = 0
        for ((k, b) in keys) if (k.mask != 0) {
            val on = if (k == Key.A || k == Key.B) hypot(x - b.cx, y - b.cy) < b.w * 0.72f else b.has(x, y, 6f, 8f)
            if (on) m = m or k.mask
        }
        return m
    }
    companion object {
        /** Eight-way direction for a touch near the pad, with a small dead zone in the middle. */
        fun direction(x: Float, y: Float, b: Box): Int {
            val dx = x - b.cx; val dy = y - b.cy
            if (hypot(dx, dy) <= b.w * 0.11f) return 0
            val step = ((atan2(dy, dx) / (PI.toFloat() / 4)).roundToInt() + 8) % 8
            return intArrayOf(RIGHT, RIGHT or DOWN, DOWN, DOWN or LEFT, LEFT, LEFT or UP, UP, UP or RIGHT)[step]
        }
    }
}
