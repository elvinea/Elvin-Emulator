package com.elvinea.emulator

import android.content.Context
import java.io.File
import java.io.IOException
import java.util.Calendar

/** One Pokémon, exactly as its generation stores it, and what to say about it. */
class Mon(val data: ByteArray) {
    val name: String; val nick: String; val trainer: String; val item: String; val nature: String; val ability: String; val moves: List<String>; val evolves: String; val needs: String
    val gen: Int; val species: Int; val level: Int; val gender: Int; val number: Int; val shiny: Boolean; val egg: Boolean
    init {
        val l = String(Native.bankText(data)).split('\n'); val n = l.drop(12).map { it.toIntOrNull() ?: 0 }
        name = l[0]; nick = l[1]; trainer = l[2]; item = l[3]; nature = l[4]; ability = l[5]; moves = l.subList(6, 10).filter { it.isNotEmpty() }; evolves = l[10]; needs = l[11]
        gen = n[0]; species = n[1]; level = n[2]; gender = n[3]; number = n[4]; shiny = n[5] == 1; egg = n[6] == 1
    }
    val title get() = if (egg) "Egg" else nick.ifEmpty { name }
    companion object { const val SIZE = 144 }
}

/** A real giveaway. The list comes with the app. The file is fetched from Project Pokémon's public gallery when it's picked. */
class GameEvent(val gen: Int, val games: Int, val name: String, val note: String, private val path: String, val canBank: Boolean) {
    /** "Diamond, Pearl, Platinum" */
    val forGames get() = listOf(0xC00 to "Diamond, Pearl", 0x1000 to "Platinum", 0x180 to "HeartGold, SoulSilver", 0x200000 to "Black", 0x100000 to "White", 0x800000 to "Black 2", 0x400000 to "White 2").filter { games and it.first != 0 }.joinToString(", ") { it.second }
    val about get() = listOf(note, forGames).filter { it.isNotEmpty() }.joinToString("\n")
    fun fits(p: PokeBank.Place) = games and p.games != 0
    fun fetch(): ByteArray {
        val u = java.net.URL(base + path.split('/').joinToString("/") { java.net.URLEncoder.encode(it, "UTF-8").replace("+", "%20") })
        try {
            val c = u.openConnection() as java.net.HttpURLConnection; c.connectTimeout = 20000; c.readTimeout = 30000
            try {
                if (c.responseCode != 200) throw Problem("The events gallery didn't have that file. Try again later.")
                return c.inputStream.use { it.upTo(4096) }
            } finally { c.disconnect() }
        } catch (e: IOException) { throw Problem("That event couldn't be downloaded. Check your connection.") }
    }
    companion object {
        private var base = ""
        private var list: List<GameEvent>? = null
        fun all(c: Context): List<GameEvent> = list ?: org.json.JSONObject(c.assets.open("events.json").use { String(it.readBytes()) }).let { j ->
            base = j.getString("base"); val l = j.getJSONArray("events")
            (0 until l.length()).map { l.getJSONArray(it).let { e -> GameEvent(e.getInt(0), e.getInt(1), e.getString(2), e.getString(3), e.getString(4), e.getInt(5) == 1) } }.also { list = it }
        }
    }
}

/** What there is to know about one kind of Pokémon. */
class DexPage(val id: Int) {
    val name: String; val types: List<String>; val from: Int; val how: String; val to: List<Int>; val gen: Int
    init {
        val r = Native.bankSpecies(id); val l = String(r, 1, r.size - 1).split('\n')
        gen = r[0].toInt(); name = l[0]; types = l.subList(1, 3).filter { it.isNotEmpty() }; from = l[3].toInt(); how = l[4]; to = l.drop(5).map { it.toInt() }
    }
    companion object { val all by lazy { (1..649).map(::DexPage) }; fun at(n: Int) = all[n - 1] }
}

/** A save, opened. Only changes the file when told to save. */
class SaveBox(private val file: File) : AutoCloseable {
    private val size = file.length().toInt()
    private var h: Long = try { Native.bankOpen(file.readBytes()) } catch (e: IOException) { 0 }
    init { if (h == 0L) throw Problem("That save can't be read.") }
    /** Game, boxes, places in each, party, open box, then the trainer. */
    val about: List<String> = String(Native.bankAbout(h)).split('\n')
    fun get(box: Int, i: Int): ByteArray? = Native.bankGet(h, box, i)
    fun put(box: Int, m: ByteArray, at: Int = -1) = Native.bankPut(h, box, at, m)
    val version get() = Native.bankVersion(h)
    val gifts: List<String> get() = String(Native.bankGifts(h)).let { if (it.isEmpty()) emptyList() else it.split('\n') }
    fun gift(d: ByteArray) = Native.bankGift(h, d, java.time.LocalDate.of(2000, 1, 1).until(java.time.LocalDate.now(), java.time.temporal.ChronoUnit.DAYS).toInt())
    fun removeGift(i: Int) = Native.bankGiftRemove(h, i)
    val dex: ByteArray get() = Native.bankDex(h)
    fun take(box: Int, i: Int) = Native.bankTake(h, box, i)
    fun ticket(i: Int, give: Boolean) = Native.bankTicket(h, i, give)
    /** Reads the result back before trusting it. */
    fun save() {
        val d = Native.bankSave(h, size)
        val t = Native.bankOpen(d); if (t == 0L) throw Problem("Something didn't add up, so nothing was changed.")
        Native.bankClose(t)
        try { file.writeSafely(d) } catch (e: IOException) { throw Problem("That couldn't be written. Check the phone has free space.") }
    }
    override fun close() { if (h != 0L) Native.bankClose(h); h = 0 }
}

/**
 * The bank: Pokémon kept outside any game, and moving them in and out of saves. Nothing here runs while a game's playing.
 * A move is written to where it's going before it's taken from where it was, so a crash can leave two but never none.
 */
class PokeBank(private val c: Context, val practice: Boolean = false) {
    class Place(val id: String, val title: String, val file: File?, val game: Game?, val kind: Int, val boxes: Int, val slots: Int, val party: Int, val trainer: String, val current: Int, /** Which games it counts as on an event's list. Diamond is 10, Platinum 12, HeartGold 7, White 20. */ val games: Int = 0) {
        val isBank get() = file == null
        /** A save file of its own, with no game in the app. */
        val loose get() = id.startsWith("save:")
        val gen get() = intArrayOf(0, 1, 1, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5)[kind]
        override fun equals(other: Any?) = other is Place && other.id == id
        override fun hashCode() = id.hashCode()
    }
    class Plan(val mon: ByteArray, val notes: List<String>)
    companion object {
        const val PER_BOX = 30; const val BOXES = 40
        const val CAN = 1; const val HAS = 2
        val folder get() = File(Folders.root, "Bank")
        val tickets = listOf("Eon Ticket", "MysticTicket", "AuroraTicket", "Old Sea Map", "GS Ball")
        val ticketFor = listOf("Southern Island: Latios or Latias", "Navel Rock: Ho-Oh and Lugia", "Birth Island: Deoxys", "Faraway Island: Mew", "Ilex Forest: Celebi")
        private val MAGIC = "GSB1".toByteArray()
        fun isBank(d: ByteArray) = d.size >= 4 && d.copyOf(4).contentEquals(MAGIC)
        /** Box names, or null if that isn't a list of them. */
        fun names(d: ByteArray?): MutableMap<String, String>? = d?.let { runCatching { org.json.JSONObject(String(it)).let { j -> j.keys().asSequence().associateWithTo(mutableMapOf()) { k -> j.getString(k) } } }.getOrNull() }
        fun readable(g: Game) = runCatching { SaveBox(g.save).close() }.isSuccess
        private fun today() = Calendar.getInstance().let { intArrayOf(it.get(Calendar.YEAR), it.get(Calendar.MONTH) + 1, it.get(Calendar.DAY_OF_MONTH)) }
    }
    private val dir get() = if (practice) File(folder, "Practice") else folder
    private val file get() = File(dir, "bank.dat")
    private val saves get() = File(dir, "Saves")
    private val named get() = File(dir, "names.json")
    private var names = mutableMapOf<String, String>()
    var places: List<Place> = emptyList(); private set
    /** Games whose saves can't be used, and why. */
    var others: List<Pair<Game, String>> = emptyList(); private set
    private var held = arrayOfNulls<ByteArray>(PER_BOX * BOXES)
    val count get() = held.count { it != null }
    class Spot(val place: Place, val box: Int)
    /** The Pokédex across the bank and every game: where yours are now, and which games say you've caught or seen one. */
    val yours = HashMap<Int, MutableList<Spot>>(); val caught = HashMap<Int, MutableList<Place>>(); val seen = HashSet<Int>()
    fun has(n: Int) = n in yours || n in caught
    val dexCount get() = (yours.keys + caught.keys).size
    init { load() }

    fun load() {
        dir.mkdirs()
        held = arrayOfNulls(PER_BOX * BOXES)
        val d = runCatching { file.readBytes() }.getOrNull()
        if (d != null && isBank(d)) for (i in 0 until minOf((d.size - 4) / Mon.SIZE, held.size)) d.copyOfRange(4 + i * Mon.SIZE, 4 + (i + 1) * Mon.SIZE).let { if (it[0] in 1..5) held[i] = it }
        val p = mutableListOf(Place("", "Bank", null, null, 0, BOXES, PER_BOX, 0, "", 0)); val no = mutableListOf<Pair<Game, String>>()
        if (practice) for ((k, t) in listOf("y" to "Yellow", "c" to "Crystal", "e" to "Emerald", "pt" to "Platinum", "b2w2" to "Black 2")) {
            val f = File(dir, "practice-$k.sav")
            if (!f.exists()) c.assets.open("practice-$k.sav").use { i -> f.writeSafely(i.readBytes()) }
            place(f, k, t, null)?.let { p += it }
        } else for (g in Game.all()) {
            if (!Vault.hasSave(g)) { no += g to "No save yet. Save inside the game first."; continue }
            val x = place(g.save, g.file, g.title, g); if (x != null) p += x else no += g to "Not a Pokémon save the bank can read."
        }
        for (f in saves.listFiles().orEmpty().filter { it.name.endsWith(".sav") }.sortedBy { it.name }) place(f, "save:" + f.name, f.name.dropLast(4), null)?.let { p += it }
        names = names(runCatching { named.readBytes() }.getOrNull()) ?: mutableMapOf()
        look(p); places = p; others = no
    }
    private fun look(all: List<Place>) {
        yours.clear(); caught.clear(); seen.clear()
        fun note(d: ByteArray, p: Place, box: Int) { val m = Mon(d); if (!m.egg && m.species > 0) yours.getOrPut(m.species) { mutableListOf() }.let { l -> if (l.none { it.place == p && it.box == box }) l += Spot(p, box) } }
        for (p in all) {
            if (p.file == null) { held.forEachIndexed { i, m -> if (m != null) note(m, p, i / PER_BOX) }; continue }
            try { SaveBox(p.file).use { s ->
                for (box in -1 until p.boxes) for (i in 0 until if (box < 0) 6 else p.slots) s.get(box, i)?.let { note(it, p, box) }
                s.dex.forEachIndexed { n, f -> if (f > 0) { seen += n; if (f.toInt() == 2) caught.getOrPut(n) { mutableListOf() } += p } }
            } } catch (e: Problem) { }
        }
    }
    private fun place(f: File, id: String, title: String, g: Game?): Place? = try { SaveBox(f).use { s -> val a = s.about; Place(id, title, f, g, a[0].toInt(), a[1].toInt(), a[2].toInt(), a[3].toInt(), a[5], a[4].toInt(), when (val k = a[0].toInt()) { 8 -> 0xC00; 9 -> 0x1000; 10 -> 0x180; 11, 12 -> if (s.version in 20..23) 1 shl s.version else if (k == 11) 0x300000 else 0xC00000; else -> 0 }) } } catch (e: Problem) { null }
    /** Box -1 is the party. */
    fun mons(p: Place, box: Int): List<Mon?> = if (p.file == null) (0 until PER_BOX).map { held[box * PER_BOX + it]?.let(::Mon) }
        else try { SaveBox(p.file).use { s -> (0 until if (box < 0) 6 else p.slots).map { s.get(box, it)?.let(::Mon) } } } catch (e: Problem) { emptyList() }

    /** What it would become there, or why it can't go. */
    fun plan(m: Mon, to: Place): Plan {
        if (to.isBank) return Plan(m.data, emptyList())
        val (y, mo, d) = today(); val r = Native.bankConvert(m.data, to.kind, y, mo, d)
        val t = String(r, 1 + Mon.SIZE, r.size - 1 - Mon.SIZE)
        if (r[0].toInt() != 0) throw Problem(t)
        return Plan(r.copyOfRange(1, 1 + Mon.SIZE), t.split('\n').filter { it.isNotEmpty() })
    }
    /** Returns the box it ended up in: the first with room, starting from the one open in the game. */
    fun move(m: Mon, from: Place, box: Int, slot: Int, to: Place): Int {
        val p = plan(m, to)
        if (from == to) return box
        val source = from.file?.let(::SaveBox); val there = try { to.file?.let(::SaveBox) } catch (e: Problem) { source?.close(); throw e }
        try {
            if (source != null) {
                if (source.get(box, slot)?.contentEquals(m.data) != true) throw Problem("That save has changed since. Go back and open the bank again.")
                if (!source.take(box, slot)) throw Problem(if (box < 0) "That's the last one in the party that can battle, so it has to stay." else "That one couldn't be taken out.")
            } else if (held[box * PER_BOX + slot]?.contentEquals(m.data) != true) throw Problem("The bank has changed since. Go back and open it again.")
            val landed: Int
            if (there != null) {
                landed = (0 until to.boxes).map { (to.current + it) % to.boxes }.firstOrNull { there.put(it, p.mon) >= 0 } ?: throw Problem("There's no room in ${to.title}.")
                to.game?.let(Vault::keep); there.save(); to.game?.let(Vault::forget)
            } else landed = hold(p.mon)
            if (source != null) { from.game?.let(Vault::keep); source.save(); from.game?.let(Vault::forget) } else drop(box, slot)
            return landed
        } finally { source?.close(); there?.close(); load() }
    }
    fun evolve(m: Mon, p: Place, box: Int, slot: Int) {
        val e = Native.bankEvolve(m.data) ?: throw Problem("It doesn't evolve by trading.")
        if (p.file != null) SaveBox(p.file).use { s ->
            if (box < 0 || s.get(box, slot)?.contentEquals(m.data) != true || !s.take(box, slot) || s.put(box, e, if (p.gen <= 2) -1 else slot) < 0) throw Problem("Put it in a box first, then try again.")
            p.game?.let(Vault::keep); s.save(); p.game?.let(Vault::forget)
        } else { held[box * PER_BOX + slot] = e; keep() }
        load()
    }
    fun release(box: Int, slot: Int) { drop(box, slot); load() }

    /** One that's been picked up, and where it was. */
    class Carry(val mon: Mon, val box: Int, val slot: Int)
    enum class Order(val title: String) { NUMBER("Pokédex number"), NAME("Name"), LEVEL("Level"), GEN("Generation"), TYPE("Type") }
    fun boxName(p: Place, box: Int) = if (box < 0) "Party" else (if (p.isBank) names["$box"] else null) ?: "Box ${box + 1}"
    /** Only the bank's own boxes can be named. An empty name puts the number back. */
    fun rename(box: Int, name: String) {
        val n = name.trim().take(24); if (n.isEmpty()) names.remove("$box") else names["$box"] = n
        try { named.writeSafely(org.json.JSONObject(names as Map<*, *>).toString().toByteArray()) } catch (e: IOException) { throw Problem("That couldn't be written. Check the phone has free space.") }
    }
    /** How many are in each box. */
    fun counts(p: Place): List<Int> = if (p.file == null) (0 until p.boxes).map { b -> (0 until PER_BOX).count { held[b * PER_BOX + it] != null } }
        else try { SaveBox(p.file).use { s -> (0 until p.boxes).map { b -> (0 until p.slots).count { s.get(b, it) != null } } } } catch (e: Problem) { emptyList() }
    class Check(val go: List<Pair<Carry, ByteArray>>, val changes: List<String>, val stay: List<String>)
    /** What would happen to these on the way: the ones that can go, what they'd lose or gain, and why any can't. */
    fun check(l: List<Carry>, to: Place): Check {
        val go = mutableListOf<Pair<Carry, ByteArray>>(); val changes = mutableListOf<String>(); val stay = mutableListOf<String>()
        for (c in l) try { val p = plan(c.mon, to); go += c to p.mon; changes += p.notes.map { "${c.mon.title}: $it." } } catch (e: Problem) { stay += "${c.mon.title}: ${e.message}" }
        return Check(go, changes, stay)
    }
    /**
     * Puts them down from a space onwards, filling free spaces and running on into the next boxes. Any that can't go stay where they were.
     * Everything's worked out before anything is written. Returns how many moved.
     */
    fun arrange(l: List<Carry>, from: Place, to: Place, box: Int, slot: Int = 0): Int {
        val same = from == to; val go = if (same) l.map { it to it.mon.data } else check(l, to).go
        if (go.isEmpty() || box < 0) return 0
        val source = from.file?.let(::SaveBox); var there: SaveBox? = null
        try {
            val store = held.copyOf()
            // Last place first, because Game Boy boxes close up when one's taken out
            for (c in go.map { it.first }.sortedWith(compareBy({ it.box }, { -it.slot }))) {
                val i = c.box * PER_BOX + c.slot
                if ((if (source != null) source.get(c.box, c.slot) else store[i])?.contentEquals(c.mon.data) != true) throw Problem("That box has changed since. Go back and open the bank again.")
                if (source == null) store[i] = null
                else if (!source.take(c.box, c.slot)) throw Problem(if (c.box < 0) "The party needs at least one that can battle, so they can't all go." else "${c.mon.title} couldn't be taken out.")
            }
            val t = if (same) source else to.file?.let(::SaveBox).also { there = it }
            var b = box; var s = slot; var seen = 0
            for ((_, m) in go) {
                var done = false
                while (!done) {
                    if (t != null && to.gen <= 2) done = t.put(b, m) >= 0
                    while (!done && (to.isBank || to.gen > 2) && s < to.slots) {
                        if (t != null) done = t.put(b, m, s) >= 0 else if (store[b * PER_BOX + s] == null) { store[b * PER_BOX + s] = m; done = true }
                        s++
                    }
                    if (!done) { b = (b + 1) % to.boxes; s = 0; if (++seen > to.boxes) throw Problem("There isn't enough room in ${to.title}, so nothing was moved.") }
                }
            }
            // Where they're going is written first
            if (t != null) { to.game?.let(Vault::keep); t.save(); to.game?.let(Vault::forget) }
            if (from.isBank || to.isBank) { held = store; keep() }
            if (source != null && !same) { from.game?.let(Vault::keep); source.save(); from.game?.let(Vault::forget) }
            return go.size
        } finally { source?.close(); there?.close(); load() }
    }
    /** One box, or every box run together from the first. Eggs go last. */
    fun sort(p: Place, box: Int?, by: Order) {
        val range = if (box != null) box..box else 0 until p.boxes
        val s = p.file?.let(::SaveBox)
        try {
            val all = range.flatMap { b -> (0 until p.slots).mapNotNull { i -> (if (s != null) s.get(b, i) else held[b * PER_BOX + i])?.let(::Mon) } }
            if (all.isEmpty()) return
            val words: (Mon) -> String = { m -> when (by) { Order.NAME -> m.name.lowercase(); Order.TYPE -> if (m.species in 1..649) DexPage.at(m.species).types.first() else ""; else -> "" } }
            val n: (Mon) -> Int = { m -> when (by) { Order.LEVEL -> -m.level; Order.GEN -> m.gen * 1000 + m.species; else -> m.species } }
            val sorted = all.sortedWith(compareBy({ it.egg }, words, n, { it.species }, { -it.level })).map { it.data }
            if (s != null) {
                for (b in range) for (i in p.slots - 1 downTo 0) s.take(b, i)
                var b = range.first
                for (m in sorted) while (s.put(b, m) < 0) if (++b > range.last) throw Problem("Something didn't add up, so nothing was changed.")
                p.game?.let(Vault::keep); s.save(); p.game?.let(Vault::forget)
            } else {
                val first = range.first * PER_BOX
                for (i in first until (range.last + 1) * PER_BOX) held[i] = sorted.getOrNull(i - first)
                keep()
            }
        } finally { s?.close(); load() }
    }
    fun release(l: List<Carry>) { for (c in l) held[c.box * PER_BOX + c.slot] = null; try { keep() } finally { load() } }
    /** A Wonder Card, or one Pokémon's file. Goes into the bank. */
    fun add(d: ByteArray): Mon {
        val (y, mo, day) = today(); val r = Native.bankFile(d, (System.nanoTime() and 0x7FFFFFFF).toInt(), y, mo, day)
        when (r[0].toInt()) {
            1 -> { val m = r.copyOfRange(1, 1 + Mon.SIZE); hold(m); load(); return Mon(m) }
            2 -> throw Problem("That card gives an item, not a Pokémon. Pick it from the event list instead, so it goes into your game's Mystery Gift.")
            3 -> throw Problem("That card gives an egg. Pick it from the event list instead, so it goes into your game's Mystery Gift.")
            else -> throw Problem("That isn't a Wonder Card or Pokémon file the bank knows. It reads .pcd, .pgt, .pgf and .pk1 to .pk5 files.")
        }
    }
    /** A whole save file, such as one full of event Pokémon. Null if it isn't one. The bank keeps its own copy. */
    fun keepSave(d: ByteArray, name: String): Place? {
        if (d.size < 0x8000 || d.size > 1 shl 20) return null
        val h = Native.bankOpen(d); if (h == 0L) return null; Native.bankClose(h)
        saves.mkdirs()
        val base = name.substringBeforeLast('.').replace(Regex("[/\\\\:]"), "-").take(60).let { if (it.isEmpty() || it.startsWith(".")) "Save" else it }
        var f = File(saves, "$base.sav"); var n = 1
        while (f.exists()) f = File(saves, "$base ${++n}.sav")
        try { f.writeSafely(d) } catch (e: IOException) { throw Problem("That couldn't be written. Check the phone has free space.") }
        load()
        return places.firstOrNull { it.id == "save:" + f.name }
    }
    fun remove(p: Place) { if (p.loose) { p.file?.delete(); load() } }
    fun ticket(i: Int, p: Place) = p.file?.let { f -> try { SaveBox(f).use { it.ticket(i, false) } } catch (e: Problem) { 0 } } ?: 0
    fun give(i: Int, p: Place) {
        SaveBox(p.file ?: return).use { s ->
            if (s.ticket(i, true) != HAS) throw Problem("There's no room for it in the Key Items pocket.")
            p.game?.let(Vault::keep); s.save(); p.game?.let(Vault::forget)
        }
        load()
    }
    class Gift(val at: Int, val waiting: Boolean, val title: String)
    /** The Wonder Cards in a game's own Mystery Gift, and how many it can hold. */
    fun gifts(p: Place): Pair<List<Gift>, Int> = if (p.games == 0 || p.file == null) emptyList<Gift>() to 0 else try { SaveBox(p.file).use { s -> val l = s.gifts; l.mapIndexedNotNull { i, t -> if (t.startsWith("0")) null else Gift(i, t.startsWith("1"), t.drop(1)) } to l.size } } catch (e: Problem) { emptyList<Gift>() to 0 }
    fun gift(d: ByteArray, p: Place) {
        SaveBox(p.file ?: return).use { s ->
            when (s.gift(d)) {
                1 -> {}
                2 -> throw Problem("That event wasn't for ${p.title}.")
                3 -> throw Problem("Mystery Gift is full in ${p.title}. Collect a gift in the game, delete its card, then try again.")
                4 -> throw Problem("That card is already in ${p.title}.")
                else -> throw Problem("That card couldn't be read.")
            }
            p.game?.let(Vault::keep); s.save(); p.game?.let(Vault::forget)
        }
        load()
    }
    fun removeGift(i: Int, p: Place) { SaveBox(p.file ?: return).use { s -> if (s.removeGift(i)) { p.game?.let(Vault::keep); s.save(); p.game?.let(Vault::forget) } }; load() }
    /** Practice only: put everything back how it was. */
    fun startAgain() { if (practice) { dir.deleteRecursively(); load() } }

    private fun hold(m: ByteArray): Int {
        val i = held.indexOfFirst { it == null }; if (i < 0) throw Problem("The bank is full.")
        held[i] = m
        try { keep() } catch (e: Problem) { held[i] = null; throw e }
        return i / PER_BOX
    }
    private fun drop(box: Int, slot: Int) { held[box * PER_BOX + slot] = null; keep() }
    private fun keep() {
        val n = held.indexOfLast { it != null } + 1; val d = MAGIC.copyOf(4 + n * Mon.SIZE)
        for (i in 0 until n) held[i]?.copyInto(d, 4 + i * Mon.SIZE)
        try { if (file.exists()) file.copyTo(File(dir, "bank.old"), true); file.writeSafely(d) } catch (e: IOException) { throw Problem("That couldn't be written. Check the phone has free space.") }
    }
}
