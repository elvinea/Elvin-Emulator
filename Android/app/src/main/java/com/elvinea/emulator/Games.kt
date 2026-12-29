package com.elvinea.emulator

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.zip.CRC32

class Problem(message: String) : Exception(message)

/** Everything lives in the app's own folder, laid out like the iPhone app: Games, Saves, Cheats, States. */
object Folders {
    lateinit var root: File
    val games get() = File(root, "Games")
    val saves get() = File(root, "Saves")
    val cheats get() = File(root, "Cheats")
    val states get() = File(root, "States")
    fun make(c: Context) {
        root = c.getExternalFilesDir(null) ?: c.filesDir
        listOf(games, saves, cheats, states).forEach { it.mkdirs() }
    }
    fun forFile(name: String): File? {
        if (name.contains('/') || name.contains('\\') || name.startsWith(".")) return null
        return when (name.substringAfterLast('.', "").lowercase()) {
            in Game.types -> File(games, name)
            "sav" -> File(saves, name)
            "cheats" -> File(cheats, name)
            else -> null
        }
    }
}

/** Fills a side file through [fill], then swaps it in, so a full phone never leaves half a game. Never needs it all in memory. */
fun File.replaceWith(fill: (File) -> Unit) {
    parentFile?.mkdirs()
    val t = File(parentFile, ".$name.tmp")
    try {
        fill(t)
        if (!t.renameTo(this)) throw IOException("rename failed")
    } finally { t.delete() }
}

/** Writes to a side file first, so a crash or full phone never leaves half a file behind. */
fun File.writeSafely(d: ByteArray) {
    parentFile?.mkdirs()
    val t = File(parentFile, ".$name.tmp")
    try {
        t.outputStream().use { it.write(d); it.fd.sync() }
        if (!t.renameTo(this)) throw IOException("rename failed")
    } finally { t.delete() }
}

data class Game(val file: String) {
    val base get() = file.substringBeforeLast('.')
    val path get() = File(Folders.games, file)
    val save get() = File(Folders.saves, "$base.sav")
    val cheatFile get() = File(Folders.cheats, "$base.cheats")
    fun slot(name: String) = Slot(File(Folders.states, base), name)
    val auto get() = slot("auto")

    /** "Pokemon_ FireRed Version (USA).zip" reads better as "Pokemon: FireRed Version". */
    val title: String get() {
        var t = base.replace("_ ", ": ").replace("_", " ").replace(Regex("""\s*[(\[][^)\]]*[)\]]"""), "")
        // GitHub turns spaces into dots in Release file names
        if (!base.contains(' ')) t = t.replace(Regex("""\.(?!\d)|(?<!\d)\."""), " ")
        t = t.trim()
        for (a in listOf(", The", ", A")) for (sep in listOf(":", " -")) {
            val i = t.indexOf(a + sep)
            if (i > 0) t = a.drop(2) + " " + t.take(i) + t.drop(i + a.length)
        }
        return t.ifEmpty { base }
    }
    companion object {
        /** GB, GBC, GBA or NDS, from the game's own header. Remembered while the app's open. */
        private val systems = java.util.concurrent.ConcurrentHashMap<String, String>()
        fun system(g: Game): String = systems.getOrPut(g.file + g.path.lastModified()) {
            when (val k = Native.kind(g.path.path.toByteArray())) { 3 -> "NDS"; 1 -> "GB"; 4 -> "GBC"; 2 -> "GBA"; else -> g.file.substringAfterLast('.').uppercase().let { if (it == "ZIP" || k < 0) "GBA" else it } }
        }
        /** Your copy of the game another phone is playing. Fingerprints are remembered, so only the first look is slow. */
        fun find(c: Context, sha1: String, like: String): Rom? {
            val p = Prefs.of(c)
            for (g in all()) if (if (like == "GBA") system(g) == "GBA" else system(g) == "GB" || system(g) == "GBC") {
                val key = "print:${g.file}:${g.path.length()}:${g.path.lastModified()}"
                if ((p.getString(key, null) ?: sha1) != sha1) continue
                val r = runCatching { Rom.load(g) }.getOrNull() ?: continue
                p.edit().putString(key, r.info["sha1"]).apply()
                if (r.info["sha1"] == sha1) return r
            }
            return null
        }
        val types = setOf("gba", "gb", "gbc", "nds", "zip")
        fun isGame(name: String) = name.substringAfterLast('.', "").lowercase() in types
        fun all() = (Folders.games.list() ?: emptyArray()).filter { isGame(it) && !it.startsWith(".") }.map(::Game).sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }
}

/** Save states: "auto" is written whenever you leave a game, 1 to 4 are yours. */
class Slot(private val dir: File, val name: String) {
    private val state = File(dir, "$name.state")
    private val png = File(dir, "$name.png")
    val exists get() = state.exists()
    val time get() = state.lastModified()
    fun read(): ByteArray? = try { state.readBytes() } catch (e: IOException) { null }
    fun picture(): Bitmap? = if (png.exists()) BitmapFactory.decodeFile(png.path) else null
    fun write(d: ByteArray, picture: Bitmap) {
        state.writeSafely(d)
        val o = ByteArrayOutputStream()
        picture.compress(Bitmap.CompressFormat.PNG, 100, o)
        png.writeSafely(o.toByteArray())
    }
}

/** What a game's header says it is, plus the ROM itself. DS games can be 512 MB, so for those [data] is just the header and the engine reads the file. */
class Rom(val data: ByteArray, name: String, val isDs: Boolean = false) {
    val system: String
    val info: Map<String, String>
    init { if (isDs) {
        fun text(at: Int, n: Int) = (at until at + n).map { data[it].toInt() and 0xFF }.filter { it in 0x21..0x7F }.map { it.toChar() }.joinToString("")
        system = "NDS"
        info = mapOf("sys" to "NDS", "name" to name, "title" to text(0, 12), "code" to text(12, 4), "rev" to (data[0x1E].toInt() and 0xFF).toString(), "crc" to "", "sha1" to "")
    } else {
        if (data.size < 0x150) throw Problem("This doesn't look like a Game Boy or DS game.")
        fun b(i: Int) = data[i].toInt() and 0xFF
        fun text(at: Int, n: Int) = (at until at + n).map(::b).takeWhile { it != 0 }.filter { it < 0x80 }.map { it.toChar() }.joinToString("")
        val gb = b(0x104) == 0xCE && b(0x105) == 0xED && b(0x106) == 0x66 && b(0x107) == 0x66
        system = if (gb) (if (b(0x143) and 0x80 != 0) "GBC" else "GB") else "GBA"
        info = mapOf(
            "sys" to system, "name" to name,
            "code" to if (gb) "" else text(0xAC, 4), "rev" to if (gb) "" else b(0xBC).toString(),
            "title" to if (gb) text(0x134, 15) else "", "crc" to if (gb) "%08X".format(CRC32().apply { update(data) }.value) else "",
            "sha1" to MessageDigest.getInstance("SHA-1").digest(data).joinToString("") { "%02x".format(it) },
        )
    } }
    /** Pokemon only moves in four directions, so a slightly slanted push shouldn't count as two. */
    val fourWay: Boolean get() {
        val at = if (isDs) 0 else if (system == "GBA") 0xA0 else 0x134
        return data.size > at + 12 && String(data, at, 12, Charsets.ISO_8859_1).uppercase().startsWith("POKEMON")
    }
    /** Reads a 16-bit value at a cartridge address. */
    fun half(address: Int): Int {
        val o = address - 0x08000000
        return if (o < 0 || o + 1 >= data.size) 0 else (data[o].toInt() and 0xFF) or ((data[o + 1].toInt() and 0xFF) shl 8)
    }
    companion object {
        fun load(g: Game): Rom {
            Native.dsHeader(g.path.path.toByteArray())?.let { return Rom(it, g.file, true) }
            val raw = try { g.path.readBytes() } catch (e: IOException) { throw Problem("The file couldn't be read. Try copying it again.") }
            val zip = raw.size > 4 && raw[0] == 0x50.toByte() && raw[1] == 0x4B.toByte() && raw[2] == 3.toByte() && raw[3] == 4.toByte()
            if (!zip) return Rom(raw, g.file)
            return Rom(Native.unzip(raw) ?: throw Problem("There's no .gba, .gb, .gbc or .nds game in this zip, or the zip is damaged."), g.file)
        }
    }
}

/** Copies files picked with the system file picker. Returns a message if something was left out. */
fun addFiles(c: Context, uris: List<Uri>): String? {
    val left = mutableListOf<String>()
    for (u in uris) {
        val name = c.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: u.lastPathSegment ?: "file"
        val to = Folders.forFile(name)
        if (to == null) { left += name; continue }
        if (to.exists() && !Game.isGame(name)) { left += "$name (already here)"; continue }
        try { to.replaceWith { t -> c.contentResolver.openInputStream(u)!!.use { i -> t.outputStream().use { o -> i.copyTo(o, 1 shl 18) } } } } catch (e: Exception) { left += name }
    }
    return if (left.isEmpty()) null else "Not added: " + left.joinToString(", ")
}
