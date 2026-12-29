package com.elvinea.emulator

import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.MotionEvent
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.concurrent.thread

@RunWith(AndroidJUnit4::class)
class AppTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val ins = InstrumentationRegistry.getInstrumentation()
    private val c = ins.targetContext
    @Before fun ready() { Folders.make(c) }
    private fun rom(code: String = "TEST") = c.assets.open("testrom.gba").use { it.readBytes() }.also { code.toByteArray().copyInto(it, 0xAC) }
    private fun put(name: String, code: String = "TEST") = Game(name).also { it.path.writeBytes(rom(code)); it.cheatFile.delete(); it.save.delete(); File(Folders.states, it.base).deleteRecursively() }

    @Test fun playsSavesAndLoads() {
        val g = Game("Engine Test.zip")
        ZipOutputStream(g.path.outputStream()).use { z -> z.putNextEntry(ZipEntry("dir/x.gba")); z.write(rom()); z.closeEntry() }
        g.save.delete()
        val e = Emulator.open(g, Rom.load(g), "", true)!!
        var n = 0; var last: Bitmap? = null
        e.onFrame = { n++; last = it }
        e.play(); SystemClock.sleep(2000); e.pause()
        println("FRAMES in 2s: $n")
        assertTrue("only $n frames", n > 60); assertTrue("$n frames is too fast", n < 135)
        assertEquals(240, last!!.width); assertEquals(160, last!!.height)
        val px = last!!.getPixel(232, 80); assertTrue("wrong colours %08X".format(px), px ushr 24 == 0xFF && (px shr 16 and 0xFF) > 200 && px and 0xFFFF == 0)
        val was = n; SystemClock.sleep(300); assertEquals("still running while paused", was, n)
        assertTrue(e.save(g.slot("1"))); assertNotNull(g.slot("1").picture()); assertTrue(e.load(g.slot("1"))); assertFalse(e.load(g.slot("4")))
        e.speed = 3; e.play(); SystemClock.sleep(300); e.reset(); e.close(); e.close(); e.keys(1)
        assertTrue(g.save.length() >= 32768)
    }
    private fun putDs(name: String, code: String = "TEST") = Game(name).also { g -> g.path.writeBytes(c.assets.open("testrom.nds").use { it.readBytes() }.also { code.toByteArray().copyInto(it, 0x0C) }); g.cheatFile.delete(); g.save.delete(); File(Folders.states, g.base).deleteRecursively() }
    @Test fun dsPlaysTouchesSavesAndLoads() {
        val g = putDs("DS Engine Test.nds"); val r = Rom.load(g); assertTrue(r.isDs); assertEquals("TEST", r.info["code"])
        val e = Emulator.open(g, r, "", true)!!
        var n = 0; var last: Bitmap? = null
        e.onFrame = { n++; last = it }
        e.play(); SystemClock.sleep(4000); println("FRAMES DS in 4s: $n speed ${e.measured}")
        assertTrue("only $n frames", n > 60); assertEquals(256, last!!.width); assertEquals(384, last!!.height)
        fun px() = last!!.getPixel(9, 300)
        assertTrue("%08X".format(px()), px() and 0xFF > 200)
        e.touch(0.5f to 0.5f); SystemClock.sleep(900); assertTrue("touch %08X".format(px()), px() shr 8 and 0xFF > 200); e.touch(null); SystemClock.sleep(900); assertTrue(px() and 0xFF > 200)
        e.keys(Key.A.mask); SystemClock.sleep(500); e.pause(); assertTrue(g.save.length() > 100)
        assertTrue(e.save(g.slot("1"))); assertEquals(192, g.slot("1").picture()!!.height); assertTrue(e.load(g.slot("1")))
        e.play(); SystemClock.sleep(200); e.reset(); e.close()
    }
    @Test fun dsCheats() {
        CheatEngine.start(c)
        val g = putDs("DS Cheat Test.nds", "CPUE"); val l = CheatList(g, Rom.load(g)); val m = CheatEngine.match(l.rom)!!; l.match = m
        assertTrue(m.cheats.size > 1500 && m.note.isEmpty()); val w = m.cheats.first { it.name == "Walk Through Walls" }; assertEquals("Press R+B or L+B", w.help); assertTrue(w.useful > 0)
        l.toggle(w); assertTrue(l.take(CheatEngine.addOwn(l.sets, "Mine", "02000000 00000001", "NDS"))); assertFalse(l.take(CheatEngine.addOwn(l.sets, "Bad", "02000000", "NDS")))
        assertEquals(setOf("Mine", "Walk Through Walls"), CheatList(g, l.rom).sets.map { it.name }.toSet())
    }
    @Test fun codesFromTheWeb() {
        CheatEngine.start(c); val g = putDs("Web Codes.nds"); val l = CheatList(g, Rom.load(g))
        val f = CheatEngine.find("<h3>Walk Through Walls:</h3><p>94000130 FCFF0000<br>12060C20 00002000</p><p>Call 0800 123456</p>", "NDS")
        assertEquals(listOf("Walk Through Walls"), f.map { it.name }); assertEquals(2, f[0].lines.size)
        assertTrue(l.take(CheatEngine.addFound(l.sets, f, "NDS"))); assertFalse(l.sets[0].on)
        assertTrue(CheatEngine.find("<p>hi é</p>".repeat(60000), "NDS").isEmpty())
        assertEquals("https://raw.githubusercontent.com/a/b/m/c.txt", CheatEngine.fileLink("github.com/a/b/blob/m/c.txt"))
    }
    @Test fun badFiles() {
        val g = Game("junk.zip"); g.path.writeBytes(byteArrayOf(0x50, 0x4B, 3, 4, 0, 0))
        assertThrows(Problem::class.java) { Rom.load(g) }; assertThrows(Problem::class.java) { Rom.load(Game("missing.gba")) }
        g.path.writeBytes(ByteArray(10)); assertThrows(Problem::class.java) { Rom.load(g) }; g.path.delete()
        assertNull(Folders.forFile("../x.gba")); assertNull(Folders.forFile("notes.txt"))
    }
    @Test fun cheatsEndToEnd() {
        CheatEngine.start(c)
        val g = put("Cheat Test.gba", "BPRE"); val l = CheatList(g, Rom.load(g)); val m = CheatEngine.match(l.rom)!!
        assertEquals("hack", m.kind); assertTrue(m.cheats.size > 25 && m.items.size > 300 && m.species.size > 380)
        val x = m.cheats[0]; l.toggle(x); assertTrue(l.isOn(x))
        assertTrue(l.take(CheatEngine.addItem(l.sets, l.rom, m.items[0], 99))); assertTrue(l.take(CheatEngine.addWild(l.sets, l.rom, m.species[24], 50)))
        assertTrue(l.take(CheatEngine.addOwn(l.sets, "Mine é🎮", "330042BC+0063", "GBA"))); assertFalse(l.take(CheatEngine.addOwn(l.sets, "Bad", "hello", "GBA"))); assertNotNull(l.error)
        l.toggle(x); assertFalse(l.isOn(x)); assertEquals(3, l.onCount)
        val again = CheatList(g, l.rom)
        assertEquals(l.sets.map { it.name to it.on }.toSet(), again.sets.map { it.name to it.on }.toSet()); assertEquals(4, again.sets.size)
    }
    @Test fun keysAreKeptPerRepo() {
        assertTrue(Keys.write(c, "a/b", "secret-1")); assertTrue(Keys.write(c, "a/c", "secret-2"))
        assertEquals("secret-1", Keys.read(c, "a/b")); assertEquals("secret-2", Keys.read(c, "a/c"))
        assertFalse(Prefs.of(c).all.values.any { it.toString().contains("secret-") })
        Keys.write(c, "a/b", ""); assertEquals("", Keys.read(c, "a/b")); assertEquals("secret-2", Keys.read(c, "a/c")); Keys.write(c, "a/c", "")
    }
    /** The whole copy path against a pretend GitHub, then the repo disappears. */
    @Test fun copiesFromARepoThatIsLaterDeleted() {
        val game = rom(); val sha = GameRepo.blobSha(game); var gone = false
        val srv = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) { while (!srv.isClosed) try { srv.accept().use { s ->
            val r = s.getInputStream().bufferedReader(); val path = r.readLine().split(" ")[1]; var auth = ""
            while (true) { val h = r.readLine(); if (h.isNullOrEmpty()) break; if (h.startsWith("Authorization", true)) auth = h.substringAfter(": ") }
            val (code, body) = when {
                path == "/storage" -> if (auth.isEmpty()) 200 to game else 500 to ByteArray(0)   // the key must not follow the redirect
                auth.isEmpty() || gone -> 404 to ByteArray(0)
                auth != "Bearer good" -> 401 to ByteArray(0)
                path == "/repos/me/games" -> 200 to """{"private":true,"default_branch":"main"}""".toByteArray()
                path.startsWith("/repos/me/games/git/trees/main") -> 200 to """{"tree":[{"path":"gba","type":"tree","sha":"0"},{"path":"gba/My Game.gba","type":"blob","sha":"$sha","size":${game.size}},{"path":"README.md","type":"blob","sha":"1","size":3},{"path":"big.zip","type":"blob","sha":"2","size":999999999}],"truncated":false}""".toByteArray()
                path.startsWith("/repos/me/games/releases?") -> 200 to """[{"assets":[{"id":5,"name":"Big.Game.nds","size":${game.size},"digest":"sha256:${java.security.MessageDigest.getInstance("SHA-256").digest(game).joinToString("") { "%02x".format(it) }}","updated_at":"x","state":"uploaded"},{"id":6,"name":"Bad.nds","size":${game.size},"digest":"sha256:00"}]}]""".toByteArray()
                path == "/repos/me/games/releases/assets/5" || path == "/repos/me/games/releases/assets/6" -> 302 to ByteArray(0)
                path == "/repos/me/empty" -> 200 to """{"private":false,"default_branch":"main"}""".toByteArray()
                path.startsWith("/repos/me/empty/git/trees") -> 409 to ByteArray(0)
                path.startsWith("/repos/me/games/git/blobs/") -> 200 to game
                else -> 404 to ByteArray(0)
            }
            s.getOutputStream().apply { write("HTTP/1.1 $code X\r\nContent-Length: ${body.size}\r\nConnection: close\r\n${if (code == 302) "Location: http://localhost:${srv.localPort}/storage\r\n" else ""}\r\n".toByteArray()); write(body); flush() }
        } } catch (e: java.io.IOException) {} }
        val at = "http://127.0.0.1:${srv.localPort}"
        fun repo(n: String, k: String) = GameRepo(SavedRepo("me", n), k, at)
        fun says(part: String, f: () -> Unit) = assertTrue(assertThrows(Problem::class.java) { f() }.message!!.contains(part))
        val l = repo("games", "good").list(); assertFalse(l.isPublic); assertEquals(listOf("Bad.nds", "Big.Game.nds", "My Game.gba"), l.files.map { it.name })
        val out = File(c.cacheDir, "big.bin"); var p = 0f; repo("games", "good").download(l.files[1], out) { p = it }; assertArrayEquals(game, out.readBytes()); assertEquals(1f, p); says("one piece") { repo("games", "good").download(l.files[0], out) }
        val f = l.files[2]; val g = Game(f.name); g.path.delete()
        assertEquals(Copied.NEW, CopyLog.status(c, f)); Folders.forFile(f.name)!!.replaceWith { repo("games", "good").download(f, it) }; CopyLog.done(c, f)
        assertEquals(Copied.HERE, CopyLog.status(c, f)); assertEquals(Copied.CHANGED, CopyLog.status(c, f.copy(sha = "new")))
        says("one piece") { repo("games", "good").download(f.copy(sha = "bad"), out) }
        says("access key") { repo("games", "old").list() }; says("private or deleted") { repo("games", "").list() }; says("empty") { repo("empty", "good").list() }
        gone = true; says("deleted") { repo("games", "good").list() }
        assertTrue(Game.all().contains(g)); assertEquals("GBA", Rom.load(g).system)
        srv.close(); says("Couldn't reach") { repo("games", "good").list() }
    }

    @Test fun gameLinks() {
        for ((a, b) in listOf("https://www.dropbox.com/scl/fi/a/My%20Game.zip?rlkey=k&dl=0" to "https://www.dropbox.com/scl/fi/a/My%20Game.zip?rlkey=k&dl=1",
            "https://drive.google.com/file/d/ID_1/view?usp=sharing" to "https://drive.usercontent.google.com/download?id=ID_1&export=download&confirm=t",
            "https://drive.google.com/open?id=ID_1" to "https://drive.usercontent.google.com/download?id=ID_1&export=download&confirm=t",
            "github.com/a/b/blob/main/x/y.gba" to "https://github.com/a/b/raw/main/x/y.gba", " http://my.site/g.nds\n" to "https://my.site/g.nds")) assertEquals(b, WebGame.link(a))
        for (t in listOf("", "hello", "ftp://a.b/c.gba", "file:///etc/x.gba", "https://")) assertNull(t, WebGame.link(t))
        assertEquals("My Game v1.2.zip", WebGame.name("My Game v1.2.zip", 2, true)); assertEquals("My Game v1.2.gba", WebGame.name("My Game v1.2", 2, false)); assertEquals("download.nds", WebGame.name("download.php", 3, false))
        assertEquals("x.gbc", WebGame.name("../.x.GBC", 1, false)); assertEquals("Downloaded game.gb", WebGame.name("", 1, false))
        val u = java.net.URL("https://a.b/c/My%20Game.gba?x=1")
        assertEquals("My Game.gba", WebGame.suggested(null, u)); assertEquals("a b.nds", WebGame.suggested("attachment; filename=\"a b.nds\"", u)); assertEquals("é.zip", WebGame.suggested("attachment; filename=\"x.zip\"; filename*=UTF-8''%C3%A9.zip", u))
    }
    @Test fun gameFromALink() {
        val ds = c.assets.open("testrom.nds").use { it.readBytes() }
        val srv = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) { while (!srv.isClosed) try { srv.accept().use { s ->
            val r = s.getInputStream().bufferedReader(); val path = r.readLine().split(" ")[1]; while (!r.readLine().isNullOrEmpty()) {}
            val (code, body) = when (path) {
                "/Link%20Game.gba" -> 200 to rom(); "/get?id=3" -> 200 to ds; "/go" -> 302 to ByteArray(0)
                "/page" -> 200 to "<!DOCTYPE html><html>".toByteArray(); "/a.7z" -> 200 to byteArrayOf(0x37, 0x7A, 0xBC.toByte(), 0xAF.toByte(), 1)
                "/bad.zip" -> 200 to byteArrayOf(0x50, 0x4B, 3, 4, 0, 0); "/junk.gba" -> 200 to ByteArray(4000); "/cut.gba" -> 200 to rom(); "/no" -> 403 to ByteArray(0); else -> 404 to ByteArray(0)
            }
            val more = if (code == 302) "Location: /get?id=3\r\n" else if (path == "/get?id=3") "Content-Disposition: attachment; filename=\"Link DS.nds\"\r\n" else ""
            s.getOutputStream().apply { write("HTTP/1.1 $code X\r\nContent-Length: ${body.size + if (path == "/cut.gba") 999 else 0}\r\nConnection: close\r\n$more\r\n".toByteArray()); write(body); flush() }
        } } catch (e: java.io.IOException) {} }
        fun get(p: String, stop: Boolean = false) = WebGame.fetch("http://127.0.0.1:${srv.localPort}/$p", java.util.concurrent.atomic.AtomicBoolean(stop)) {}
        listOf("Link Game.gba", "Link DS.nds").forEach { Game(it).path.delete() }
        val a = get("Link%20Game.gba"); assertEquals("Link Game.gba", a.file); assertEquals("GBA", Rom.load(a).system)
        val b = get("go"); assertEquals("Link DS.nds", b.file); assertTrue(Rom.load(b).isDs)
        for ((p, m) in listOf("page" to "web page", "a.7z" to ".7z", "bad.zip" to "in that zip", "junk.gba" to "isn't a Game Boy", "no" to "wouldn't let", "gone" to "nothing at that link", "cut.gba" to "didn't finish", "Link%20Game.gba" to "already have"))
            assertThrows(Problem::class.java) { get(p) }.message!!.let { assertTrue("$p: $it", it.contains(m)) }
        assertThrows(WebGame.Stopped::class.java) { get("Link%20Game.gba", true) }
        assertTrue(Folders.games.list()!!.none { it.startsWith(".link") }); a.path.delete(); b.path.delete(); srv.close()
    }

    // ---- the screens ----
    private fun shot(n: String) {
        ui.waitForIdle(); SystemClock.sleep(900)
        val d = File(c.getExternalFilesDir(null)!!.parentFile, "shots").apply { mkdirs() }
        ins.uiAutomation.takeScreenshot()?.let { b -> File(d, "$n.png").outputStream().use { b.compress(Bitmap.CompressFormat.PNG, 100, it) } }
    }
    private fun await(m: SemanticsMatcher) { ui.waitUntil(15000) { ui.onAllNodes(m).fetchSemanticsNodes().isNotEmpty() } }
    private fun tap(t: String) { await(hasText(t)); ui.onNodeWithText(t).performClick() }
    private fun find(g: android.view.View): PadView? = g as? PadView ?: (g as? android.view.ViewGroup)?.let { p -> (0 until p.childCount).firstNotNullOfOrNull { find(p.getChildAt(it)) } }
    private fun pad(a: MainActivity) = find(a.window.decorView)!!
    private fun touch(s: ActivityScenario<MainActivity>, k: Key, hold: Long = 200): Int {
        var x = 0f; var y = 0f; var seen = 0; lateinit var v: PadView
        s.onActivity { a -> v = pad(a); val b = v.pad.keys[k]!!; val d = a.resources.displayMetrics.density; val o = IntArray(2); v.getLocationOnScreen(o); x = o[0] + b.cx * d; y = o[1] + b.cy * d }
        val t = SystemClock.uptimeMillis()
        ins.sendPointerSync(MotionEvent.obtain(t, t, MotionEvent.ACTION_DOWN, x, y, 0)); SystemClock.sleep(hold); s.onActivity { seen = v.held }
        ins.sendPointerSync(MotionEvent.obtain(t, SystemClock.uptimeMillis(), MotionEvent.ACTION_UP, x, y, 0))
        return seen
    }
    @Test fun walkthrough() {
        val s = ActivityScenario.launch<MainActivity>(Intent(c, MainActivity::class.java).putExtra("demo", true))
        await(hasContentDescription("More for Kanto Demo")); shot("01-games")
        ui.onAllNodesWithText("Kanto Demo")[0].performClick()
        await(hasTestTag("pad")); SystemClock.sleep(1500); shot("02-play")
        assertEquals(Key.A.mask, touch(s, Key.A)); assertEquals(Key.START.mask, touch(s, Key.START)); assertEquals(Key.L.mask, touch(s, Key.L))
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }; SystemClock.sleep(2000); shot("03-play-sideways")
        assertEquals(Key.B.mask, touch(s, Key.B))
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }; SystemClock.sleep(2000)
        // Using a controller hides the buttons, and touching the screen brings them back
        s.onActivity { it.padSeen = true }; ui.waitForIdle(); SystemClock.sleep(300)
        var shown = true; s.onActivity { shown = pad(it).showPad }; assertFalse(shown)
        s.onActivity { a -> val t = SystemClock.uptimeMillis(); val v = pad(a); for (k in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) v.dispatchTouchEvent(MotionEvent.obtain(t, t, k, v.width / 2f, v.height / 2f, 0)) }
        ui.waitForIdle(); SystemClock.sleep(300); s.onActivity { shown = pad(it).showPad }; assertTrue(shown)
        touch(s, Key.FAST); shot("04-fast"); touch(s, Key.FAST)
        touch(s, Key.MENU); await(hasText("Keep playing"))
        ui.onNodeWithTag("save-1").performClick(); shot("05-menu")
        tap("Cheats"); await(hasText("Give me any item")); shot("06-cheats")
        ui.onNode(hasSetTextAction()).performTextInput("walk"); await(hasText("Walk through walls")); tap("Walk through walls"); shot("07-search")
        ui.onNodeWithContentDescription("Clear search").performClick()
        tap("Give me any item"); await(hasText("Master Ball")); shot("08-items"); tap("Master Ball")
        await(hasText("PC slot 1: Master Ball x99")); shot("09-added")
        ui.onNodeWithContentDescription("Back").performClick(); await(hasText("2 on"))
        ui.onNodeWithTag("load-1").performClick()
        ui.waitUntil(8000) { ui.onAllNodes(hasText("Keep playing")).fetchSemanticsNodes().isEmpty() }; shot("13-after-load"); assertEquals(Key.A.mask, touch(s, Key.A))
        touch(s, Key.MENU); await(hasText("Keep playing")); ui.onNode(hasScrollAction()).performScrollToNode(hasText("Restart game")); ui.onNode(hasScrollAction()).performTouchInput { swipeUp() }
        tap("Back to games"); await(hasContentDescription("More for Kanto Demo")); shot("10-games-after")
        assertTrue(Game("Kanto Demo.gba").auto.exists)
        ui.onAllNodesWithText("Sinnoh Demo")[0].performClick(); await(hasTestTag("pad")); SystemClock.sleep(3000); shot("20-ds")
        assertEquals(Key.X.mask, touch(s, Key.X)); touch(s, Key.SWAP); shot("21-ds-big-bottom")
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }; SystemClock.sleep(2500); shot("22-ds-sideways-big"); touch(s, Key.SWAP); touch(s, Key.SWAP); shot("23-ds-sideways")
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }; SystemClock.sleep(2500)
        touch(s, Key.MENU); await(hasText("Blow into the microphone")); shot("24-ds-menu"); tap("Cheats"); await(hasText("Most useful")); shot("25-ds-cheats")
        tap("Get codes from the web"); await(hasText("Use a link")); shot("27-web-codes")
        (c.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).let { m -> s.onActivity { m.setPrimaryClip(android.content.ClipData.newPlainText("x", "Rare Candy\n94000130 FFFB0000\nD2000000 00000000\n\nMax Money\n02000000 000F423F")) } }
        ui.waitForIdle(); tap("Paste"); await(hasText("2 found")); tap("Rare Candy"); shot("28-web-found"); tap("Add 1"); await(hasText("Added by you")); await(hasText("Rare Candy"))
        ui.onNodeWithContentDescription("Back").performClick(); await(hasText("Keep playing")); ui.onNode(hasScrollAction()).performScrollToNode(hasText("Keep playing")); repeat(3) { ui.onNode(hasScrollAction()).performTouchInput { swipeUp() } }; tap("Back to games"); await(hasContentDescription("Add games")); shot("26-games-ds")
        ui.onNodeWithContentDescription("Add games").performClick(); tap("Copy from a repo"); await(hasText("Add repo")); shot("11-repos")
        ui.onNodeWithContentDescription("Back").performClick()
        await(hasContentDescription("Add games")); ui.onNodeWithContentDescription("Add games").performClick(); tap("Download from a link"); await(hasText("Link to the game file"))
        ui.onNode(hasSetTextAction()).performTextInput("ftp://x"); tap("Download"); await(hasText("look like a link", substring = true)); shot("29-game-link")
        ui.onNodeWithContentDescription("Back").performClick()
        await(hasContentDescription("Settings")); ui.onNodeWithContentDescription("Settings").performClick(); shot("12-settings")
        s.close()
    }
}
