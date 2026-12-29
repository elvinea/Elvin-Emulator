package com.elvinea.emulator

import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicBoolean

/** Downloads one game from a link you paste: your own cloud storage, a website of yours, or a page offering free homebrew. */
object WebGame {
    private const val LIMIT = 600L shl 20
    class Stopped : Exception()

    /** Turns what you'd naturally copy from Dropbox, Google Drive or GitHub into a link to the file itself. */
    fun link(text: String): String? {
        var t = text.trim()
        if (!Regex("^[a-z][a-z0-9+.-]*://.*", RegexOption.IGNORE_CASE).matches(t)) t = "https://$t"
        if (t.startsWith("http://", true)) t = "https://" + t.drop(7)
        if (!t.startsWith("https://", true) || t.any { it.isWhitespace() && it != ' ' }) return null
        t = t.replace(" ", "%20")
        val u = Uri.parse(t); val host = u.host?.lowercase() ?: return null
        if (!host.contains('.')) return null
        val p = u.pathSegments
        return when {
            host == "dropbox.com" || host == "www.dropbox.com" -> u.buildUpon().clearQuery().apply {
                u.queryParameterNames.filter { it != "dl" && it != "raw" }.forEach { appendQueryParameter(it, u.getQueryParameter(it)) }
            }.appendQueryParameter("dl", "1").build().toString()
            host == "drive.google.com" -> {
                val id = if (p.size > 2 && p[0] == "file" && p[1] == "d") p[2] else u.getQueryParameter("id")
                if (id == null) t else Uri.parse("https://drive.usercontent.google.com/download").buildUpon().appendQueryParameter("id", id).appendQueryParameter("export", "download").appendQueryParameter("confirm", "t")
                    .apply { u.getQueryParameter("resourcekey")?.let { appendQueryParameter("resourcekey", it) } }.build().toString()
            }
            (host == "github.com" || host == "www.github.com") && p.size > 4 && p[2] == "blob" -> t.replaceFirst("/blob/", "/raw/")
            else -> t
        }
    }

    /** The name the site gives the file, or the last part of the link. */
    fun suggested(disposition: String?, url: URL): String {
        val d = disposition.orEmpty()
        Regex("""filename\*\s*=\s*[^']*'[^']*'([^;]+)""", RegexOption.IGNORE_CASE).find(d)?.let { return Uri.decode(it.groupValues[1].trim().trim('"')) }
        Regex("""filename\s*=\s*("([^"]*)"|[^;]+)""", RegexOption.IGNORE_CASE).find(d)?.let { m ->
            val raw = m.groupValues[2].ifEmpty { m.groupValues[1].trim() }
            // Headers arrive as Latin-1, but most sites send UTF-8
            return String(raw.toByteArray(Charsets.ISO_8859_1), Charsets.UTF_8).let { if ('\uFFFD' in it) raw else it }
        }
        return Uri.decode(url.path.substringAfterLast('/'))
    }

    /** A safe file name with the right ending, whatever the site called it. */
    fun name(suggested: String, kind: Int, zip: Boolean): String {
        var n = suggested.substringAfterLast('/').map { if (it in "\\:*?\"<>|" || it.isISOControl()) '_' else it }.joinToString("").trimStart('.', ' ')
        val good = if (zip) listOf("zip") else when (kind) { 3 -> listOf("nds"); 1 -> listOf("gb", "gbc"); else -> listOf("gba") }
        val ext = n.substringAfterLast('.', "").lowercase()
        if (ext in good || Regex("[a-z][a-z0-9]{0,4}").matches(ext)) n = n.dropLast(ext.length + 1)
        // Android limits a file name to 255 bytes, and one letter can take four
        n = n.take(50).trimEnd()
        return n.ifEmpty { "Downloaded game" } + "." + if (ext in good) ext else good[0]
    }

    /** Downloads to a file, checks it really is a game, and puts it with your others. */
    fun add(text: String, stop: AtomicBoolean = AtomicBoolean(), progress: (Float) -> Unit = {}): Game = fetch(link(text) ?: throw Problem("That doesn't look like a link. It should start with https://"), stop, progress)

    /** A small file, such as a save. */
    fun file(text: String): ByteArray = download(link(text) ?: throw Problem("That doesn't look like a link. It should start with https://"), AtomicBoolean(), {}) { f, _ -> f.readBytes() }
    internal fun fetch(address: String, stop: AtomicBoolean, progress: (Float) -> Unit): Game = download(address, stop, progress, ::keep)
    private fun <T> download(address: String, stop: AtomicBoolean, progress: (Float) -> Unit, then: (File, String) -> T): T {
        val tmp = File.createTempFile(".link", ".tmp", Folders.games)
        var c: HttpURLConnection? = null
        try {
            var url = URL(address)
            for (hop in 0..8) {
                c = (url.openConnection() as HttpURLConnection).apply {
                    connectTimeout = 20000; readTimeout = 60000; useCaches = false; instanceFollowRedirects = false
                    setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) GameShelf"); setRequestProperty("Accept-Encoding", "identity")
                }
                if (c.responseCode !in listOf(301, 302, 303, 307, 308)) break
                val next = URL(url, c.getHeaderField("Location") ?: break)
                if (next.protocol != url.protocol && next.protocol != "https") throw Problem("That site sends the download over an insecure link, so it was stopped. Download it in your browser, then use Add from this phone.")
                c.disconnect(); url = next
            }
            when (val code = c!!.responseCode) {
                200 -> {}
                404, 410 -> throw Problem("There's nothing at that link. It may have been moved or run out.")
                401, 403, 429 -> throw Problem("That site wouldn't let the app download it. Download it in your browser, then use Add from this phone.")
                else -> throw Problem("The site answered with error $code. Try again shortly.")
            }
            val size = c.contentLengthLong
            if (size > LIMIT) throw Problem("That file is bigger than any DS game, so it wasn't downloaded.")
            if (size > 0 && Folders.games.usableSpace < size + 50_000_000) throw Problem("There isn't enough free space on this phone.")
            var n = 0L
            c.inputStream.use { i -> tmp.outputStream().use { o ->
                val b = ByteArray(1 shl 18)
                while (true) {
                    if (stop.get()) throw Stopped()
                    val k = i.read(b); if (k < 0) break
                    o.write(b, 0, k); n += k
                    if (n > LIMIT) throw Problem("That file is bigger than any DS game, so it wasn't downloaded.")
                    if (size > 0) progress((n.toFloat() / size).coerceAtMost(1f))
                }
                o.fd.sync()
            } }
            if (size >= 0 && n != size) throw IOException("cut off")
            return then(tmp, suggested(c.getHeaderField("Content-Disposition"), url))
        } catch (e: IOException) {
            throw Problem(if (Folders.games.usableSpace < 1_000_000) "This phone is full." else "The download didn't finish. Check the link and your connection.")
        } finally { c?.disconnect(); tmp.delete() }
    }

    private fun keep(tmp: File, suggested: String): Game {
        val start = tmp.inputStream().use { i -> ByteArray(1024).let { b -> b.copyOf(i.read(b).coerceAtLeast(0)) } }
        fun begins(vararg x: Int) = start.size >= x.size && x.indices.all { start[it] == x[it].toByte() }
        val kind = Native.identify(tmp.path.toByteArray()); val zip = begins(0x50, 0x4B, 3, 4)
        if (kind == 0) {
            val t = String(start).lowercase()
            throw Problem(when {
                zip -> "There's no .gba, .gb, .gbc or .nds game in that zip, or the zip is damaged."
                begins(0x37, 0x7A, 0xBC, 0xAF) || t.startsWith("rar!") -> "That's a .7z or .rar file, which the app can't open. It needs a .zip or the game file itself."
                "<html" in t || "<!doctype" in t || "<head" in t -> "That link opens a web page, not a game file. Open it in your browser and copy the link of the download button. If that doesn't work, download it there and use Add from this phone."
                else -> "The file at that link isn't a Game Boy or DS game."
            })
        }
        val g = Game(name(suggested, kind, zip))
        if (g.path.exists()) throw Problem("You already have a game called ${g.title}. Remove it first if you want to download it again. Your save will stay.")
        if (!tmp.renameTo(g.path)) throw IOException("rename failed")
        return g
    }
}

@Composable
fun WebGamePage(back: () -> Unit) {
    val scope = rememberCoroutineScope(); val clip = LocalClipboardManager.current; val view = LocalView.current
    var link by remember { mutableStateOf("") }
    var stop by remember { mutableStateOf<AtomicBoolean?>(null) }
    var done by remember { mutableFloatStateOf(0f) }
    var problem by remember { mutableStateOf<String?>(null) }
    var added by remember { mutableStateOf<String?>(null) }
    val busy = stop != null
    // A sleeping phone would cut a big download off
    DisposableEffect(busy) { view.keepScreenOn = busy; onDispose { view.keepScreenOn = false } }
    fun start() { if (stop == null) { val s = AtomicBoolean(); stop = s; problem = null; added = null; done = 0f; scope.launch(Dispatchers.Main.immediate) {
        withContext(Dispatchers.IO) { runCatching { WebGame.add(link, s) { done = it } } }
            .onSuccess { added = it.title; link = "" }
            .onFailure { if (it !is WebGame.Stopped) problem = (it as? Problem)?.message ?: "That couldn't be downloaded." }
        stop = null
    } } }
    Titled("Download from a link", { if (!busy) back() }) { inset ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = inset) { item {
            problem?.let { Card2(it, true) }
            added?.let { Card2("$it is in your games.", false) }
            OutlinedTextField(link, { link = it }, Modifier.fillMaxWidth().padding(16.dp, 8.dp), enabled = !busy, label = { Text("Link to the game file") }, singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri))
            Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                FilledTonalButton({ link = clip.getText()?.text.orEmpty().trim() }, enabled = !busy) { Text("Paste") }
                if (busy) OutlinedButton({ stop?.set(true) }) { Text("Stop") } else Button({ start() }, enabled = link.isNotBlank()) { Text("Download") }
            }
            if (busy) Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                if (done > 0) { LinearProgressIndicator({ done }, Modifier.weight(1f)); Text("${(done * 100).toInt()}%", Modifier.padding(start = 12.dp)) } else { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp); Text("Downloading…", Modifier.padding(start = 14.dp)) }
            }
            Hint("Works with links straight to a .zip, .gba, .gb, .gbc or .nds file, including share links from Dropbox, Google Drive and GitHub. Only download games you own or that are free to share.")
            Hint("If a site only downloads in your browser, do that, then use Add from this phone.")
        } }
    }
}
