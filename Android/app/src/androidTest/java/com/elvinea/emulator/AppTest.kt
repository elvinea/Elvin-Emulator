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
    /** An R4's cheat file, made here with one folder and one cheat in it. */
    @Test fun r4File() {
        val head = c.assets.open("testrom.nds").use { it.readBytes() }.copyOf(512); val rom = Rom(head, "x.nds", true)
        val crc = java.util.zip.CRC32().apply { update(head) }.value.inv().toInt()
        fun made(id: Int): ByteArray = java.nio.ByteBuffer.allocate(0x120 + 72 + 8).order(java.nio.ByteOrder.LITTLE_ENDIAN).apply {
            put("R4 CheatCode".toByteArray()); position(0x4C); putInt(0x594153D5); position(0x100); put(head, 12, 4); putInt(id); putInt(0x120); position(0x120)
            put("Gam\u0000".toByteArray()); putInt(2); position(position() + 32); putInt(0x10000001); put("Money\u0000\u0000\u0000".toByteArray()); putInt(5); put("Max\u0000L\u0000\u0000\u0000".toByteArray()); putInt(2); putInt(0x02001234); putInt(0x000F423F)
        }.array()
        val f = R4Cheats.codes(made(crc), rom); assertEquals(listOf("Money: Max (L)"), f.map { it.name }); assertEquals(listOf("02001234 000F423F"), f[0].lines); assertTrue(R4Cheats.isOne(made(crc)))
        try { R4Cheats.codes(made(1), rom); fail() } catch (e: Problem) { assertTrue(e.message!!.contains("exact version")) }
        try { R4Cheats.codes(ByteArray(3), rom); fail() } catch (e: Problem) { }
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

    @Test fun savesBackUpAndRestore() {
        val g = put("Vault é Test.gba"); File(Vault.folder, g.base).deleteRecursively()
        val old = ByteArray(32768) { 7 }; val new = ByteArray(32768) { (it / 3).toByte() }
        assertThrows(Problem::class.java) { Vault.zip(g) }
        g.save.writeBytes(old); val st = File(Folders.states, g.base).apply { mkdirs() }; File(st, "auto.state").writeText("state"); File(st, "1.state").writeText("one")
        val zip = Vault.zip(g)
        // Restoring keeps the old save, and forgets the old place in the game so it can't bring the old save back
        Vault.restore(new, g); assertArrayEquals(new, g.save.readBytes()); assertFalse(g.auto.exists); assertEquals(1, Vault.kept(g).size)
        Vault.goBack(g, Vault.kept(g)[0]); assertArrayEquals(old, g.save.readBytes()); assertTrue(g.auto.exists)
        Vault.restore(new, g); Vault.restore(zip, g); assertArrayEquals(old, g.save.readBytes())
        g.save.writeBytes(new); assertEquals(1, Vault.restoreAll(zip)); assertArrayEquals(old, g.save.readBytes()); assertEquals("one", File(st, "1.state").readText())
        for (bad in listOf(rom(), "<!DOCTYPE html>".toByteArray() + ByteArray(900), ByteArray(10))) assertThrows(Problem::class.java) { Vault.restore(bad, g) }
        assertThrows(Problem::class.java) { Vault.restoreAll(zip.copyOf(60)) }
        assertArrayEquals(old, Vault.plain(old + ByteArray(106) + "|-DESMUME SAVE-|".toByteArray())); assertArrayEquals(old, g.save.readBytes()); g.path.delete()
    }
    private fun putLink(n: String) = Game(n).also { g -> g.path.writeBytes(c.assets.open("linktest.gba").use { it.readBytes() }); g.save.delete(); File(Folders.states, g.base).deleteRecursively() }
    @Test fun twoGamesOnThisPhone() {
        val a = putLink("Link A.gba"); val b = putLink("Link B.gba"); val e = Emulator.open(a, Rom.load(a), b, Rom.load(b), true)!!
        var last: Bitmap? = null; e.onFrame = { last = it }; e.play(); SystemClock.sleep(1500); e.chosen = 1; e.keys(1); SystemClock.sleep(1500); e.close()
        assertEquals(240, last!!.width); assertEquals(320, last!!.height)
        assertNotEquals(0xFF.toByte(), b.save.readBytes()[0]); assertFalse("only the second game saved", Vault.hasSave(a)); assertTrue(a.auto.exists && b.auto.exists); a.path.delete(); b.path.delete()
    }
    /** Two whole sessions over a real network connection, on one phone. */
    @Test fun twoPhones() {
        val a = putLink("Phone A.gba"); val b = putLink("Phone B.gba"); Prefs.of(c).edit().putString("linkName", "James").apply()
        lateinit var host: LinkSession; lateinit var guest: LinkSession; val scope = kotlinx.coroutines.MainScope(); val ready = java.util.concurrent.CountDownLatch(2)
        fun until(s: Int, f: () -> Boolean): Boolean { val t = SystemClock.uptimeMillis(); while (SystemClock.uptimeMillis() - t < s * 1000) { var ok = false; ins.runOnMainSync { ok = f() }; if (ok) return true; SystemClock.sleep(30) }; return false }
        ins.runOnMainSync { host = LinkSession(c, a, Rom.load(a), scope); guest = LinkSession(c, b, Rom.load(b), scope); host.onReady = { ready.countDown() }; guest.onReady = { ready.countDown() }; host.startHosting(false); guest.startLooking(false); guest.join("127.0.0.1") }
        assertTrue("${host.phase} ${guest.phase} ${(guest.phase as? LinkSession.Phase.Ended)?.why}", until(10) { host.phase is LinkSession.Phase.Asked }); (host.phase as LinkSession.Phase.Asked).let { assertEquals("James", it.name); assertEquals("Phone B", it.title) }
        ins.runOnMainSync { host.accept() }; assertTrue(ready.await(20, java.util.concurrent.TimeUnit.SECONDS))
        val x = Emulator.open(c, a, Rom.load(a), host.box!!, false)!!; val y = Emulator.open(c, b, Rom.load(b), guest.box!!, false)!!
        var nx = 0; var ny = 0; var why = -1; x.onFrame = { nx++ }; y.onFrame = { ny++ }; y.onLinkEnd = { why = it }
        x.play(); y.play(); SystemClock.sleep(1000); x.keys(1); SystemClock.sleep(500); x.keys(0); SystemClock.sleep(3000); println("FRAMES linked: $nx $ny")
        assertTrue("$nx $ny", nx > 60 && ny > 60); assertNotEquals("saved while playing", 0xFF.toByte(), a.save.readBytes().firstOrNull() ?: 0xFF.toByte())
        x.close(); ins.runOnMainSync { host.finish(null) }; assertTrue(until(5) { why >= 0 }); assertEquals(NetReason.LEFT, why); y.close(); ins.runOnMainSync { guest.finish(null) }
        assertFalse("only the host saved", Vault.hasSave(b)); assertTrue(a.auto.exists && b.auto.exists); SystemClock.sleep(1000); a.path.delete(); b.path.delete()
    }

    /** The bank: every way in and out, on real files. */
    @Test fun bank() {
        PokeBank.folder.deleteRecursively()
        fun seed(k: String, n: String) = Game(n).also { g -> g.path.writeText("x"); File(Folders.states, g.base).deleteRecursively(); c.assets.open("practice-$k.sav").use { g.save.writeBytes(it.readBytes()) } }
        val e = seed("e", "Bank E.gba"); val g2 = seed("c", "Bank C.gbc"); val y = seed("y", "Bank Y.gb"); val junk = Game("Bank Junk.gba").also { it.path.writeText("x"); it.save.writeBytes(ByteArray(131072) { 7 }) }
        val b = PokeBank(c); fun at(g: Game?) = b.places.first { it.id == (g?.file ?: "") }
        assertTrue(b.others.any { it.first.file == junk.file }); assertEquals("Sam", at(e).trainer); assertEquals(2, at(g2).gen)
        fun find(n: String, g: Game?): Triple<Mon, Int, Int>? { val p = at(g); for (x in (if (p.isBank) 0 else -1) until 4) b.mons(p, x).forEachIndexed { i, m -> if (m?.name == n) return Triple(m, x, i) }; return null }
        fun refused(f: () -> Unit) = try { f(); fail("should have been refused") } catch (x: Problem) { assertFalse(x.message.isNullOrEmpty()) }
        fun go(n: String, from: Game?, to: Game?) { val (m, x, i) = find(n, from)!!; b.move(m, at(from), x, i, at(to)); assertNull(find(n, from)); assertNotNull(find(n, to)) }
        g2.auto.let { File(File(Folders.states, g2.base), "auto.state").apply { parentFile!!.mkdirs(); writeText("old") } }
        go("Kadabra", g2, null); assertFalse(g2.auto.exists); assertTrue(Vault.kept(g2).isNotEmpty())
        find("Kadabra", null)!!.let { (m, x, i) -> assertEquals("Alakazam", m.evolves); b.evolve(m, at(null), x, i) }
        assertTrue(b.plan(find("Alakazam", null)!!.first, at(e)).notes.isNotEmpty()); go("Alakazam", null, e); assertEquals(0, b.count)
        find("Alakazam", e)!!.first.let { assertEquals(3, it.gen); assertEquals(29, it.level); assertEquals("Sam", it.trainer); assertTrue(it.nature.isNotEmpty()) }
        go("Alakazam", e, g2); go("Alakazam", g2, y); refused { b.plan(find("Togepi", g2)!!.first, at(y)) }; refused { b.plan(find("Latios", e)!!.first, at(y)) }
        go("Latios", e, null); assertEquals(1, PokeBank(c).count); refused { b.add("no".toByteArray()) }; refused { b.add(ByteArray(0)) }
        assertEquals(1, b.ticket(3, at(e))); b.give(3, at(e)); assertEquals(2, b.ticket(3, at(e))); assertEquals(0, b.ticket(3, at(g2)))
        go("Pikachu", y, null); refused { val (m, x, i) = find("Squirtle", y)!!; b.move(m, at(y), x, i, at(null)) }; assertNotNull(find("Squirtle", y))
        val zip = Vault.zip(null); b.release(0, 0); assertEquals(1, b.count); Vault.restoreAll(zip); b.load(); assertEquals(2, b.count)
        val raw = c.assets.open("practice-c.sav").use { it.readBytes() }; val loose = b.keepSave(raw, "Events.sav")!!; assertEquals("Events", loose.title); assertTrue(loose.loose); assertNull(b.keepSave(ByteArray(32768), "x.sav"))
        assertEquals(1, b.ticket(4, loose)); b.give(4, loose); assertEquals(2, b.ticket(4, loose)); assertEquals(0, b.ticket(4, at(e)))
        val all = Vault.zip(null); b.remove(loose); assertFalse(loose in b.places); Vault.restoreAll(all); b.load(); assertTrue(loose in b.places); assertEquals(2, b.ticket(4, loose))
        val t = PokeBank(c, true); assertEquals(6, t.places.size)
        // Picked up together, put down together, sorted, named, and the names come back from a backup
        fun bag(k: PokeBank, p: PokeBank.Place) = (0 until p.boxes).flatMap { x -> k.mons(p, x).mapIndexedNotNull { i, m -> m?.let { PokeBank.Carry(it, x, i) } } }
        fun data(l: List<PokeBank.Carry>) = l.map { it.mon.data.joinToString() }.sorted()
        val plat = t.places.first { it.id == "pt" }; val store = t.places.first { it.isBank }; val lot = bag(t, plat); assertTrue(lot.size > 2)
        assertEquals(lot.size, t.arrange(lot, plat, store, 2, 28)); assertTrue(bag(t, plat).isEmpty()); assertNotNull(t.mons(store, 3)[0]); assertNull(t.mons(store, 2)[27])
        refused { t.arrange(lot, plat, store, 0) }; t.sort(store, null, PokeBank.Order.NUMBER); val order = bag(t, store); assertEquals(data(lot), data(order)); assertEquals(order.map { it.mon.species }.sorted(), order.map { it.mon.species }); assertEquals(lot.size, t.counts(store)[0])
        t.sort(store, 0, PokeBank.Order.TYPE); val typed = bag(t, store); t.arrange(typed, store, plat, 1); assertEquals(data(lot), data(bag(t, plat))); assertEquals(0, t.count)
        for (k in listOf("y", "c", "e", "pt", "b2w2")) { val p = t.places.first { it.id == k }; val was = data(bag(t, p)); for (o in PokeBank.Order.entries) { t.sort(p, p.current, o); t.sort(p, null, o); assertEquals("$k $o", was, data(bag(t, p))) } }
        t.startAgain()
        b.rename(4, " Shinies "); assertEquals("Shinies", b.boxName(at(null), 4)); assertEquals("Shinies", PokeBank(c).boxName(at(null), 4)); b.rename(4, ""); assertEquals("Box 5", b.boxName(at(null), 4))
        // Mystery Gift: a made-up Platinum card that gives an item, in, seen, full, and out again
        val pt = t.places.first { it.id == "pt" }; assertTrue(GameEvent.all(c).size > 250)
        fun card(id: Int) = ByteArray(0x358).also { d -> d[0] = 3; d[4] = 1; d[0x104] = 0x2B; d[0x105] = 1; d[0x106] = -1; d[0x107] = -1; d[0x14D] = 0x10; d[0x150] = id.toByte(); d[0x152] = 13 }
        for (i in 1..3) { t.gift(card(i), pt); assertEquals(i, t.gifts(pt).first.size) }
        assertEquals("A", t.gifts(pt).first[0].title); assertTrue(t.gifts(pt).first.all { it.waiting }); refused { t.gift(card(4), pt) }; t.removeGift(1, pt); assertEquals(listOf(0, 2), t.gifts(pt).first.map { it.at }); t.startAgain(); assertEquals(0, t.gifts(pt).first.size)
        assertTrue(GameEvent.all(c).any { it.name == "Member Card" && it.fits(pt) && !it.canBank })
        assertEquals(649, DexPage.all.size); assertEquals(93, DexPage.at(94).from); assertEquals("Trade", DexPage.at(94).how); assertEquals(listOf("Dragon", "Ground"), DexPage.at(445).types); assertEquals(7, DexPage.at(133).to.size)
        assertEquals(listOf("pt", "b2w2"), t.yours[445]!!.map { it.place.id }); assertFalse(t.has(150)); assertTrue(t.dexCount > 20)
        for (g in listOf(e, g2, y, junk)) { g.path.delete(); g.save.delete(); File(Vault.folder, g.base).deleteRecursively() }; PokeBank.folder.deleteRecursively()
    }
    /** An invite, end to end, on one phone. */
    @Test fun invites() { LinkSession.near = true; invite() }
    /** The same, asking the router and the internet too. Run by itself, last: see ci-test.sh. */
    @Test fun invitesOutside() { org.junit.Assume.assumeTrue(androidx.test.platform.app.InstrumentationRegistry.getArguments().getString("outside") == "yes"); LinkSession.near = false; repeat(6) { println("INVITE round $it"); invite() } }
    private fun invite() {
        val a = putLink("Far A.gba"); val b = putLink("Far B.gba"); Prefs.of(c).edit().putString("linkName", "James").apply()
        lateinit var host: LinkSession; lateinit var guest: LinkSession; val scope = kotlinx.coroutines.MainScope(); val ready = java.util.concurrent.CountDownLatch(2)
        fun until(s: Int, f: () -> Boolean): Boolean { val t = SystemClock.uptimeMillis(); while (SystemClock.uptimeMillis() - t < s * 1000) { var ok = false; ins.runOnMainSync { ok = f() }; if (ok) return true; SystemClock.sleep(30) }; return false }
        ins.runOnMainSync { host = LinkSession(c, a, Rom.load(a), scope); guest = LinkSession(c, b, Rom.load(b), scope); host.onReady = { ready.countDown() }; guest.onReady = { ready.countDown() }; host.startInviting() }
        assertTrue("no link: ${host.phase}", until(20) { host.link != null }); println("INVITE ${host.link} doors ${host.doors}")
        assertEquals("James", FarWire.read("Hi! ${host.link}")!!.name); assertEquals("GBA", FarWire.read(host.link!!)!!.system); assertNull(FarWire.read("hello"))
        ins.runOnMainSync { assertFalse(host.reply("hello")); assertNotNull(host.trouble); assertFalse(host.reply(host.link!!)); guest.joinInvite("nothing here"); assertNotNull(guest.trouble); guest.joinInvite("Hi! ${host.link}") }
        assertTrue("${host.phase} ${guest.phase}", until(20) { host.phase is LinkSession.Phase.Asked }); ins.runOnMainSync { host.accept() }; assertTrue(ready.await(20, java.util.concurrent.TimeUnit.SECONDS))
        val x = Emulator.open(c, a, Rom.load(a), host.box!!, false)!!; val y = Emulator.open(c, b, Rom.load(b), guest.box!!, false)!!
        var nx = 0; var ny = 0; var why = -1; x.onFrame = { nx++ }; y.onFrame = { ny++ }; y.onLinkEnd = { why = it }
        x.play(); y.play(); SystemClock.sleep(3000); assertTrue("$nx $ny", nx > 40 && ny > 40)
        x.close(); ins.runOnMainSync { host.finish(null) }; assertTrue(until(5) { why >= 0 }); assertEquals(NetReason.LEFT, why); y.close(); ins.runOnMainSync { guest.finish(null) }
        SystemClock.sleep(1500); a.path.delete(); b.path.delete()
    }

    // ---- the screens ----
    private fun shot(n: String) {
        ui.waitForIdle(); SystemClock.sleep(900)
        val d = File(c.getExternalFilesDir(null)!!.parentFile, "shots").apply { mkdirs() }
        ins.uiAutomation.takeScreenshot()?.let { b -> File(d, "$n.png").outputStream().use { b.compress(Bitmap.CompressFormat.PNG, 100, it) } }
    }
    private fun await(m: SemanticsMatcher) = try { ui.waitUntil(15000) { ui.onAllNodes(m).fetchSemanticsNodes().isNotEmpty() } } catch (e: ComposeTimeoutException) { shot("99-stuck"); throw AssertionError("never saw ${m.description}", e) }
    private fun tap(t: String) { await(hasText(t)); ui.onNodeWithText(t).performClick() }
    private fun find(g: android.view.View): PadView? = g as? PadView ?: (g as? android.view.ViewGroup)?.let { p -> (0 until p.childCount).firstNotNullOfOrNull { find(p.getChildAt(it)) } }
    private fun pad(a: MainActivity) = find(a.window.decorView)!!
    /** Presses one of the on-screen buttons. Goes straight to the view: the system refuses made-up touches while its own bars or pop-ups are moving. */
    private fun touch(s: ActivityScenario<MainActivity>, k: Key, hold: Long = 200): Int {
        var seen = 0; val t = SystemClock.uptimeMillis()
        fun send(a: MainActivity, what: Int) { val v = pad(a); val b = v.pad.keys[k]!!; val d = a.resources.displayMetrics.density; MotionEvent.obtain(t, SystemClock.uptimeMillis(), what, b.cx * d, b.cy * d, 0).let { v.dispatchTouchEvent(it); it.recycle() } }
        s.onActivity { send(it, MotionEvent.ACTION_DOWN) }; SystemClock.sleep(hold)
        s.onActivity { a -> find(a.window.decorView)?.let { seen = it.held; send(a, MotionEvent.ACTION_UP) } }
        return seen
    }
    private fun tapDesc(t: String) { await(hasContentDescription(t)); ui.onNodeWithContentDescription(t).performClick() }
    private fun leave(s: ActivityScenario<MainActivity>) { touch(s, Key.MENU); await(hasText("Keep playing")); ui.onNode(hasScrollAction()).performScrollToNode(hasText("Restart game")); repeat(3) { ui.onNode(hasScrollAction()).performTouchInput { swipeUp() } }; tap("Leave game"); await(hasContentDescription("Play")) }
    @Test fun walkthrough() {
        val s = ActivityScenario.launch<MainActivity>(Intent(c, MainActivity::class.java).putExtra("demo", true))
        await(hasContentDescription("Kanto Demo")); shot("01-games")
        tapDesc("Kanto Demo"); await(hasContentDescription("Play")); shot("02-game-new"); tapDesc("Play")
        await(hasTestTag("pad")); SystemClock.sleep(1500); shot("03-play")
        assertEquals(Key.A.mask, touch(s, Key.A)); assertEquals(Key.START.mask, touch(s, Key.START)); assertEquals(Key.L.mask, touch(s, Key.L))
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }; SystemClock.sleep(2000); shot("04-play-sideways")
        assertEquals(Key.B.mask, touch(s, Key.B))
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }; SystemClock.sleep(2000)
        // Using a controller hides the buttons, and touching the screen brings them back
        s.onActivity { it.padSeen = true }; ui.waitForIdle(); SystemClock.sleep(300)
        var shown = true; s.onActivity { shown = pad(it).showPad }; assertFalse(shown)
        s.onActivity { a -> val t = SystemClock.uptimeMillis(); val v = pad(a); for (k in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) v.dispatchTouchEvent(MotionEvent.obtain(t, t, k, v.width / 2f, v.height / 2f, 0)) }
        ui.waitForIdle(); SystemClock.sleep(300); s.onActivity { shown = pad(it).showPad }; assertTrue(shown)
        touch(s, Key.FAST); shot("05-fast"); touch(s, Key.FAST)
        touch(s, Key.MENU); await(hasText("Keep playing"))
        ui.onNodeWithTag("save-1").performClick(); shot("06-menu")
        tap("Cheats"); await(hasText("Give me any item")); shot("07-cheats")
        ui.onNode(hasSetTextAction()).performTextInput("walk"); await(hasText("Walk through walls")); tap("Walk through walls")
        ui.onNodeWithContentDescription("Clear search").performClick()
        tap("Give me any item"); await(hasText("Master Ball")); tap("Master Ball")
        await(hasText("PC slot 1: Master Ball x99")); shot("08-added")
        ui.onNodeWithContentDescription("Back").performClick(); await(hasText("2 on"))
        ui.onNodeWithTag("load-1").performClick()
        ui.waitUntil(8000) { ui.onAllNodes(hasText("Keep playing")).fetchSemanticsNodes().isEmpty() }; assertEquals(Key.A.mask, touch(s, Key.A))
        leave(s); shot("10-game-played"); assertTrue(Game("Kanto Demo.gba").auto.exists)
        ui.onNodeWithTag("slot-1").performClick(); await(hasText("Play from here")); shot("11-slot"); tap("Play from here"); await(hasTestTag("pad")); SystemClock.sleep(800); leave(s)
        tap("Back up"); await(hasText("The game's save (.sav)")); shot("12-back-up"); tap("Cancel"); tap("Restore"); await(hasText("From a link")); shot("13-restore"); tap("Cancel")
        tap("Link up"); await(hasText("With another phone")); shot("14-link"); tap("Host"); await(hasText("Waiting for someone to join")); shot("15-hosting"); ui.onNodeWithContentDescription("Back").performClick(); LinkSession.near = true; tap("Host online"); await(hasText("Send the link")); shot("15b-inviting"); ui.onNodeWithContentDescription("Back").performClick()
        tap("Join"); await(hasText("Can't see them?")); shot("16-joining"); ui.onNodeWithContentDescription("Back").performClick()
        await(hasText("Host")); ui.onNode(hasScrollAction()).performScrollToNode(hasText("Hyrule Demo")); tap("Hyrule Demo"); await(hasTestTag("pad")); SystemClock.sleep(1500); shot("17-two-games")
        touch(s, Key.SWAP); s.onActivity { assertEquals(1, pad(it).chosen) }; shot("18-other-game")
        touch(s, Key.MENU); await(hasText("Unplug and go back")); shot("19-link-menu"); tap("Unplug and go back"); tap("Unplug"); tapDesc("Back to games")
        await(hasContentDescription("Carry on")); shot("20-games-after"); ui.onNodeWithTag("tab-ds").performClick(); await(hasContentDescription("Sinnoh Demo")); shot("21-ds-games")
        tapDesc("Sinnoh Demo"); await(hasContentDescription("Play")); shot("22-ds-game"); tapDesc("Play"); await(hasTestTag("pad")); SystemClock.sleep(3000); shot("23-ds")
        assertEquals(Key.X.mask, touch(s, Key.X)); touch(s, Key.SWAP); shot("24-ds-big-bottom")
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }; SystemClock.sleep(2500); touch(s, Key.SWAP); touch(s, Key.SWAP); shot("25-ds-sideways")
        s.onActivity { it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }; SystemClock.sleep(2500)
        touch(s, Key.MENU); await(hasText("Blow into the microphone")); shot("26-ds-menu"); tap("Cheats"); await(hasText("Most useful")); shot("27-ds-cheats")
        tap("Get codes from the web"); await(hasText("Use a link"))
        (c.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).let { m -> s.onActivity { m.setPrimaryClip(android.content.ClipData.newPlainText("x", "Rare Candy\n94000130 FFFB0000\nD2000000 00000000\n\nMax Money\n02101D40 000F423F")) } }
        ui.waitForIdle(); tap("Paste"); await(hasText("2 found")); tap("Rare Candy"); shot("28-web-found"); tap("Add 1"); await(hasText("Added by you")); await(hasText("Rare Candy"))
        ui.onNodeWithContentDescription("Back").performClick(); await(hasText("Keep playing")); tap("Keep playing"); SystemClock.sleep(1000); leave(s); tapDesc("Back to games")
        // The bank: out of a game, evolved, a ticket, and a practice move
        tapDesc("Bank"); await(hasTestTag("place-Mushroom Demo.gba")); ui.onNodeWithTag("place-Mushroom Demo.gba").performClick(); await(hasContentDescription("Clamperl, level 25")); shot("31-bank-game")
        fun to(id: String) { ui.onNode(hasScrollAction()).performScrollToNode(hasTestTag("to-$id")); ui.onNodeWithTag("to-$id").performClick() }
        tapDesc("Clamperl, level 25"); await(hasTestTag("evolve")); shot("32-bank-one"); to(""); await(hasText("Move")); shot("33-bank-ask"); tap("Move"); tap("OK")
        ui.onNodeWithTag("place-").performClick(); await(hasContentDescription("Clamperl, level 25")); shot("34-bank"); tapDesc("Clamperl, level 25"); await(hasTestTag("evolve")); ui.onNodeWithTag("evolve").performClick(); tap("Evolve"); tap("OK"); await(hasContentDescription("Huntail, level 25"))
        ui.onNodeWithTag("dex").performClick(); await(hasContentDescription("Bulbasaur, number 1, missing")); shot("39-dex"); tap("Caught"); ui.onAllNodes(hasScrollAction()).onLast().performScrollToNode(hasContentDescription("Huntail, number 367, you have it")); tapDesc("Huntail, number 367, you have it"); await(hasText("Trade holding Deep Sea Tooth")); shot("40-dex-one")
        ui.onNode(hasText("Box 1")).performClick(); await(hasContentDescription("Huntail, level 25"))
        // Picked up, carried to another box, put down, sorted, and the box named
        tapDesc("Pick up"); tapDesc("Huntail, level 25"); shot("45-bank-carry"); tapDesc("Next box"); tapDesc("Space 6"); await(hasContentDescription("Huntail, level 25")); ui.onAllNodes(hasContentDescription("Space 1")).assertCountEquals(0); tapDesc("Stop picking up")
        tapDesc("Sort"); await(hasText("Sort every box by")); shot("46-bank-sort"); ui.onNodeWithTag("sort-NAME").performClick(); ui.onNodeWithTag("boxes").performClick(); tapDesc("Name box 2"); ui.onNode(hasSetTextAction()).performTextInput("Trades"); tap("Save"); await(hasText("Trades")); shot("47-bank-boxes"); ui.onNodeWithTag("box-2").performClick(); await(hasContentDescription("Huntail, level 25"))
        tapDesc("Events"); await(hasTestTag("event-list")); shot("35-events"); ui.onNode(hasScrollAction()).performScrollToNode(hasText("Old Sea Map")); tap("Old Sea Map"); tap("OK"); ui.onNodeWithContentDescription("Back").performClick()
        tapDesc("More"); tap("Practise with pretend saves"); await(hasTestTag("place-pt")); ui.onNodeWithTag("place-pt").performScrollTo().performClick(); await(hasContentDescription("Garchomp, level 52")); shot("36-practice"); tapDesc("Garchomp, level 52"); await(hasText("Pokémon")); to("b2w2"); shot("37-practice-where"); tap("Move"); tap("OK")
        // The event list, for real: a card from the gallery into the practice Platinum
        tapDesc("Events"); await(hasTestTag("event-list")); ui.onNodeWithTag("event-list").performClick(); await(hasTestTag("event-TCGWC Pikachu")); shot("41-event-list"); ui.onNode(hasSetTextAction()).performTextInput("member"); await(hasTestTag("event-Member Card")); ui.onNodeWithTag("event-Member Card").performClick(); await(hasText("Mystery Gift in Platinum")); shot("42-event-where"); tap("Mystery Gift in Platinum"); await(hasText("Poké Mart", substring = true)); tap("OK")
        ui.onNodeWithContentDescription("Back").performClick(); await(hasText("Mystery Gift in Platinum: 1 of 3")); shot("43-event-waiting"); ui.onNodeWithContentDescription("Back").performClick()
        tapDesc("Leave the bank"); await(hasText("Bank")); tapDesc("Leave the bank"); await(hasContentDescription("Settings"))
        tapDesc("Add games"); tap("Copy from a repo"); await(hasText("Add repo")); shot("29-repos")
        ui.onNodeWithContentDescription("Back").performClick()
        tapDesc("Add games"); tap("Download from a link"); await(hasText("Link to the game file"))
        ui.onNode(hasSetTextAction()).performTextInput("ftp://x"); tap("Download"); await(hasText("look like a link", substring = true)); shot("30-game-link")
        ui.onNodeWithContentDescription("Back").performClick()
        tapDesc("Settings"); await(hasText("Back up every save")); shot("31-settings")
        s.close()
    }
}
