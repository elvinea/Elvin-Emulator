package com.elvinea.emulator

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.CardGiftcard
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The bank: pick a place, look through its boxes, tap a Pokémon to move it. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun BankPage(start: Game?, practice: Boolean, back: () -> Unit, go: (Page) -> Unit) {
    val c = LocalContext.current
    val bank = remember { PokeBank(c, practice) }
    var tick by remember { mutableIntStateOf(0) }
    var id by remember { mutableStateOf(start?.file?.takeIf { f -> bank.places.any { it.id == f } } ?: "") }
    var box by remember { mutableIntStateOf(bank.places.first { it.id == id }.current) }
    var one by remember { mutableStateOf<Pair<Mon, Int>?>(null) }
    var events by remember { mutableStateOf(false) }
    var dex by remember { mutableStateOf(false) }
    var more by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    val at = remember(id, tick) { bank.places.firstOrNull { it.id == id } ?: bank.places[0] }
    val mons = remember(id, box, tick) { bank.mons(at, box) }
    fun open(p: PokeBank.Place) { id = p.id; box = p.current }
    fun turn(by: Int) { val low = if (at.isBank) 0 else -1; val n = at.boxes - low; box = low + (box - low + by + n) % n }
    BackHandler(onBack = back)
    one?.let { (m, i) -> return MonPage(bank, m, at, box, i) { said -> one = null; tick++; note = said } }
    if (dex) return DexScreen(bank, { dex = false }) { s -> dex = false; id = s.place.id; box = s.box }
    if (events) return EventsPage(bank, { events = false; tick++ }, go)
    Column(Modifier.fillMaxSize().background(Look.wall(practice)).statusBarsPadding().displayCutoutPadding()) {
        Row(Modifier.padding(16.dp, 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            RoundButton(Icons.AutoMirrored.Filled.ArrowBack, "Leave the bank", go = back)
            Text(if (practice) "Practice bank" else "Bank", Modifier.weight(1f), style = Look.text(27), maxLines = 1, overflow = TextOverflow.Ellipsis)
            RoundButton(Icons.Default.CardGiftcard, "Events") { events = true }
            Box {
                RoundButton(Icons.Default.MoreVert, "More") { more = true }
                DropdownMenu(more, { more = false }) {
                    if (practice) DropdownMenuItem({ Text("Put the practice saves back") }, { more = false; bank.startAgain(); id = ""; box = 0; tick++ })
                    else {
                        if (at.loose) DropdownMenuItem({ Text("Remove ${at.title}") }, { more = false; removing = true })
                        DropdownMenuItem({ Text("Practise with pretend saves") }, { more = false; go(Page.Bank(null, true)) })
                        if (bank.others.isNotEmpty()) DropdownMenuItem({ Text("Where are my other games?") }, { more = false; note = bank.others.take(8).joinToString("\n\n") { (g, w) -> "${g.title}: $w" } })
                    }
                }
            }
        }
        Row(Modifier.padding(16.dp, 4.dp).fillMaxWidth().height(48.dp).clip(RoundedCornerShape(16.dp)).background(Look.ink).clickable(role = Role.Button) { dex = true }.testTag("dex").padding(horizontal = 16.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Filled.MenuBook, null, tint = Look.lime)
            Text("Pokédex", Modifier.weight(1f), style = Look.text(17))
            Text(remember(tick) { "${bank.dexCount} of ${DexPage.all.size}" }, style = Look.text(15, FontWeight.Medium))
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Color.White)
        }
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(16.dp, 6.dp), Arrangement.spacedBy(10.dp)) {
            for (p in bank.places) key(p.id) {
                val seen = remember { BringIntoViewRequester() }
                LaunchedEffect(p == at) { if (p == at) seen.bringIntoView() }
                val ink = if (p == at) Look.ink else Color.White
                Column(Modifier.bringIntoViewRequester(seen).heightIn(min = 56.dp).clip(RoundedCornerShape(16.dp)).background(if (p == at) Look.lime else Look.ink).clickable(role = Role.Tab) { open(p) }.semantics { selected = p == at }.testTag("place-${p.id}").padding(16.dp, 7.dp), Arrangement.Center) {
                    Text(p.title, style = Look.text(17, color = ink), maxLines = 1)
                    Text(if (p.isBank) "${bank.count} kept" else "Gen ${p.gen}" + if (p.trainer.isEmpty()) "" else ", ${p.trainer}", style = Look.text(13, FontWeight.Medium, ink), maxLines = 1)
                }
            }
        }
        Row(Modifier.padding(16.dp, 8.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundButton(Icons.AutoMirrored.Filled.ArrowBack, "Previous box") { turn(-1) }
            Text(if (box < 0) "Party" else "Box ${box + 1}", Modifier.weight(1f), style = Look.text(21), textAlign = TextAlign.Center)
            RoundButton(Icons.AutoMirrored.Filled.ArrowForward, "Next box") { turn(1) }
        }
        LazyVerticalGrid(GridCells.Adaptive(84.dp), Modifier.weight(1f), contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 32.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(mons.size) { i -> val m = mons[i]; if (m != null) MonTile(m) { one = m to i } else Box(Modifier.height(74.dp).clip(RoundedCornerShape(14.dp)).background(Look.under(practice))) }
            item(span = { GridItemSpan(maxLineSpan) }) {
                val t = if (mons.any { it != null }) "" else if (at.isBank && bank.count == 0) "Nothing here yet. Pick a game above, then tap a Pokémon to move it.\n\n" else "This one's empty.\n\n"
                Text(t + if (practice) "These saves are pretend, so nothing here touches your games." else "The bank reads each game's own save. Save inside the game before you come here.", Modifier.padding(16.dp).navigationBarsPadding(), style = Look.text(15, FontWeight.Medium, Look.soft), textAlign = TextAlign.Center)
            }
        }
    }
    if (removing) AlertDialog({ removing = false }, { TextButton({ removing = false; bank.remove(at); id = ""; box = 0; tick++ }) { Text("Remove") } }, dismissButton = { TextButton({ removing = false }) { Text("Cancel") } }, title = { Text("Remove ${at.title}?") }, text = { Text("Any Pokémon still in it go too. The file you added it from isn't touched.") })
    note?.let { Note(it) { note = null } }
}

private val colours = longArrayOf(0xFFFF9D5C, 0xFF8FE08A, 0xFFFFD35C, 0xFF8FD8FF, 0xFFD5D0E6, 0xFFFF8FB8, 0xFFC3B2FF, 0xFF8DF0C4)
@Composable
private fun MonTile(m: Mon, open: () -> Unit) = Column(
    Modifier.height(74.dp).clip(RoundedCornerShape(14.dp)).background(Color(colours[(m.species * 5 + m.species / 8) % colours.size])).clickable(onClick = open)
        .clearAndSetSemantics { contentDescription = "${m.title}, level ${m.level}" + if (m.shiny) ", shiny" else ""; role = Role.Button; onClick { open(); true } }.padding(5.dp),
    Arrangement.Center, Alignment.CenterHorizontally) {
    Text(m.title, style = Look.text(if (m.title.length > 8) 13 else 15, color = Look.ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text("Lv ${m.level}" + (if (m.gender == 0) " ♂" else if (m.gender == 1) " ♀" else "") + if (m.shiny) " ★" else "", style = Look.text(13, FontWeight.SemiBold, Look.ink), maxLines = 1)
    if (m.item.isNotEmpty()) Box(Modifier.padding(top = 3.dp).size(18.dp, 4.dp).clip(RoundedCornerShape(2.dp)).background(Look.ink.copy(alpha = 0.7f)))
}

/** One Pokémon: what it is, where it can go, and evolving it. */
@Composable
private fun MonPage(bank: PokeBank, m: Mon, place: PokeBank.Place, box: Int, slot: Int, done: (String?) -> Unit) {
    class Ask(val to: PokeBank.Place?, val title: String, val text: String)
    var ask by remember { mutableStateOf<Ask?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var releasing by remember { mutableStateOf(false) }
    fun attempt(f: () -> Unit) { try { f() } catch (e: Problem) { problem = e.message } }
    /** Says everything that'll change before anything does. */
    fun asking(p: PokeBank.Place?) {
        val t = mutableListOf<String>()
        if (p != null) t += runCatching { bank.plan(m, p).notes }.getOrDefault(emptyList()).map { "$it." }
        val games = listOfNotNull(place.game, p?.game)
        if (games.any { it.auto.exists }) t += (if (games.size > 1) "Both games" else games[0].title) + " will start from the last save made inside the game. Anything you've done since then is lost."
        if (games.isNotEmpty()) t += "Loading an older save state would undo this. A copy of each save is kept under Restore."
        ask = Ask(p, if (p != null) "Move ${m.title} to ${p.title}?" else "Evolve ${m.title}?", t.joinToString("\n\n"))
    }
    Titled(m.title, { done(null) }) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                @Composable fun Fact(k: String, v: String) { if (v.isNotEmpty()) ListItem({ Text(v) }, overlineContent = { Text(k) }) }
                Fact("Pokémon", m.name + (if (m.gender == 0) " ♂" else if (m.gender == 1) " ♀" else "") + (if (m.shiny) ", shiny" else "") + ", level ${m.level}")
                Fact("Nature and ability", listOf(m.nature, m.ability).filter { it.isNotEmpty() }.joinToString(", "))
                Fact("Holding", m.item); Fact("Trainer", "${m.trainer}, ${"%05d".format(m.number)}"); Fact("Moves", m.moves.joinToString(", "))
                if (m.evolves.isNotEmpty() || m.needs.isNotEmpty()) {
                    Heading("Trade evolution")
                    if (m.evolves.isNotEmpty()) { Button({ asking(null) }, Modifier.padding(16.dp, 4.dp).testTag("evolve")) { Text("Evolve into ${m.evolves}") }; Hint("Just as if you'd traded it. If it's holding the item it needs, that gets used up.") }
                    else Hint("Needs to hold ${m.needs} first. Give it the item in its game, save, then come back.")
                }
                Heading("Move to")
            }
            items(bank.places.filter { it != place }, key = { it.id }) { p ->
                val no = remember { try { bank.plan(m, p); null } catch (e: Problem) { e.message } }
                val dim = MaterialTheme.colorScheme.onSurfaceVariant
                ListItem({ Text(p.title, color = if (no == null) MaterialTheme.colorScheme.primary else dim) }, Modifier.clickable(no == null) { asking(p) }.testTag("to-${p.id}"),
                    supportingContent = if (no != null) ({ Text(no) }) else if (!p.isBank && p.gen != m.gen) ({ Text("Gen ${m.gen} to Gen ${p.gen}") }) else null)
            }
            item {
                Hint("Pokémon move one generation up or down at a time. To go further, move it into a game in between first.")
                if (place.isBank) TextButton({ releasing = true }, Modifier.padding(horizontal = 4.dp)) { Text("Release", color = MaterialTheme.colorScheme.error) }
            }
        }
    }
    ask?.let { a ->
        AlertDialog({ ask = null }, { TextButton({ ask = null; attempt {
            if (a.to != null) { val b = bank.move(m, place, box, slot, a.to); done("${m.title} is in ${a.to.title}, Box ${b + 1}.") } else { bank.evolve(m, place, box, slot); done("${m.title} evolved into ${m.evolves}.") }
        } }) { Text(if (a.to != null) "Move" else "Evolve") } }, dismissButton = { TextButton({ ask = null }) { Text("Cancel") } }, title = { Text(a.title) }, text = if (a.text.isEmpty()) null else ({ Text(a.text) }))
    }
    if (releasing) AlertDialog({ releasing = false }, { TextButton({ releasing = false; attempt { bank.release(box, slot); done("${m.title} was released.") } }) { Text("Release") } }, dismissButton = { TextButton({ releasing = false }) { Text("Cancel") } }, title = { Text("Release ${m.title}?") }, text = { Text("It can't be brought back.") })
    problem?.let { Note(it) { problem = null } }
}

/** Every Pokémon up to Gen 5, and which you've got across the bank and all your games. */
@Composable
private fun DexScreen(bank: PokeBank, back: () -> Unit, show: (PokeBank.Spot) -> Unit) {
    var trail by remember { mutableStateOf(listOf<Int>()) }
    var which by remember { mutableIntStateOf(0) }
    var gen by remember { mutableIntStateOf(0) }
    var search by remember { mutableStateOf("") }
    val grid = rememberLazyGridState()
    if (trail.isNotEmpty()) return key(trail) { DexPageScreen(DexPage.at(trail.last()), bank, { trail = trail.dropLast(1) }, show) { trail = trail + it } }
    val all = remember(gen) { DexPage.all.filter { gen == 0 || it.gen == gen } }
    val found = remember(all, which, search) { val q = search.trim(); all.filter { (which == 0 || (which == 1) == bank.has(it.id)) && (q.isEmpty() || it.name.contains(q, true) || "${it.id}" == q) } }
    Titled("Pokédex", back) { inset ->
        Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding())) {
            SearchBox(search, "Name or number") { search = it }
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { listOf("All", "Caught", "Missing").forEachIndexed { i, t -> FilterChip(which == i, { which = i }, { Text(t) }) } }
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { for (g in 0..5) FilterChip(gen == g, { gen = g }, { Text(if (g == 0) "Every gen" else "Gen $g") }) }
            Text("${all.count { bank.has(it.id) }} of ${all.size} caught", Modifier.padding(16.dp, 8.dp), style = Look.text(17))
            LazyVerticalGrid(GridCells.Adaptive(84.dp), Modifier.weight(1f), grid, PaddingValues(16.dp, 4.dp, 16.dp, 32.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(found.size, key = { found[it].id }) { i ->
                    val p = found[i]; val have = p.id in bank.yours; val was = p.id in bank.caught; val ink = if (have) Look.ink else Color.White; val r = RoundedCornerShape(14.dp)
                    Column(Modifier.height(62.dp).clip(r).background(if (have) Look.lime else Look.under(bank.practice)).then(if (was && !have) Modifier.border(2.dp, Look.lime, r) else Modifier).clickable { trail = listOf(p.id) }
                        .clearAndSetSemantics { contentDescription = "${p.name}, number ${p.id}, " + if (have) "you have it" else if (was) "caught before" else "missing"; role = Role.Button; onClick { trail = listOf(p.id); true } }.padding(5.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                        Text("%03d".format(p.id), style = Look.text(13, FontWeight.Medium, ink))
                        Text(p.name, style = Look.text(if (p.name.length > 8) 13 else 15, color = ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                item(span = { GridItemSpan(maxLineSpan) }) { Text((if (found.isEmpty()) "No match.\n\n" else "") + "Counts the bank and every game it can read. An outline means a game says you've caught it, but you don't have one now.", Modifier.padding(16.dp).navigationBarsPadding(), style = Look.text(15, FontWeight.Medium, Look.soft), textAlign = TextAlign.Center) }
            }
        }
    }
}

@Composable
private fun DexPageScreen(p: DexPage, bank: PokeBank, back: () -> Unit, show: (PokeBank.Spot) -> Unit, open: (Int) -> Unit) = Titled(p.name, back) { inset ->
    val have = bank.yours[p.id].orEmpty(); val got = bank.caught[p.id].orEmpty()
    @Composable fun Fact(k: String, v: String) = ListItem({ Text(v) }, overlineContent = { Text(k) })
    @Composable fun Other(n: Int, how: String) = ListItem({ Text(DexPage.at(n).name) }, Modifier.clickable { open(n) }, supportingContent = { Text(how) }, trailingContent = if (n in bank.yours) ({ Text("You have one", color = Look.lime) }) else null)
    LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
        item {
            Fact("Number", "${p.id}"); Fact("Type", p.types.joinToString(", ")); Fact("First seen in", "Gen ${p.gen}")
            if (have.isEmpty() && got.isEmpty()) Fact("Status", if (p.id in bank.seen) "Seen, not caught" else "Missing")
            if (have.isNotEmpty()) { Heading("Where yours are"); for (s in have) ListItem({ Text(s.place.title, color = MaterialTheme.colorScheme.primary) }, Modifier.clickable { show(s) }, supportingContent = { Text(if (s.box < 0) "Party" else "Box ${s.box + 1}") }); Hint("Tap one to open that box.") }
            if (got.isNotEmpty()) { Heading("Caught in"); for (g in got) ListItem({ Text(g.title) }) }
            if (p.from > 0) { Heading("Evolves from"); Other(p.from, p.how) }
            if (p.to.isNotEmpty()) { Heading("Evolves into"); for (n in p.to) Other(n, DexPage.at(n).how); Hint("These are the Black and White rules. Older games can differ.") }
        }
    }
}

/** Event Pokémon, three ways: cards, tickets and codes. */
@Composable
private fun EventsPage(bank: PokeBank, back: () -> Unit, go: (Page) -> Unit) {
    val c = LocalContext.current; val scope = rememberCoroutineScope(); val prefs = Prefs.of(c)
    var tick by remember { mutableIntStateOf(0) }
    var list by remember { mutableStateOf(false) }
    var dropping by remember { mutableStateOf<Pair<PokeBank.Place, PokeBank.Gift>?>(null) }
    var codes by remember { mutableStateOf(prefs.getBoolean("showCheats", false)) }
    var note by remember { mutableStateOf<String?>(null) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { us ->
        if (us.isNotEmpty()) note = us.joinToString("\n\n") { u ->
            try {
                val d = c.contentResolver.openInputStream(u)!!.use { it.upTo(2 shl 20) }
                val name = c.contentResolver.query(u, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Save.sav"
                bank.keepSave(d, name)?.let { "${it.title} is now in the row at the top of the bank." } ?: bank.add(d).let { m -> "${m.title}, level ${m.level}, is in the bank." }
            } catch (e: Problem) { e.message ?: "" } catch (e: Exception) { "That file couldn't be read." }
        }
    }
    if (list) return EventListPage(bank) { list = false; tick++ }
    Titled("Events", back) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                Button({ list = true }, Modifier.padding(16.dp, 12.dp, 16.dp, 4.dp).testTag("event-list")) { Text("Event list") }
                Hint("Real giveaways from Gen 1 to 5. Gen 4 and 5 cards go into your game's Mystery Gift, and you collect them there. Older ones go into the bank.")
                for (p in bank.places.filter { it.games != 0 }) {
                    val (cards, room) = remember(tick) { bank.gifts(p) }
                    if (cards.isNotEmpty()) {
                        Heading("Mystery Gift in ${p.title}: ${cards.size} of $room")
                        for (g in cards) ListItem({ Text(g.title) }, supportingContent = { Text(if (g.waiting) "Waiting for you in the game" else "Collected") }, trailingContent = { IconButton({ dropping = p to g }) { Icon(Icons.Default.Delete, "Delete ${g.title}") } })
                        Hint(if (p.gen == 4) "Collect them from the delivery man in any Poké Mart." else "Collect them from the delivery man in any Pokémon Center.")
                    }
                }
                Heading("From a file")
                Button({ pick.launch(arrayOf("*/*")) }, Modifier.padding(16.dp, 4.dp)) { Text("Add a card, Pokémon or save file") }
                Hint("For files you already have: .pk1 to .pk5, .wc4, .pcd, .pgt and .pgf. The Pokémon goes into the bank. A whole save (.sav) full of event Pokémon gets its own place in the bank, so you can move out the ones you want.")
                val hoenn = remember(tick) { bank.places.filter { it.gen == 3 || it.kind == 4 } }
                if (hoenn.isEmpty()) { Heading("Event tickets"); Hint("Add a Crystal, Ruby, Sapphire, Emerald, FireRed or LeafGreen save first.") }
                for (p in hoenn) {
                    Heading("Tickets for ${p.title}")
                    for (i in PokeBank.tickets.indices) key(tick, i) {
                        val has = remember { bank.ticket(i, p) }
                        if (has != 0) ListItem({ Text(PokeBank.tickets[i]) }, Modifier.clickable(has == PokeBank.CAN) { note = try { bank.give(i, p); if (i == 4) "The GS Ball is waiting. Walk into Goldenrod City's Pokémon Center and you'll be given it." else "${PokeBank.tickets[i]} is in the Key Items pocket. Take it to the ferry." } catch (e: Problem) { e.message }; tick++ }.testTag("ticket-$i-${p.id}"),
                            supportingContent = { Text(PokeBank.ticketFor[i]) }, trailingContent = { if (has == PokeBank.HAS) Icon(Icons.Default.Check, "You have it") })
                    }
                    Hint(when (p.kind) { 4 -> "You catch it yourself. Give the ball to Kurt in Azalea Town, come back a day later, then take it to the shrine in Ilex Forest."; 5 -> "You catch it yourself. Go to the harbour in Lilycove City once you've beaten the game."; 6 -> "You catch these yourself. Go to the harbour in Lilycove City. The Old Sea Map works as soon as you get there. The others need you to beat the game first."; else -> "You catch these yourself. Go to the harbour in Vermilion City once you have the Rainbow Pass." })
                }
                Heading("Codes")
                Switched("Allow cheat codes", codes) { codes = it; prefs.edit().putBoolean("showCheats", it).apply() }
                Hint("For event codes from an Action Replay, GameShark or R4 list. Pick the game, then Codes from the web. A DS game can read an R4's usrcheat.dat there. This is the same switch as the one in Settings.")
                if (codes) for (g in remember { Game.all() }) ListItem({ Text(g.title) }, Modifier.clickable { scope.launch(Dispatchers.Main.immediate) { withContext(Dispatchers.IO) { runCatching { Rom.load(g).also { CheatEngine.start(c) } } }.onSuccess { go(Page.Cheats(CheatList(g, it))) }.onFailure { note = (it as? Problem)?.message ?: "This game couldn't be opened." } } })
            }
        }
    }
    note?.let { Note(it) { note = null } }
    dropping?.let { (p, g) ->
        AlertDialog({ dropping = null }, { TextButton({ dropping = null; try { bank.removeGift(g.at, p) } catch (e: Problem) { note = e.message }; tick++ }) { Text("Delete") } }, dismissButton = { TextButton({ dropping = null }) { Text("Cancel") } }, title = { Text("Delete this card?") },
            text = { Text(if (g.waiting) "You haven't collected ${g.title} yet. Deleting the card deletes the gift too." else "You've already collected this one, so you'll only lose the card.") })
    }
}

/** Every giveaway the app knows. Picking one fetches it and puts it where it goes. */
@Composable
private fun EventListPage(bank: PokeBank, back: () -> Unit) {
    val c = LocalContext.current; val scope = rememberCoroutineScope()
    val all = remember { GameEvent.all(c) }
    var gen by remember { mutableIntStateOf(4) }
    var search by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf<GameEvent?>(null) }
    var busy by remember { mutableStateOf<GameEvent?>(null) }
    var note by remember { mutableStateOf<String?>(null) }
    val found = remember(gen, search) { val q = search.trim(); all.filter { if (q.isEmpty()) it.gen == gen else it.name.contains(q, true) || it.note.contains(q, true) } }
    fun get(e: GameEvent, p: PokeBank.Place?) { picked = null; busy = e; scope.launch(Dispatchers.Main.immediate) {
        note = try {
            val d = withContext(Dispatchers.IO) { e.fetch() }
            if (p != null) { bank.gift(d, p); "It's in Mystery Gift in ${p.title}. Open the game and talk to the delivery man in any ${if (p.gen == 4) "Poké Mart" else "Pokémon Center"} to collect it." }
            else bank.add(d).let { "${it.title}, level ${it.level}, is in the bank." }
        } catch (x: Problem) { x.message }
        busy = null
    } }
    Titled("Event list", back) { inset ->
        Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding())) {
            SearchBox(search, "Pokémon, item or event") { search = it }
            if (search.isBlank()) Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { for (g in 1..5) FilterChip(gen == g, { gen = g }, { Text("Gen $g") }) }
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = inset.calculateBottomPadding() + 16.dp)) {
                items(found) { e ->
                    ListItem({ Text(e.name) }, Modifier.clickable(busy == null) { if (bank.places.any(e::fits)) picked = e else if (e.canBank) get(e, null) else note = "This one has to be collected in the game. It needs a save from ${e.forGames}." }.testTag("event-${e.name}"),
                        supportingContent = if (e.about.isEmpty()) null else ({ Text(e.about) }), trailingContent = { if (busy === e) CircularProgressIndicator(Modifier.size(22.dp)) else if (search.isNotBlank()) Text("Gen ${e.gen}") })
                }
                item { Hint(if (found.isEmpty()) "No match." else "The files come from Project Pokémon's public events gallery, so you need to be online.") }
            }
        }
    }
    picked?.let { e ->
        val fit = bank.places.filter(e::fits)
        AlertDialog({ picked = null }, { TextButton({ picked = null }) { Text("Cancel") } }, title = { Text(e.name) }, text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (fit.any { it.game?.auto?.exists == true }) "Where should it go? A game you put it in will start from the last save made inside it. Anything you've done since then is lost." else "Where should it go?")
                for (p in fit) FilledTonalButton({ get(e, p) }, Modifier.fillMaxWidth()) { Text("Mystery Gift in ${p.title}") }
                if (e.canBank) FilledTonalButton({ get(e, null) }, Modifier.fillMaxWidth()) { Text("Straight into the bank") }
            }
        })
    }
    note?.let { Note(it) { note = null } }
}
