package com.elvinea.emulator

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.input.KeyboardType
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

private enum class Tool { LIST, ITEM, WILD, OWN, WEB }
private const val PUBLISHED = "Published codes"

@Composable
fun CheatPages(list: CheatList, back: () -> Unit) {
    val c = LocalContext.current
    var tool by remember { mutableStateOf(Tool.LIST) }
    LaunchedEffect(list) { if (list.match == null) { val m = withContext(Dispatchers.Default) { CheatEngine.start(c); runCatching { CheatEngine.match(list.rom) }.getOrNull() } ?: CheatMatch("", "none", "The cheat library couldn't be opened. You can still paste your own codes below.", emptyList(), emptyList(), emptyList(), 0, false, ""); withContext(Dispatchers.Main) { list.match = m } } }
    val home = { tool = Tool.LIST }
    when (tool) {
        Tool.LIST -> Cheats(list, back) { tool = it }
        Tool.ITEM -> ItemPicker(list, home)
        Tool.WILD -> WildPicker(list, home)
        Tool.OWN -> OwnCode(list, home)
        Tool.WEB -> WebCodes(list, home)
    }
    list.error?.let { Note(it) { list.error = null } }
}

@Composable
fun SearchBox(text: String, hint: String, set: (String) -> Unit) = OutlinedTextField(text, set, Modifier.fillMaxWidth().padding(16.dp, 6.dp), placeholder = { Text(hint) }, singleLine = true, leadingIcon = { Icon(Icons.Default.Search, null) },
    trailingIcon = { if (text.isNotEmpty()) IconButton({ set("") }) { Icon(Icons.Default.Close, "Clear search") } })

@Composable
private fun Cheats(list: CheatList, back: () -> Unit, open: (Tool) -> Unit) {
    var q by remember { mutableStateOf("") }
    Titled("Cheats", back, { if (list.onCount > 0) TextButton({ list.allOff() }) { Text("All off") } }) { inset ->
        val m = list.match
        if (m == null) Row(Modifier.padding(inset).padding(16.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp); Text("Finding cheats for this game…", Modifier.padding(start = 14.dp)) }
        else {
            val big = m.cheats.size > 150   // DS games can have thousands: a short list of the best, then folders
            var folder by remember { mutableStateOf<String?>(null) }
            val mine = list.sets.filter { it.name !in list.known }
            val groups = remember(m, q) { m.cheats.filter { q.isBlank() || (it.name + " " + it.help + " " + it.group).contains(q.trim(), true) }.groupBy { it.group }.toList().sortedBy { it.first == PUBLISHED } }
            val open1 = folder
            if (open1 != null) {
                androidx.activity.compose.BackHandler { folder = null }
                LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
                    item { TextButton({ folder = null }, Modifier.padding(horizontal = 4.dp)) { Text("All kinds of cheat") }; Heading(open1) }
                    items(groups.firstOrNull { it.first == open1 }?.second.orEmpty(), key = { it.name }) { CheatRow(list, it) }
                }
            } else Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding()).imePadding()) {
                if (m.cheats.isNotEmpty()) SearchBox(q, "Search cheats") { q = it }
                LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = inset.calculateBottomPadding() + 16.dp)) {
                    if (q.isBlank()) {
                        if (m.note.isNotEmpty()) item { Card2(m.note, m.kind.startsWith("hack")) }
                        if (m.items.isNotEmpty()) item { ListItem({ Text("Give me any item") }, Modifier.clickable { open(Tool.ITEM) }) }
                        if (m.species.isNotEmpty()) item { ListItem({ Text("Choose the next wild Pokémon") }, Modifier.clickable { open(Tool.WILD) }) }
                        item { ListItem({ Text("Get codes from the web") }, Modifier.clickable { open(Tool.WEB) }) }
                        item { ListItem({ Text("Add your own code") }, Modifier.clickable { open(Tool.OWN) }) }
                        if (mine.isNotEmpty()) item { Heading("Added by you") }
                        items(mine, key = { "mine:" + it.name }) { s ->
                            ListItem({ Text(s.name.ifEmpty { "Unnamed cheat" }) }, Modifier.toggleableRow(s.on) { list.set(s, it) }, trailingContent = {
                                Row(verticalAlignment = Alignment.CenterVertically) { IconButton({ list.remove(s) }) { Icon(Icons.Default.Close, "Remove ${s.name}") }; Switch(s.on, null) }
                            })
                        }
                    }
                    if (big && q.isBlank()) {
                        val on = m.cheats.filter(list::isOn); val best = m.cheats.filter { it.useful > 0 }.sortedBy { it.useful }
                        if (on.isNotEmpty()) { item { Heading("Switched on") }; items(on, key = { "on:" + it.name }) { CheatRow(list, it) } }
                        if (best.isNotEmpty()) { item { Heading("Most useful"); Hint("Where it says Press, the cheat waits until you press those buttons in the game.") }; items(best, key = { "best:" + it.name }) { CheatRow(list, it) } }
                        item { Heading("Everything") }
                        items(groups, key = { "g:" + it.first }) { (g, cs) -> ListItem({ Text(g) }, Modifier.clickable { folder = g }, trailingContent = { Text("${cs.size}") }) }
                        item { Hint("These come from public code lists. Nobody has checked every one, so make a save state before trying a new one.") }
                    } else if (big) {
                        val found = groups.flatMap { it.second }
                        items(found.take(200), key = { "f:" + it.name }) { CheatRow(list, it, true) }
                        if (found.size > 200) item { Hint("Showing the first 200 of ${found.size}. Type more to narrow it down.") }
                    } else for ((g, cs) in groups) {
                        item(key = "h:$g") { Heading(g); if (g == PUBLISHED) Hint("These come from public code lists. They load in the engine, but nobody has checked what each one does, so make a save state first.") }
                        items(cs, key = { g + ":" + it.name }) { CheatRow(list, it) }
                    }
                    if (groups.isEmpty() && q.isNotBlank()) item { Hint("No cheats match \"$q\".") }
                }
            }
        }
    }
}

@Composable
private fun CheatRow(list: CheatList, c: Cheat, showGroup: Boolean = false) = Switched(c.name, list.isOn(c), listOf(if (showGroup) c.group else "", c.help).filter { it.isNotEmpty() }.joinToString(" · ")) { list.toggle(c) }

@Composable
private fun ItemPicker(list: CheatList, back: () -> Unit) {
    val m = list.match ?: return
    var q by remember { mutableStateOf("") }
    var n by remember { mutableIntStateOf(99) }
    Titled("Give me any item", back) { inset ->
        Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding()).imePadding()) {
            Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { for (x in listOf(1, 10, 99, 999)) if (x <= m.itemMax) FilterChip(n == x, { n = x }, { Text("× $x") }) }
            Hint(if (list.rom.system == "GBA") "The item goes into your PC's item storage, replacing whatever is in that slot. Take it out, then switch the cheat off." else "The item goes into your bag, replacing the one in that slot. You need at least that many items already for it to show.")
            SearchBox(q, "Search ${m.items.size} items") { q = it }
            LazyColumn(contentPadding = PaddingValues(bottom = inset.calculateBottomPadding())) {
                items(m.items.filter { it.name.contains(q.trim(), true) }, key = { it.id }) { i -> ListItem({ Text(i.name) }, Modifier.clickable { if (list.take(CheatEngine.addItem(list.sets, list.rom, i, n))) back() }) }
            }
        }
    }
}

@Composable
private fun WildPicker(list: CheatList, back: () -> Unit) {
    val m = list.match ?: return
    var q by remember { mutableStateOf("") }
    var lv by remember { mutableFloatStateOf(50f) }
    Titled("Next wild Pokémon", back) { inset ->
        Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding()).imePadding()) {
            if (m.wildLevel) Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) { Text("Level ${lv.roundToInt()}", Modifier.width(84.dp)); Slider(lv, { lv = it }, valueRange = 2f..100f) }
            Hint(m.wildHelp)
            SearchBox(q, "Search Pokémon") { q = it }
            LazyColumn(contentPadding = PaddingValues(bottom = inset.calculateBottomPadding())) {
                items(m.species.filter { it.name.contains(q.trim(), true) }, key = { it.id }) { s -> ListItem({ Text(s.name) }, Modifier.clickable { if (list.take(CheatEngine.addWild(list.sets, list.rom, s, lv.roundToInt()))) back() }) }
            }
        }
    }
}

@Composable
private fun OwnCode(list: CheatList, back: () -> Unit) {
    var name by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    Titled("Your own code", back) { inset ->
        Column(Modifier.fillMaxSize().padding(inset).imePadding().padding(16.dp), Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true)
            OutlinedTextField(code, { code = it }, Modifier.fillMaxWidth(), label = { Text("Code") }, minLines = 5, maxLines = 10, textStyle = LocalTextStyle.current.copy(fontFamily = FontFamily.Monospace))
            Text("Paste it as you found it. " + if (list.rom.isDs) "DS games use Action Replay codes: pairs of 8 letters and numbers." else "GameShark, Action Replay, Code Breaker and Game Genie codes are recognised for you.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Button({ if (list.take(CheatEngine.addOwn(list.sets, name, code, list.rom.system))) back() }, enabled = code.isNotBlank()) { Text("Add code") }
        }
    }
}

private const val WEB_LIMIT = 8 shl 20
private fun InputStream.upTo(limit: Int): ByteArray {
    val o = ByteArrayOutputStream(); val b = ByteArray(1 shl 16)
    while (true) { val n = read(b); if (n < 0) return o.toByteArray(); o.write(b, 0, n); if (o.size() > limit) throw Problem("That's too big to be a list of codes.") }
}
private fun fetchPage(typed: String): String {
    val url = try { URL(CheatEngine.fileLink(typed)) } catch (e: java.net.MalformedURLException) { throw Problem("That doesn't look like a link.") }
    if (url.protocol != "https" || !url.host.contains('.')) throw Problem("That doesn't look like a link.")
    try {
        val c = url.openConnection() as HttpURLConnection
        c.connectTimeout = 20000; c.readTimeout = 30000
        c.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14; Mobile) GameShelf")
        try {
            if (c.responseCode == 404) throw Problem("There's nothing at that link.")
            if (c.responseCode != 200) throw Problem("That site wouldn't let the app read the page. Open it in your browser, copy the codes and use Paste instead.")
            return String(c.inputStream.use { it.upTo(WEB_LIMIT) })
        } finally { c.disconnect() }
    } catch (e: IOException) { throw Problem("Couldn't open that link. Check it and your connection.") }
}

/** Finds codes on a web page, in a file or in copied text, and adds the ones you tick. */
@Composable
private fun WebCodes(list: CheatList, back: () -> Unit) {
    val c = LocalContext.current; val web = LocalUriHandler.current; val clip = LocalClipboardManager.current; val scope = rememberCoroutineScope()
    var link by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var found by remember { mutableStateOf(emptyList<CheatEngine.Found>()) }
    var ticked by remember { mutableStateOf(emptySet<CheatEngine.Found>()) }
    var q by remember { mutableStateOf("") }
    val title = (list.match?.title?.substringBefore(" (") ?: "").ifEmpty { list.game.title }
    var r4 by remember { mutableStateOf(R4Cheats.file.exists()) }
    fun look(get: () -> ByteArray) { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true; problem = null
        withContext(Dispatchers.IO) { runCatching {
            val d = get()
            if (R4Cheats.isOne(d)) { runCatching { if (!R4Cheats.file.exists() || !R4Cheats.file.readBytes().contentEquals(d)) R4Cheats.file.writeSafely(d) }; R4Cheats.codes(d, list.rom) }   // worth keeping even if this game isn't in it
            else if (d.size > WEB_LIMIT) throw Problem("That file is too big to be a list of codes.") else CheatEngine.find(String(d), list.rom.system)
        } }.onSuccess { if (it.isEmpty()) problem = "No ${if (list.rom.isDs) "Action Replay" else "cheat"} codes for this kind of game were found there."; ticked = if (it.size == 1) it.toSet() else emptySet(); found = it }
            .onFailure { problem = (it as? Problem)?.message ?: "That couldn't be read." }
        r4 = R4Cheats.file.exists(); busy = false
    } }
    fun use(get: () -> String) { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true; problem = null
        withContext(Dispatchers.IO) { runCatching { CheatEngine.find(get(), list.rom.system) } }
            .onSuccess { if (it.isEmpty()) problem = "No ${if (list.rom.isDs) "Action Replay" else "cheat"} codes for this kind of game were found there."; ticked = if (it.size == 1) it.toSet() else emptySet(); found = it }
            .onFailure { problem = (it as? Problem)?.message ?: "That couldn't be read." }
        busy = false
    } }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { u -> if (u != null) look { c.contentResolver.openInputStream(u)!!.use { it.upTo(R4Cheats.LIMIT) } } }
    if (found.isNotEmpty()) Titled("${found.size} found", { found = emptyList(); q = "" }, {
        TextButton({ if (list.take(CheatEngine.addFound(list.sets, found.filter { it in ticked }, list.rom.system))) back() }, enabled = ticked.isNotEmpty()) { Text(if (ticked.isEmpty()) "Add" else "Add ${ticked.size}") }
    }) { inset ->
        val shown = remember(found, q) { found.filter { it.name.contains(q.trim(), true) } }
        Column(Modifier.fillMaxSize().padding(top = inset.calculateTopPadding()).imePadding()) {
            if (found.size > 10) SearchBox(q, "Search these codes") { q = it }
            LazyColumn(contentPadding = PaddingValues(bottom = inset.calculateBottomPadding() + 16.dp)) {
                item { Hint("They're added switched off. Check the page was for your version of the game, and make a save state before trying one.") }
                item { TextButton({ ticked = if (ticked.size == shown.size) emptySet() else shown.toSet() }, Modifier.padding(horizontal = 4.dp)) { Text(if (ticked.size == shown.size) "Untick all" else "Tick all") } }
                items(shown) { f ->
                    ListItem({ Text(f.name.ifEmpty { "Unnamed code" }) }, Modifier.clickable { ticked = if (f in ticked) ticked - f else ticked + f }, leadingContent = { Checkbox(f in ticked, null) },
                        supportingContent = { Text(f.lines.take(2).joinToString("  ") + if (f.lines.size > 2) "  and ${f.lines.size - 2} more" else "", fontFamily = FontFamily.Monospace) })
                }
            }
        }
    } else Titled("Codes from the web", back) { inset ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = inset) { item {
            problem?.let { Card2(it, true) }
            Button({ web.openUri(CheatEngine.searchLink(title, list.rom.system)) }, Modifier.fillMaxWidth().padding(16.dp, 8.dp)) { Text("Search for $title codes") }
            Hint("Opens in your browser. When you find a page with codes, copy its link, or copy the codes themselves, and come back here.")
            if (list.rom.isDs) {
                Heading("From an R4 card")
                Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                    if (r4) FilledTonalButton({ look { R4Cheats.file.readBytes() } }, enabled = !busy) { Text("Look in your R4 file") }
                    FilledTonalButton({ pick.launch(arrayOf("*/*")) }, enabled = !busy) { Text(if (r4) "Change" else "Choose usrcheat.dat") }
                }
                Hint("The file is in the __rpg or _rpg folder on the card, under cheats. You only need to pick it once.")
            }
            Heading("Use a link")
            OutlinedTextField(link, { link = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), label = { Text("Link to the page or file") }, singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri))
            Button({ use { fetchPage(link) } }, Modifier.padding(16.dp, 8.dp), enabled = link.isNotBlank() && !busy) { Text(if (busy) "Looking…" else "Get codes") }
            Heading("Or use copied text or a file")
            Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                FilledTonalButton({ val t = clip.getText()?.text.orEmpty(); use { t } }, enabled = !busy) { Text("Paste") }
                FilledTonalButton({ pick.launch(arrayOf("*/*")) }, enabled = !busy) { Text("Choose a file") }
            }
            Hint("Works with web pages, plain lists, RetroArch .cht files, mGBA .cheats files and R4 usrcheat.dat files.")
        } }
    }
}
