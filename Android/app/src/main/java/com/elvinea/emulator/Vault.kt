package com.elvinea.emulator

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** Backing saves up, putting them back, and keeping the old one whenever something replaces it. The zips work on the iPhone app too. */
object Vault {
    val folder get() = File(Folders.root, "Backups")
    private val stamp get() = SimpleDateFormat("yyyy-MM-dd HH.mm.ss.SSS", Locale.US)
    private const val NOT_A_SAVE = "That doesn't look like a save file. It needs to be a .sav, or a backup made by this app."
    private const val BAD_ZIP = "That zip is damaged, or it isn't a backup made by this app."
    private fun state(g: Game, n: String, ext: String) = File(File(Folders.states, g.base), "$n.$ext")
    fun hasSave(g: Game) = g.save.length() > 0

    /** Copies the save, and where you'd got to, before something changes them. Keeps the last ten. */
    fun keep(g: Game): File? {
        if (!hasSave(g) && !g.auto.exists) return null
        val to = File(File(folder, g.base), stamp.format(Date()))
        try {
            to.mkdirs()
            if (hasSave(g)) g.save.copyTo(File(to, "${g.base}.sav"), true)
            for (e in listOf("state", "png")) state(g, "auto", e).let { if (it.exists()) it.copyTo(File(to, "auto.$e"), true) }
        } catch (e: IOException) { return null }
        kept(g).drop(10).forEach { it.deleteRecursively() }
        return to
    }
    /** Newest first. */
    fun kept(g: Game): List<File> = (File(folder, g.base).listFiles() ?: emptyArray()).filter { it.isDirectory }.sortedByDescending { it.name }
    fun time(f: File): Date? = runCatching { stamp.parse(f.name) }.getOrNull()
    fun goBack(g: Game, f: File) {
        val save = File(f, "${g.base}.sav").takeIf { it.exists() }?.readBytes()
        val parts = listOf("state", "png").map { e -> e to File(f, "auto.$e").takeIf { it.exists() }?.readBytes() }
        keep(g)
        writing {
            if (save != null) g.save.writeSafely(save) else g.save.delete()
            forget(g)
            for ((e, d) in parts) if (d != null) state(g, "auto", e).writeSafely(d)
        }
    }
    /** "Where you'd got to" holds the old save in memory, so it has to go when the save changes, or it would bring the old one back. */
    fun forget(g: Game) { for (e in listOf("state", "png")) state(g, "auto", e).delete() }
    private fun writing(f: () -> Unit) { try { f() } catch (e: IOException) { throw Problem("That couldn't be written. Check the phone has free space.") } }

    /** Puts a save file in place for a game. Takes a plain save, or a backup zip. */
    fun restore(d: ByteArray, g: Game) {
        if (d.size > 4 && d[0] == 0x50.toByte() && d[1] == 0x4B.toByte() && d[2] == 3.toByte()) {
            val saves = unzip(d).filter { it.first.endsWith(".sav", true) }
            val s = saves.firstOrNull { it.first.substringAfterLast('/').substringBeforeLast('.') == g.base } ?: saves.singleOrNull() ?: throw Problem("That backup doesn't have a save for this game.")
            return restore(s.second, g)
        }
        val save = plain(d)
        keep(g)
        writing { g.save.writeSafely(save) }
        forget(g)
    }
    /** Checks it could be a save, and trims what the DeSmuME emulator adds to the end of its own. */
    fun plain(d: ByteArray): ByteArray {
        val end = "|-DESMUME SAVE-|".toByteArray()
        val s = if (d.size > 122 && d.copyOfRange(d.size - end.size, d.size).contentEquals(end)) d.copyOf(d.size - 122) else d
        val start = String(s.copyOf(minOf(300, s.size)), Charsets.ISO_8859_1).lowercase()
        if (s.size < 512 || s.size > 64 shl 20 || "<html" in start || "<!doctype" in start || start.startsWith("rar!") || start.startsWith("7z\u00bc\u00af") || start.startsWith("\u0089png")) throw Problem(NOT_A_SAVE)
        val t = File.createTempFile("save", ".tmp", Folders.root)
        try { t.writeBytes(s); if (Native.identify(t.path.toByteArray()) != 0) throw Problem(NOT_A_SAVE) } finally { t.delete() }   // that's a game, not a save
        return s
    }

    /** Save, save states and cheats, in one zip. null means every game. */
    fun zip(g: Game?): ByteArray {
        val files = mutableListOf<Pair<String, File>>()
        for ((dir, name) in listOf(Folders.saves to "Saves/", Folders.cheats to "Cheats/")) dir.listFiles()?.sorted()?.forEach { if (it.isFile && !it.name.startsWith(".") && it.length() > 0 && (g == null || it.nameWithoutExtension == g.base)) files += name + it.name to it }
        Folders.states.listFiles()?.sorted()?.forEach { d -> if (d.isDirectory && (g == null || d.name == g.base)) d.listFiles()?.sorted()?.forEach { if (!it.name.startsWith(".") && it.length() > 0) files += "States/${d.name}/${it.name}" to it } }
        if (g == null) { File(PokeBank.folder, "bank.dat").let { if (it.exists()) files += "Bank/bank.dat" to it }; File(PokeBank.folder, "names.json").let { if (it.exists()) files += "Bank/names.json" to it }; File(PokeBank.folder, "Saves").listFiles().orEmpty().filter { it.name.endsWith(".sav") }.forEach { files += "Bank/Saves/${it.name}" to it } }
        if (files.isEmpty()) throw Problem("There's no save for this game yet. Save inside the game first.")
        return ByteArrayOutputStream().also { o -> ZipOutputStream(o).use { z -> for ((n, f) in files) { z.putNextEntry(ZipEntry(n)); f.inputStream().use { it.copyTo(z) }; z.closeEntry() } } }.toByteArray()
    }
    private fun unzip(d: ByteArray): List<Pair<String, ByteArray>> = try {
        val out = mutableListOf<Pair<String, ByteArray>>(); var total = 0L
        ZipInputStream(ByteArrayInputStream(d)).use { z -> while (true) { val e = z.nextEntry ?: break; if (e.isDirectory) continue; val b = z.readBytes(); total += b.size; if (total > 1L shl 30) throw Problem(BAD_ZIP); out += e.name to b } }
        if (out.isEmpty()) throw Problem(BAD_ZIP); out
    } catch (e: IOException) { throw Problem(BAD_ZIP) } catch (e: IllegalArgumentException) { throw Problem(BAD_ZIP) }

    /** Puts back everything in a backup of every game. Returns how many games had a save in it. */
    fun restoreAll(d: ByteArray): Int {
        val files = unzip(d).mapNotNull { (n, b) ->
            val p = n.split('/'); val ext = n.substringAfterLast('.', "")
            if (p.any { it.isEmpty() || it.startsWith(".") || '\\' in it }) null
            else if (p.size == 2 && p[0] == "Saves" && ext == "sav") Triple(p[1].substringBeforeLast('.'), File(Folders.saves, p[1]), b)
            else if (p.size == 2 && p[0] == "Cheats" && ext == "cheats") Triple(p[1].substringBeforeLast('.'), File(Folders.cheats, p[1]), b)
            else if (n == "Bank/bank.dat" && PokeBank.isBank(b)) Triple("", File(PokeBank.folder, "bank.dat"), b)
            else if (n == "Bank/names.json" && PokeBank.names(b) != null) Triple("", File(PokeBank.folder, "names.json"), b)
            else if (p.size == 3 && p[0] == "Bank" && p[1] == "Saves" && n.endsWith(".sav")) Triple("", File(PokeBank.folder, "Saves/${p[2]}"), b)
            else if (p.size == 3 && p[0] == "States" && (ext == "state" || ext == "png")) Triple(p[1], File(File(Folders.states, p[1]), p[2]), b)
            else null
        }
        if (files.isEmpty()) throw Problem(BAD_ZIP)
        val saves = files.filter { it.second.parentFile == Folders.saves }.map { it.first }.toSet()
        File(PokeBank.folder, "bank.dat").let { if (it.exists() && files.any { f -> f.second.name == "bank.dat" }) it.copyTo(File(PokeBank.folder, "bank before restore.dat"), true) }
        for (b in files.map { it.first }.filter { it.isNotEmpty() }.toSet()) { val g = Game("$b.gba"); keep(g); if (b in saves) forget(g) }
        writing { for ((_, f, b) in files) { f.parentFile?.mkdirs(); f.writeSafely(b) } }
        return saves.size
    }
}
