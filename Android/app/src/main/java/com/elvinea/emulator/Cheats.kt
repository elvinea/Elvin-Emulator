package com.elvinea.emulator

import java.io.File
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** [useful] is 0 for ordinary cheats, otherwise its place in the "Most useful" list. */
class Cheat(val name: String, val group: String, val help: String, val useful: Int, val json: JSONObject)
/** One entry in the game's mGBA .cheats file. */
data class CheatSet(val name: String, val on: Boolean, val type: String, val lines: List<String>) {
    fun json() = JSONObject().put("n", name).put("on", on).put("t", type).put("l", JSONArray(lines))
    companion object { fun from(o: JSONObject) = CheatSet(o.getString("n"), o.getBoolean("on"), o.optString("t"), o.getJSONArray("l").let { a -> (0 until a.length()).map(a::getString) }) }
}
class Named(val id: Int, val name: String)
class CheatMatch(val title: String, val kind: String, val note: String, val cheats: List<Cheat>, val items: List<Named>, val species: List<Named>, val itemMax: Int, val wildLevel: Boolean, val wildHelp: String)

/** The cheat library. It's the same JavaScript as the iPhone app and desktop cheat loader, so all three write identical files. */
object CheatEngine {
    private var ready = false
    @Synchronized fun start(c: Context) {
        if (ready) return
        fun a(n: String) = c.assets.open(n).use { it.readBytes() }
        ready = Native.jsStart(a("cheatlib.js"), a("cheatapp.js"), a("cheats.json"))
        dsFile = a("cheats-ds.bin")
    }
    private var dsFile: ByteArray? = null
    /** Finds this game's chunk in cheats-ds.bin and unpacks just that. */
    private fun dsCheats(info: JSONObject) {
        val f = dsFile ?: return
        fun u32(o: Int) = (0..3).fold(0) { a, i -> a or ((f[o + i].toInt() and 0xFF) shl (8 * i)) }
        fun unpack(at: Int, n: Int, size: Int) = Native.inflate(f.copyOfRange(at, at + n), size)?.let { String(it) }
        val index = unpack(8, u32(0), u32(4)) ?: return
        val k = JSONTokener(call("dsPick", index, info.getString("code"), info.getString("rev")) ?: return).nextValue() as? JSONObject ?: return
        val a = k.getJSONArray("at")
        info.put("ds", unpack(8 + u32(0) + a.getInt(0), a.getInt(1), a.getInt(2)) ?: return).put("dsTitle", k.getString("title")).put("dsExact", k.getBoolean("exact"))
    }
    @Synchronized private fun call(f: String, vararg a: Any): String? = Native.jsCall(f.toByteArray(), JSONArray(a.toList()).toString().toByteArray())?.let { String(it) }
    private fun text(s: List<CheatSet>) = JSONArray(s.map { it.json() }).toString()
    private fun sets(a: JSONArray) = (0 until a.length()).map { CheatSet.from(a.getJSONObject(it)) }

    fun match(rom: Rom): CheatMatch? {
        val info = JSONObject(rom.info as Map<*, *>)
        val at = JSONArray(call("probes", info.toString()) ?: "[]")
        info.put("probe", JSONArray((0 until at.length()).map { rom.half(at.getInt(it)) }))
        if (rom.isDs) dsCheats(info)
        val o = JSONObject(call("match", info.toString()) ?: return null)
        fun named(k: String) = o.getJSONArray(k).let { a -> (0 until a.length()).map { i -> a.getJSONArray(i).let { Named(it.getInt(0), it.getString(1)) } } }
        val cs = o.getJSONArray("cheats")
        return CheatMatch(o.getString("title"), o.getString("kind"), o.getString("note"), (0 until cs.length()).map { i -> cs.getJSONObject(i).let { Cheat(it.getString("n"), it.getString("c"), it.optString("d"), it.optInt("p"), it) } },
            named("items"), named("species"), o.getInt("itemMax"), o.getBoolean("wildLevel"), o.getString("wildHelp"))
    }
    fun parse(t: String, sys: String): List<CheatSet>? = try { call("parse", t, sys)?.let { sets(JSONArray(it)) } } catch (e: Exception) { null }
    fun write(s: List<CheatSet>): String? = if (s.isEmpty()) "" else call("write", text(s))
    fun toggle(s: List<CheatSet>, c: Cheat, sys: String): List<CheatSet> = call("toggle", text(s), c.json.toString(), sys)?.let { sets(JSONArray(it)) } ?: s

    class Added(val sets: List<CheatSet>?, val error: String?)
    private fun added(r: String?): Added {
        val o = r?.let { JSONTokener(it).nextValue() as? JSONObject } ?: return Added(null, "That couldn't be added.")
        return if (o.has("sets")) Added(sets(o.getJSONArray("sets")), null) else Added(null, o.optString("error"))
    }
    fun addOwn(s: List<CheatSet>, name: String, code: String, sys: String) = added(call("addOwn", text(s), name, code, sys))
    data class Found(val name: String, val lines: List<String>)
    fun find(text: String, sys: String): List<Found> = JSONArray(call("findCodes", text, sys) ?: "[]").let { a -> (0 until a.length()).map { i -> a.getJSONObject(i).let { o -> Found(o.getString("n"), o.getJSONArray("l").let { l -> (0 until l.length()).map(l::getString) }) } } }
    fun addFound(s: List<CheatSet>, f: List<Found>, sys: String) = added(call("addFound", text(s), JSONArray(f.map { JSONObject().put("n", it.name).put("l", JSONArray(it.lines)) }).toString(), sys))
    fun searchLink(title: String, sys: String) = call("searchFor", title, sys) ?: ""
    fun fileLink(typed: String) = call("fileLink", typed) ?: ""
    fun addItem(s: List<CheatSet>, rom: Rom, i: Named, qty: Int) = added(call("addItem", text(s), JSONObject(rom.info as Map<*, *>).toString(), i.id, i.name, qty))
    fun addWild(s: List<CheatSet>, rom: Rom, m: Named, level: Int) = added(call("addWild", text(s), JSONObject(rom.info as Map<*, *>).toString(), m.id, m.name, level))
}

/** The cheats for one game. Every change is saved to its .cheats file straight away. */
/** The cheat list from an R4 card. Kept once it's been picked, so every DS game can use it. */
object R4Cheats {
    const val LIMIT = 64 shl 20
    val file get() = File(Folders.root, "usrcheat.dat")
    fun isOne(d: ByteArray) = d.size > 12 && String(d, 0, 12, Charsets.ISO_8859_1) == "R4 CheatCode"
    fun codes(d: ByteArray, rom: Rom): List<CheatEngine.Found> {
        if (!rom.isDs) throw Problem("An R4 cheat file only has codes for DS games.")
        val r = Native.cheatPack(d, rom.data)
        when (r[0].toInt()) {
            1 -> {}
            2 -> throw Problem("That R4 file has no codes for this game.")
            3 -> throw Problem("That R4 file has this game, but not your exact version, so its codes wouldn't work.")
            4 -> throw Problem("That R4 file is scrambled. Look for one that isn't encrypted.")
            else -> throw Problem("That isn't an R4 cheat file, or it's damaged.")
        }
        val out = LinkedHashSet<CheatEngine.Found>(); var name = ""; var lines = mutableListOf<String>()
        fun finish() { if (lines.isNotEmpty()) out += CheatEngine.Found(name, lines) }
        for (l in String(r, 1, r.size - 1).split('\n')) if (l.startsWith("=")) { finish(); name = l.drop(1); lines = mutableListOf() } else if (l.isNotEmpty()) lines += l
        finish()
        return out.toList()
    }
}

class CheatList(val game: Game, val rom: Rom) {
    var sets by mutableStateOf(emptyList<CheatSet>()); private set
    var match by mutableStateOf<CheatMatch?>(null)
    val known by lazy { match?.cheats.orEmpty().map { it.name }.toSet() }
    var error by mutableStateOf<String?>(null)
    var changed: ((String) -> Unit)? = null
    /** False if an existing file couldn't be read, so it is never overwritten by accident. */
    private var safeToSave = true

    init {
        if (game.cheatFile.exists()) {
            val s = try { CheatEngine.parse(game.cheatFile.readText(), rom.system) } catch (e: java.io.IOException) { null }
            if (s != null) sets = s else { safeToSave = false; error = "The cheat file for this game couldn't be read, so it has been left alone. Changes here won't be saved." }
        }
    }
    val text get() = CheatEngine.write(sets) ?: ""
    val onCount get() = sets.count { it.on }
    fun isOn(c: Cheat) = sets.any { it.name == c.name && it.on }
    fun toggle(c: Cheat) = apply(CheatEngine.toggle(sets, c, rom.system))
    fun set(s: CheatSet, on: Boolean) = apply(sets.map { if (it.name == s.name) it.copy(on = on) else it })
    fun remove(s: CheatSet) = apply(sets.filter { it.name != s.name })
    fun allOff() = apply(sets.map { it.copy(on = false) })
    fun take(a: CheatEngine.Added): Boolean {
        a.sets?.let { apply(it); return true }
        error = a.error
        return false
    }
    private fun apply(s: List<CheatSet>) {
        val t = CheatEngine.write(s) ?: run { error = "That change couldn't be made."; return }
        sets = s
        if (safeToSave) try { game.cheatFile.writeSafely(t.toByteArray()) } catch (e: java.io.IOException) { error = "The cheats couldn't be saved. Check the phone has free space." }
        changed?.invoke(t)
    }
}
