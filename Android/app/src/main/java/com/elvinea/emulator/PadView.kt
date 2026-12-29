package com.elvinea.emulator

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Bundle
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeProvider

/** The picture and the on-screen buttons. One view, so several fingers and sliding between buttons work properly. */
class PadView(c: Context) : View(c) {
    var gba = true; set(v) { if (field != v) { field = v; relayout() } }
    /** -1 for other consoles, otherwise which DS screen is bigger. */
    var ds = -1; set(v) { if (field != v) { field = v; release(); relayout() } }
    var onSwap: () -> Unit = {}
    var onStylus: (Pair<Float, Float>?) -> Unit = {}
    private var pen = -1
    var showPad = true; set(v) { if (field != v) { field = v; release(); relayout() } }
    var strength = 0.6f; set(v) { field = v; invalidate() }
    var smooth = false; set(v) { field = v; invalidate() }
    var haptics = true
    var fastOn = false; set(v) { if (field != v) { field = v; invalidate() } }
    var onKeys: (Int) -> Unit = {}
    var onMenu: () -> Unit = {}
    var onFast: (Boolean) -> Unit = {}
    /** Any touch while the buttons are hidden for a controller, so they can come back. */
    var onWake: () -> Unit = {}
    private val dp = resources.displayMetrics.density
    private var safe = floatArrayOf(0f, 0f, 0f, 0f)
    var pad = PadLayout(400f, 800f, 0f, 0f, 0f, 0f, true); private set
    var held = 0; private set
    @Volatile private var frame: Bitmap? = null

    fun show(b: Bitmap) { frame = b; postInvalidateOnAnimation() }
    /** Notch and corner space, in pixels. */
    fun insets(l: Int, t: Int, r: Int, b: Int) {
        val n = floatArrayOf(l / dp, t / dp, r / dp, b / dp)
        if (!n.contentEquals(safe)) { safe = n; relayout() }
    }
    private fun relayout() {
        if (width > 0 && height > 0) pad = PadLayout(width / dp, height / dp, safe[0], safe[1], safe[2], safe[3], gba, showPad, ds)
        invalidate()
    }
    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) { release(); relayout() }

    // ---- touch ----
    private val onDpad = HashSet<Int>()
    private val live = HashSet<Int>()
    private fun lift() { if (pen >= 0) { pen = -1; onStylus(null) } }
    fun release() { lift(); live.clear(); onDpad.clear(); press(0) }
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val i = e.actionIndex; val id = e.getPointerId(i)
        if (!showPad && e.actionMasked == MotionEvent.ACTION_DOWN) onWake()
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                if (e.actionMasked == MotionEvent.ACTION_DOWN) { lift(); live.clear(); onDpad.clear() }
                val x = e.getX(i) / dp; val y = e.getY(i) / dp
                if (pad.keys[Key.MENU]?.has(x, y, 4f) == true) { release(); onMenu(); return true }
                if (pad.keys[Key.FAST]?.has(x, y, 4f) == true) { fastOn = !fastOn; onFast(fastOn); return true }
                if (pad.keys[Key.SWAP]?.has(x, y, 4f) == true) { onSwap(); return true }
                val low = pad.lower
                if (pad.keys[Key.DPAD]?.has(x, y, if (low == null) 18f else 8f) == true) { live += id; onDpad += id }
                // Buttons come first where they overlap the touchscreen
                else if (pen < 0 && low != null && low.has(x, y) && pad.at(x, y) == 0) pen = id
                else live += id
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { release(); return true }
            MotionEvent.ACTION_POINTER_UP -> { if (id == pen) lift(); live -= id; onDpad -= id }
        }
        var m = 0
        for (k in 0 until e.pointerCount) {
            val p = e.getPointerId(k)
            val x = e.getX(k) / dp; val y = e.getY(k) / dp
            if (p == pen) onStylus(pad.stylus(x, y))
            if (p !in live) continue
            m = m or if (p in onDpad) pad.keys[Key.DPAD]?.let { PadLayout.direction(x, y, it) } ?: 0 else pad.at(x, y)
        }
        press(m)
        return true
    }
    private fun press(m: Int) {
        if (m == held) return
        if (haptics && m and held.inv() != 0) performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        held = m
        onKeys(m)
        invalidate()
    }

    // ---- drawing ----
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }
    private val image = Paint()
    private val r = RectF(); private val path = Path()
    private fun grey(v: Int, a: Float) = ((a * 255).toInt().coerceIn(0, 255) shl 24) or (v shl 16) or (v shl 8) or v
    private fun tint(c: Int, a: Float) = ((a * 255).toInt().coerceIn(0, 255) shl 24) or (c and 0xFFFFFF)

    override fun onDraw(c: Canvas) {
        c.drawColor(0xFF121318.toInt())
        c.save(); c.scale(dp, dp)
        frame?.let {
            image.isFilterBitmap = smooth
            val low = pad.lower
            r.set(pad.screen.x, pad.screen.y, pad.screen.right, pad.screen.bottom)
            if (low == null || it.height != 384) c.drawBitmap(it, null, r, image) else {
                c.drawBitmap(it, topHalf, r, image)
                r.set(low.x, low.y, low.right, low.bottom); c.drawBitmap(it, bottomHalf, r, image)
            }
        }
        val s = if (height >= width) 1f else strength
        for ((k, b) in pad.keys) {
            val on = k.mask != 0 && held and k.mask != 0
            r.set(b.x, b.y, b.right, b.bottom)
            when (k) {
                Key.DPAD -> {
                    val arm = b.w * 0.34f
                    path.reset()
                    path.addRoundRect(b.cx - arm / 2, b.y, b.cx + arm / 2, b.bottom, 9f, 9f, Path.Direction.CW)
                    val bar = Path().apply { addRoundRect(b.x, b.cy - arm / 2, b.right, b.cy + arm / 2, 9f, 9f, Path.Direction.CW) }
                    path.op(bar, Path.Op.UNION)
                    fill.color = grey(61, s * 0.85f); c.drawPath(path, fill)
                    for ((m, dx, dy) in arrows) {
                        val x = b.cx + dx * b.w * 0.34f; val y = b.cy + dy * b.w * 0.34f; val q = arm * 0.2f
                        path.reset()
                        path.moveTo(x + dx * q, y + dy * q)
                        path.lineTo(x - dx * q * 0.6f + dy * q, y - dy * q * 0.6f + dx * q)
                        path.lineTo(x - dx * q * 0.6f - dy * q, y - dy * q * 0.6f - dx * q)
                        path.close()
                        fill.color = grey(if (held and m != 0) 255 else 140, maxOf(s, 0.6f)); c.drawPath(path, fill)
                    }
                }
                Key.A, Key.B, Key.X, Key.Y -> { fill.color = if (on) grey(158, 0.95f) else tint(ACCENT, s * 0.9f); c.drawOval(r, fill); label(c, k.label, b, b.w * 0.36f, s) }
                Key.SWAP -> {
                    ink.style = Paint.Style.STROKE; ink.strokeWidth = 2f; ink.color = grey(255, maxOf(s, 0.6f))
                    c.drawRoundRect(b.cx - 8, b.cy - 11, b.cx + 8, b.cy - 1, 2f, 2f, ink); c.drawRoundRect(b.cx - 8, b.cy + 2, b.cx + 8, b.cy + 12, 2f, 2f, ink)
                    ink.style = Paint.Style.FILL
                }
                Key.MENU -> { fill.color = grey(255, maxOf(s, 0.6f)); for (i in -1..1) c.drawRoundRect(b.cx - 10, b.cy + i * 6.5f - 1.2f, b.cx + 10, b.cy + i * 6.5f + 1.2f, 1.2f, 1.2f, fill) }
                Key.FAST -> {
                    if (fastOn) { fill.color = tint(ACCENT, 1f); c.drawRoundRect(b.x + 3, b.y + 3, b.right - 3, b.bottom - 3, 12f, 12f, fill) }
                    fill.color = grey(255, maxOf(s, 0.6f))
                    for (x in listOf(b.cx - 10, b.cx)) { path.reset(); path.moveTo(x, b.cy - 7); path.lineTo(x + 10, b.cy); path.lineTo(x, b.cy + 7); path.close(); c.drawPath(path, fill) }
                }
                else -> {
                    fill.color = if (on) grey(158, s * 0.95f) else grey(61, s * 0.85f)
                    val big = k == Key.L || k == Key.R
                    if (big) c.drawRoundRect(r, 13f, 13f, fill) else c.drawRoundRect(b.x + 2, b.y + 6, b.right - 2, b.bottom - 6, 15f, 15f, fill)
                    label(c, k.label, b, if (big) 17f else 11.5f, s)
                }
            }
        }
        c.restore()
    }
    private fun label(c: Canvas, t: String, b: Box, size: Float, s: Float) {
        ink.textSize = size; ink.color = grey(255, maxOf(s, 0.45f))
        c.drawText(t, b.cx, b.cy - (ink.ascent() + ink.descent()) / 2, ink)
    }

    // ---- TalkBack sees each button on its own ----
    override fun getAccessibilityNodeProvider() = object : AccessibilityNodeProvider() {
        override fun createAccessibilityNodeInfo(id: Int): AccessibilityNodeInfo {
            val v = this@PadView
            if (id == HOST_VIEW_ID) return AccessibilityNodeInfo.obtain(v).also { v.onInitializeAccessibilityNodeInfo(it); pad.keys.keys.forEach { k -> it.addChild(v, k.ordinal) } }
            val k = Key.entries[id]; val b = pad.keys[k] ?: Box(0f, 0f, 1f, 1f)
            return AccessibilityNodeInfo.obtain(v, id).apply {
                setParent(v); packageName = context.packageName; className = "android.widget.Button"; contentDescription = k.spoken
                isEnabled = true; isClickable = true; isVisibleToUser = true
                addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_CLICK)
                val at = IntArray(2); v.getLocationOnScreen(at)
                setBoundsInScreen(android.graphics.Rect(at[0] + (b.x * dp).toInt(), at[1] + (b.y * dp).toInt(), at[0] + (b.right * dp).toInt(), at[1] + (b.bottom * dp).toInt()))
            }
        }
        override fun performAction(id: Int, action: Int, args: Bundle?): Boolean {
            if (id == HOST_VIEW_ID) return performAccessibilityAction(action, args)
            if (action != AccessibilityNodeInfo.ACTION_CLICK) return false
            when (val k = Key.entries[id]) {
                Key.MENU -> onMenu()
                Key.SWAP -> onSwap()
                Key.FAST -> { fastOn = !fastOn; onFast(fastOn) }
                else -> if (k.mask != 0) { press(k.mask); postDelayed({ press(0) }, 120) }
            }
            sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_CLICKED)
            return true
        }
    }
    companion object {
        private val topHalf = android.graphics.Rect(0, 0, 256, 192)
        private val bottomHalf = android.graphics.Rect(0, 192, 256, 384)
        const val ACCENT = 0xD7493F
        private val arrows = listOf(Triple(UP, 0, -1), Triple(DOWN, 0, 1), Triple(LEFT, -1, 0), Triple(RIGHT, 1, 0))
    }
}
