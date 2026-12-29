package com.elvinea.emulator

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.hypot

class LayoutTest {
    /** No two buttons may overlap, and everything must be on screen, on every phone and tablet size. */
    @Test fun padFitsEveryScreen() {
        val phones = listOf(320 to 569, 360 to 640, 360 to 740, 360 to 800, 384 to 854, 393 to 873, 411 to 891, 412 to 915, 412 to 1004, 432 to 960, 480 to 1040, 673 to 841, 800 to 1280)
        for ((a, b) in phones) for (cut in listOf(0f, 24f, 52f)) for (nav in listOf(0f, 24f, 48f)) for (gba in listOf(true, false)) for (wide in listOf(false, true)) {
            val w = (if (wide) b else a).toFloat(); val h = (if (wide) a else b).toFloat()
            val l = if (wide) PadLayout(w, h, cut, 0f, nav, 0f, gba) else PadLayout(w, h, 0f, cut, 0f, nav, gba)
            val what = "$w x $h cut=$cut nav=$nav gba=$gba"
            val ks = l.keys.entries.toList()
            assertEquals(what, if (gba) 9 else 7, ks.size)
            for ((i, x) in ks.withIndex()) {
                val r = x.value
                assertTrue("${x.key} off screen $what $r", r.x >= 0 && r.y >= 0 && r.right <= w + .01f && r.bottom <= h + .01f)
                for (y in ks.drop(i + 1)) if (setOf(x.key, y.key) == setOf(Key.A, Key.B)) assertTrue(what, hypot(r.cx - y.value.cx, r.cy - y.value.cy) > r.w)
                else assertFalse("${x.key} $r over ${y.key} ${y.value} $what", r.hits(y.value))
                if (!wide) assertFalse("${x.key} over picture $what", r.hits(l.screen))
            }
            assertEquals(what, if (gba) 1.5f else 160f / 144, l.screen.w / l.screen.h, 0.02f)
        }
    }
    @Test fun dsPadFitsEveryScreen() {
        val round = setOf(Key.A, Key.B, Key.X, Key.Y)
        for ((a, b) in listOf(320 to 569, 360 to 640, 360 to 740, 360 to 800, 384 to 854, 393 to 873, 411 to 891, 412 to 915, 412 to 1004, 432 to 960, 480 to 1040, 673 to 841, 800 to 1280)) for (cut in listOf(0f, 24f, 52f)) for (wide in listOf(false, true)) for (mode in 0..2) {
            val w = (if (wide) b else a).toFloat(); val h = (if (wide) a else b).toFloat()
            val l = if (wide) PadLayout(w, h, cut, 0f, 0f, 0f, false, ds = mode) else PadLayout(w, h, 0f, cut, 0f, 0f, false, ds = mode)
            val what = "DS $w x $h cut=$cut mode=$mode"; val ks = l.keys.entries.toList(); val low = l.lower!!
            fun inside(r: Box) = r.x >= -.01f && r.y >= -.01f && r.right <= w + .01f && r.bottom <= h + .01f
            assertEquals(what, 12, ks.size)
            for ((i, x) in ks.withIndex()) {
                val r = x.value
                assertTrue("${x.key} off screen $what $r", inside(r))
                for (y in ks.drop(i + 1)) if (x.key in round && y.key in round) assertTrue(what, hypot(r.cx - y.value.cx, r.cy - y.value.cy) > r.w)
                else assertFalse("${x.key} $r over ${y.key} ${y.value} $what", r.hits(y.value))
                if (!wide) { assertFalse("${x.key} $r over top $what", r.hits(l.screen)); assertFalse("${x.key} $r over bottom $low $what", r.hits(low)) }
            }
            for (s in listOf(l.screen, low)) { assertTrue("$s $what", inside(s)); assertEquals(what, 4f / 3, s.w / s.h, 0.01f); assertTrue("$s small $what", s.w > 95) }
            if (mode == 1) assertTrue(what, low.w >= l.screen.w)
            val (sx, sy) = l.stylus(low.cx, low.cy)!!; assertEquals(0.5f, sx, 0.01f); assertEquals(0.5f, sy, 0.01f); assertTrue(l.stylus(-500f, 5000f)!!.let { it.first == 0f && it.second < 1f })
        }
    }
    @Test fun directions() {
        val r = Box(0f, 0f, 100f, 100f)
        assertEquals(RIGHT, PadLayout.direction(90f, 50f, r)); assertEquals(LEFT, PadLayout.direction(10f, 50f, r))
        assertEquals(UP, PadLayout.direction(50f, 5f, r)); assertEquals(DOWN, PadLayout.direction(50f, 95f, r))
        assertEquals(LEFT or UP, PadLayout.direction(15f, 15f, r)); assertEquals(0, PadLayout.direction(51f, 51f, r))
        // A thumb pushing down while leaning left still means down
        assertEquals(DOWN, PadLayout.direction(32f, 90f, r)); assertEquals(DOWN, PadLayout.direction(15f, 90f, r, true))
        for (a in 0 until 360) {
            val x = 50 + 40 * kotlin.math.cos(Math.toRadians(a.toDouble())).toFloat(); val y = 50 + 40 * kotlin.math.sin(Math.toRadians(a.toDouble())).toFloat()
            assertEquals(1, Integer.bitCount(PadLayout.direction(x, y, r, true))); assertTrue(Integer.bitCount(PadLayout.direction(x, y, r)) in 1..2)
        }
        val x = 50 - 40 * kotlin.math.cos(0.733f); val y = 50 + 40 * kotlin.math.sin(0.733f)   // 42 degrees below left
        assertEquals(LEFT, PadLayout.direction(x, y, r, true)); assertEquals(DOWN, PadLayout.direction(x, y, r, true, DOWN))
    }
    @Test fun linkedPadFitsEveryScreen() {
        for ((a, b) in listOf(320 to 569, 360 to 640, 360 to 800, 393 to 873, 412 to 915, 480 to 1040, 800 to 1280)) for (cut in listOf(0f, 24f, 52f)) for (wide in listOf(false, true)) for (gba in listOf(true, false)) {
            val w = (if (wide) b else a).toFloat(); val h = (if (wide) a else b).toFloat(); val ratio = if (gba) 2f / 3 else 0.9f
            val l = if (wide) PadLayout(w, h, cut, 0f, 0f, 0f, gba, ds = 0, pair = ratio) else PadLayout(w, h, 0f, cut, 0f, 0f, gba, ds = 0, pair = ratio)
            val what = "linked $w x $h cut=$cut gba=$gba"; val ks = l.keys.entries.toList(); assertEquals(what, if (gba) 10 else 8, ks.size)
            fun inside(r: Box) = r.x >= -.01f && r.y >= -.01f && r.right <= w + .01f && r.bottom <= h + .01f
            for ((i, k) in ks.withIndex()) {
                assertTrue("${k.key} $what", inside(k.value))
                for (y in ks.drop(i + 1)) if (setOf(k.key, y.key) != setOf(Key.A, Key.B)) assertFalse("${k.key} over ${y.key} $what", k.value.hits(y.value))
                if (!wide) for (s in listOf(l.screen, l.lower!!)) assertFalse("${k.key} over a picture $what", k.value.hits(s))
            }
            for (s in listOf(l.screen, l.lower!!)) { assertTrue(what, inside(s)); assertEquals(what, ratio, s.h / s.w, 0.01f) }
        }
    }
    @Test fun repoLinks() {
        for (t in listOf("https://github.com/me/my-games", "github.com/me/my-games.git", " me/my-games ", "https://www.github.com/me/my-games/tree/main/gba?x=1", "git@github.com:me/my-games.git", "ssh://git@github.com/me/my-games.git", "https://github.com/me/my-games/#readme", "ME/My-Games")) assertEquals(t, "me/my-games", SavedRepo.parse(t)?.id)
        for (t in listOf("", "me", "https://example.com/me/games", "https://github.com/me", "me/..", "a b/c", "x@y.com/z", "https://github.com.evil.com/me/games")) assertNull(t, SavedRepo.parse(t))
    }
    @Test fun titlesAndFingerprint() {
        assertEquals("Pokemon: FireRed Version", Game("Pokemon_ FireRed Version (USA) [!].zip").title)
        assertEquals("The Legend of Zelda - The Minish Cap", Game("Legend of Zelda, The - The Minish Cap (USA).gba").title)
        assertEquals("The Legend of Zelda: The Minish Cap", Game("Legend of Zelda, The_ The Minish Cap.zip").title)
        assertEquals("Pokemon Platinum", Game("Pokemon.Platinum.zip").title); assertEquals("Mario v1.2", Game("Mario v1.2.nds").title)
        assertEquals("(E)", Game("(E).gba").title)
        assertEquals("b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0", GameRepo.blobSha("hello".toByteArray()))
    }
}
