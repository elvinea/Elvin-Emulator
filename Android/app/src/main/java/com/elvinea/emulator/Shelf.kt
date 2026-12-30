package com.elvinea.emulator

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Cable
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

fun saveTo(c: Context, u: Uri, d: ByteArray): String = try { c.contentResolver.openOutputStream(u)!!.use { it.write(d) }; "Backed up." } catch (e: Exception) { "That couldn't be written there." }

/** The shelf: Game Boy games in one tab, DS in the other. */
@Composable
fun Shelf(go: (Page) -> Unit) {
    val c = LocalContext.current; val scope = rememberCoroutineScope(); val prefs = Prefs.of(c)
    var ds by remember { mutableStateOf(prefs.getBoolean("shelfDS", false)) }
    var all by remember { mutableStateOf(Game.all()) }
    var problem by remember { mutableStateOf<String?>(null) }
    var add by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    val games = remember(all, ds) { all.filter { (Game.system(it) == "NDS") == ds } }
    val latest = remember(games) { games.filter { it.auto.exists }.maxByOrNull { it.auto.time } }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { u ->
        if (u.isNotEmpty()) scope.launch(Dispatchers.Main.immediate) { busy = true; problem = withContext(Dispatchers.IO) { addFiles(c, u) }; all = Game.all(); busy = false }
    }
    fun play(g: Game) { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true
        withContext(Dispatchers.IO) { runCatching { Rom.load(g).also { CheatEngine.start(c) } } }.onSuccess { go(Page.Play(g, it, g.auto)) }.onFailure { problem = (it as? Problem)?.message ?: "This game couldn't be opened." }
        busy = false
    } }
    @Composable fun Tab(name: String, isDs: Boolean, m: Modifier) = Column(m.width(IntrinsicSize.Max).clickable(role = Role.Tab) { ds = isDs; prefs.edit().putBoolean("shelfDS", isDs).apply() }.semantics { selected = ds == isDs }.heightIn(min = 48.dp), Arrangement.Center) {
        Text(name, style = Look.text(if (ds == isDs) 25 else 20), maxLines = 1)
        Box(Modifier.padding(top = 5.dp).fillMaxWidth().height(5.dp).background(if (ds == isDs) Look.lime else Color.Transparent, CircleShape))
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(Look.wall(ds))) {
        val across = maxOf(2, (maxWidth / 185.dp).toInt())
        Column(Modifier.fillMaxSize().statusBarsPadding().displayCutoutPadding()) {
            Row(Modifier.padding(20.dp, 8.dp, 20.dp, 14.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Tab("Game Boy", false, Modifier.testTag("tab-gb")); Tab("DS", true, Modifier.testTag("tab-ds")); Spacer(Modifier.weight(1f))
                RoundButton(Icons.Default.Inventory2, "Bank") { go(Page.Bank(null)) }
                RoundButton(Icons.Default.Tune, "Settings") { go(Page.Settings) }
                Box {
                    RoundButton(Icons.Default.Add, "Add games", Look.lime, Look.ink) { add = true }
                    DropdownMenu(add, { add = false }) {
                        DropdownMenuItem({ Text("Copy from a repo") }, { add = false; go(Page.Repos) })
                        DropdownMenuItem({ Text("Download from a link") }, { add = false; go(Page.Link) })
                        DropdownMenuItem({ Text("Add from this phone") }, { add = false; pick.launch(arrayOf("*/*")) })
                    }
                }
            }
            if (all.isEmpty()) Column(Modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(12.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                Text("Your shelf is empty", style = Look.text(28))
                Text("Copy games from a GitHub repo, download one from a link, or pick files already on this phone.", Modifier.widthIn(max = 340.dp).padding(bottom = 8.dp), style = Look.text(17, FontWeight.Medium), textAlign = TextAlign.Center)
                val wide = Modifier.widthIn(max = 340.dp).fillMaxWidth()
                Slab("Copy from a repo", wide, Look.lime, Look.ink) { go(Page.Repos) }
                Slab("Download from a link", wide) { go(Page.Link) }
                Slab("Add from this phone", wide) { pick.launch(arrayOf("*/*")) }
            } else LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                items(games.chunked(across), key = { it[0].file }) { row ->
                    Column {
                        Row(Modifier.padding(horizontal = 24.dp), Arrangement.spacedBy(18.dp)) {
                            for (g in row) key(g.file) { Cartridge(g, Game.system(g), Modifier.weight(1f)) { go(Page.One(g)) } }
                            repeat(across - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                        Box(Modifier.fillMaxWidth().height(14.dp).background(Look.plank(ds)))
                        Box(Modifier.fillMaxWidth().height(6.dp).background(Look.under(ds)))
                    }
                }
                if (games.isEmpty()) item { Text(if (ds) "No DS games yet. Tap + to add some." else "No Game Boy games yet. Tap + to add some.", Modifier.fillMaxWidth().padding(24.dp, 40.dp), style = Look.text(17, FontWeight.Medium), textAlign = TextAlign.Center) }
            }
            latest?.let { g ->
                Row(Modifier.align(Alignment.CenterHorizontally).navigationBarsPadding().padding(20.dp, 6.dp, 20.dp, 10.dp).widthIn(max = 560.dp).fillMaxWidth().height(72.dp).background(Look.ink, CircleShape).padding(start = 24.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) { Text("Carry on playing", style = Look.text(15, FontWeight.Medium, Look.soft)); Text(g.title, style = Look.text(19), maxLines = 1, overflow = TextOverflow.Ellipsis) }
                    PlayButton(52.dp, "Carry on") { play(g) }
                }
            }
        }
    }
    problem?.let { Note(it) { problem = null } }
}

/** One game: play it, link it, and look after its cheats and saves. */
@Composable
fun GamePage(g: Game, back: () -> Unit, go: (Page) -> Unit) {
    val c = LocalContext.current; val scope = rememberCoroutineScope()
    val system = remember { Game.system(g) }; val ds = system == "NDS"; val body = Look.body(g)
    var tick by remember { mutableIntStateOf(0) }
    val picture by produceState<Bitmap?>(null, tick) { withContext(Dispatchers.Main) { value = withContext(Dispatchers.IO) { g.auto.picture() } } }
    var on by remember { mutableIntStateOf(0) }
    val bankable = remember(tick) { PokeBank.readable(g) }
    var busy by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    var more by remember { mutableStateOf(false) }
    var slot by remember { mutableStateOf<Slot?>(null) }
    var ask by remember { mutableStateOf("") }   // which question is showing
    var link by remember { mutableStateOf("") }
    var out by remember { mutableStateOf<ByteArray?>(null) }
    BackHandler(onBack = back)
    fun load(then: (Rom) -> Unit) { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true
        withContext(Dispatchers.IO) { runCatching { Rom.load(g).also { CheatEngine.start(c) } } }.onSuccess(then).onFailure { note = (it as? Problem)?.message ?: "This game couldn't be opened." }
        busy = false
    } }
    fun play(from: Slot?) = load { go(Page.Play(g, it, from)) }
    fun attempt(good: String, f: () -> Unit) { note = try { f(); good } catch (e: Problem) { e.message } catch (e: IOException) { "That file couldn't be read." }; tick++ }
    fun restore(d: ByteArray) = attempt("That save is in place. The one you had is under Restore if you want it back.") { Vault.restore(d, g) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { u -> val d = out; if (u != null && d != null) note = saveTo(c, u, d) }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { u -> if (u != null) { val d = runCatching { c.contentResolver.openInputStream(u)!!.use { it.readBytes() } }.getOrNull(); if (d == null) note = "That file couldn't be read." else restore(d) } }
    LaunchedEffect(tick) { withContext(Dispatchers.Main) { on = withContext(Dispatchers.IO) { runCatching { CheatEngine.start(c); CheatList(g, Rom.load(g)).onCount }.getOrDefault(0) } } }

    Column(Modifier.fillMaxSize().background(Look.wall(ds)).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().displayCutoutPadding().padding(horizontal = 20.dp).navigationBarsPadding().padding(bottom = 20.dp), Arrangement.spacedBy(18.dp)) {
            // The cartridge pushed into the top of the screen, with the last thing you saw
            Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(0.dp, 0.dp, 34.dp, 34.dp)).background(body)) {
                Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(10.dp).background(Color.Black.copy(alpha = 0.18f)))
                Box(Modifier.statusBarsPadding().padding(12.dp, 18.dp, 12.dp, 22.dp).fillMaxWidth().aspectRatio(if (system == "GBA") 1.5f else if (ds) 4f / 3 else 10f / 9).clip(RoundedCornerShape(16.dp)).background(Look.ink), Alignment.Center) {
                    val p = picture
                    if (p != null) Image(p.asImageBitmap(), "The last thing you saw", Modifier.fillMaxSize(), contentScale = ContentScale.Fit, filterQuality = FilterQuality.None) else Sign(g, Modifier.size(110.dp))
                    Box(Modifier.align(Alignment.TopStart).padding(10.dp)) { RoundButton(Icons.AutoMirrored.Filled.ArrowBack, "Back to games", Look.ink, go = back) }
                    Box(Modifier.align(Alignment.TopEnd).padding(10.dp)) {
                        RoundButton(Icons.Default.MoreVert, "More", Look.ink) { more = true }
                        DropdownMenu(more, { more = false }) {
                            DropdownMenuItem({ Text("Start from the title screen") }, { more = false; play(null) })
                            DropdownMenuItem({ Text("Remove game") }, { more = false; ask = "remove" })
                        }
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(g.title, style = Look.text(31), maxLines = 3, overflow = TextOverflow.Ellipsis)
                    Text((if (ds) "DS" else system) + if (tick >= 0 && g.auto.exists) ", played " + DateUtils.getRelativeTimeSpanString(g.auto.time, System.currentTimeMillis(), DateUtils.DAY_IN_MILLIS).toString().replaceFirstChar { it.lowercase() } else ", not played yet", style = Look.text(16, FontWeight.SemiBold))
                }
                PlayButton { play(g.auto) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Big(Icons.Default.Cable, Look.lime, "Link up", if (ds) "Experimental" else "Trade, battle", Modifier.weight(1f)) { load { go(Page.LinkUp(g, it)) } }
                if (bankable) Big(Icons.Default.Inventory2, Look.warm, "Bank", "Move Pokémon", Modifier.weight(1f)) { go(Page.Bank(g)) }
            }
            if (remember { Prefs.of(c).getBoolean("showCheats", false) }) Big(Icons.Default.Star, Look.gold, "Cheats", if (on == 0) "None on" else "$on switched on", Modifier.fillMaxWidth()) { load { go(Page.Cheats(CheatList(g, it))) } }
            Text("Saves", style = Look.text(21))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (n in 1..4) key(n, tick) {
                    val s = g.slot("$n"); val ink = if (s.exists) Look.ink else Color.White
                    Column(Modifier.weight(1f).heightIn(min = 78.dp).clip(RoundedCornerShape(14.dp)).background(if (s.exists) Look.warm else Look.under(ds)).clickable(s.exists, role = Role.Button) { slot = s }.testTag("slot-$n"), Arrangement.Center, Alignment.CenterHorizontally) {
                        Text("$n", style = Look.text(22, color = ink)); Text(if (s.exists) short(s.time) else "Empty", style = Look.text(14, FontWeight.SemiBold, ink), maxLines = 1)
                    }
                }
            }
            Row(Modifier.padding(top = 0.dp), Arrangement.spacedBy(10.dp)) {
                Slab("Back up", Modifier.weight(1f), Look.under(ds)) { ask = "backup" }
                Slab("Restore", Modifier.weight(1f), Look.under(ds)) { ask = "restore" }
            }
        }
    }
    note?.let { Note(it) { note = null } }
    slot?.let { s -> AlertDialog({ slot = null }, { TextButton({ slot = null; play(s) }) { Text("Play from here") } }, dismissButton = { TextButton({ slot = null }) { Text("Cancel") } }, title = { Text("Slot ${s.name}") }, text = { Text("Saved " + DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(s.time))) }) }
    when (ask) {
        "remove" -> AlertDialog({ ask = "" }, { TextButton({ ask = ""; g.path.delete(); back() }) { Text("Remove") } }, dismissButton = { TextButton({ ask = "" }) { Text("Cancel") } }, title = { Text("Remove ${g.title}?") }, text = { Text("Your save and cheats stay on the phone.") })
        "backup" -> Choices("Back up", "The .sav works in other emulators too.", { ask = "" }, listOf(
            "The game's save (.sav)" to { if (!Vault.hasSave(g)) note = "There's no save for this game yet. Save inside the game first." else { out = g.save.readBytes(); save.launch(g.base + ".sav") } },
            "Save, save states and cheats (.zip)" to { try { out = Vault.zip(g); save.launch(g.base + " backup.zip") } catch (e: Problem) { note = e.message } }))
        "restore" -> Choices("Restore a save", "Your save now is kept, so you can go back to it from here.", { ask = "" }, listOf<Pair<String, () -> Unit>>("From this phone" to { open.launch(arrayOf("*/*")) }, "From a link" to { link = ""; ask = "link" }) +
            Vault.kept(g).take(3).map { f -> "Go back to " + (Vault.time(f)?.let { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(it) } ?: f.name) to { attempt("Your save is back to how it was then.") { Vault.goBack(g, f) } } })
        "link" -> AlertDialog({ ask = "" }, { TextButton({ ask = ""; scope.launch(Dispatchers.Main.immediate) { withContext(Dispatchers.IO) { runCatching { WebGame.file(link) } }.onSuccess(::restore).onFailure { note = (it as? Problem)?.message ?: "That couldn't be downloaded." } } }, enabled = link.isNotBlank()) { Text("Restore") } }, dismissButton = { TextButton({ ask = "" }) { Text("Cancel") } },
            title = { Text("Save from a link") }, text = { OutlinedTextField(link, { link = it }, label = { Text("Link to the .sav file") }, singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri)) })
    }
}
private fun short(t: Long): String = if (DateUtils.isToday(t)) DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(t)) else SimpleDateFormat(if (System.currentTimeMillis() - t < 6 * DateUtils.DAY_IN_MILLIS) "EEE" else "d MMM", Locale.getDefault()).format(Date(t))

@Composable
private fun Choices(title: String, text: String, close: () -> Unit, list: List<Pair<String, () -> Unit>>) = AlertDialog(close, {}, dismissButton = { TextButton(close) { Text("Cancel") } }, title = { Text(title) }, text = {
    Column { Text(text); Spacer(Modifier.height(8.dp)); for ((t, f) in list) Text(t, Modifier.fillMaxWidth().clickable(role = Role.Button) { close(); f() }.padding(vertical = 14.dp), color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge) }
})

@Composable
private fun Big(icon: ImageVector, tint: Color, title: String, under: String, m: Modifier, go: () -> Unit) = Row(m.heightIn(min = 84.dp).clip(RoundedCornerShape(20.dp)).background(Look.ink).clickable(role = Role.Button, onClick = go).padding(horizontal = 14.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
    Icon(icon, null, Modifier.size(28.dp), tint)
    Column { Text(title, style = Look.text(19)); Text(under, style = Look.text(14, FontWeight.Medium, Look.soft), maxLines = 1) }
}

/** Choosing who to link with: another game on this phone, or another phone. */
@Composable
fun LinkPage(g: Game, rom: Rom, invite: String?, back: () -> Unit, go: (Page) -> Unit) {
    val c = LocalContext.current; val scope = rememberCoroutineScope(); val prefs = Prefs.of(c)
    val s = remember { LinkSession(c.applicationContext, g, rom, kotlinx.coroutines.MainScope()) }
    var started by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf(LinkSession.name(c)) }
    var blue by remember { mutableStateOf(prefs.getBoolean("linkBlue", false) && LinkSession.bluePermissions.all { c.checkSelfPermission(it) == android.content.pm.PackageManager.PERMISSION_GRANTED }) }
    var address by remember { mutableStateOf("") }
    var note by remember { mutableStateOf<String?>(null) }
    val others = remember { val same = if (rom.system == "GBA") listOf("GBA") else listOf("GB", "GBC"); Game.all().filter { it != g && Game.system(it) in same } }
    val allow = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { r -> blue = r.values.all { it }; prefs.edit().putBoolean("linkBlue", blue).apply(); if (!blue) note = "Without that permission, linking works over Wi-Fi only." }
    s.onReady = { started = true; go(Page.Play(g, rom, g.auto, Cable.Phone(s))) }
    DisposableEffect(Unit) { onDispose { if (!started) s.finish(null) } }
    LaunchedEffect(Unit) { if (invite != null) s.joinInvite(invite) }
    // Going off to WhatsApp and back shouldn't lose the line
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current; val view = androidx.compose.ui.platform.LocalView.current
    DisposableEffect(owner) {
        var been = false
        val w = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) been = true; if (e == androidx.lifecycle.Lifecycle.Event.ON_START && been) { been = false; s.wake() } }
        owner.lifecycle.addObserver(w); onDispose { owner.lifecycle.removeObserver(w); view.keepScreenOn = false }
    }
    fun send(l: String, text: String) = c.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, "$text $l"), null))
    val board = c.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
    fun copyLink(l: String) = board.setPrimaryClip(android.content.ClipData.newPlainText("Link", l))
    fun pasted() = board.primaryClip?.let { if (it.itemCount > 0) it.getItemAt(0).coerceToText(c).toString() else "" } ?: ""
    val p = s.phase
    view.keepScreenOn = p == LinkSession.Phase.Inviting || p is LinkSession.Phase.Calling
    Titled("Link up", { if (p == LinkSession.Phase.Idle || p is LinkSession.Phase.Ended) back() else s.finish(null) }) { inset ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = inset) {
            s.trouble?.let { item { Card2(it, true) } }
            when (p) {
                is LinkSession.Phase.Calling -> item {
                    Busy("Connecting to ${p.name}…")
                    val l = s.link
                    if (s.slow && l != null) {
                        Heading("Not through yet")
                        Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { Button({ send(l, "Tap this so our phones can connect.") }) { Text("Send a link back") }; TextButton({ copyLink(l) }) { Text("Copy the link") } }
                        Hint("Their router needs to know you're coming. Send this link back to ${p.name}, then keep this screen open. They need Game Shelf open too. If it still won't connect, swap round so you host.")
                    }
                }
                LinkSession.Phase.Inviting -> item {
                    val l = s.link
                    if (l == null) Busy("Getting your link ready") else {
                        Row(Modifier.padding(16.dp, 16.dp, 16.dp, 0.dp), Arrangement.spacedBy(8.dp)) { Button({ send(l, "Link up with me on Game Shelf.") }) { Text("Send the link") }; TextButton({ copyLink(l) }) { Text("Copy the link") } }
                        Busy(if (s.replied) "Got their reply. Connecting…" else "Waiting for them to tap it")
                        Hint(when {
                            s.doors and FarWire.ONLINE == 0 -> "This phone doesn't seem to be on the internet, so only someone on your own network could join."
                            s.doors and FarWire.DOOR != 0 -> "Your router will let them in, so one tap should be enough. The link works once, and stops working when you leave this screen."
                            s.doors and (FarWire.STRICT or FarWire.SHARED) != 0 -> "This looks like mobile data or a strict network, which often blocks hosting. If it doesn't connect, try home Wi-Fi, or ask them to host. The link works once."
                            else -> "The link works once, and stops working when you leave this screen. They may need to send you one back."
                        })
                        Heading("If they send a link back")
                        Button({ s.reply(pasted()) }, Modifier.padding(16.dp, 4.dp)) { Text("Paste their reply") }
                        Hint("Some routers need this. Tap the link they send, or copy it and paste it here. Keep this screen open until you're connected.")
                    }
                }
                is LinkSession.Phase.Starting -> item { Busy("Getting ready with ${p.name}…"); Hint("The first time can take a moment while the phones check they have the same games.") }
                LinkSession.Phase.Running -> item { Busy("Starting…") }
                is LinkSession.Phase.Asked -> item { Card2("${p.name} wants to link, playing ${p.title}.", false); Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { Button({ s.accept() }) { Text("Link up") }; TextButton({ s.refuse() }) { Text("Not now") } } }
                LinkSession.Phase.Hosting -> item {
                    Busy("Waiting for someone to join"); Hint("On the other phone, open their game, then Link up and Join.")
                    s.address?.let { ListItem({ Text("This phone's number") }, trailingContent = { Text(it, style = MaterialTheme.typography.titleMedium) }); Hint("Only needed if the other phone can't see this one.") }
                }
                LinkSession.Phase.Looking -> {
                    items(s.peers.toList(), key = { it.id }) { x -> ListItem({ Text(x.name) }, Modifier.clickable { s.join(x) }, trailingContent = { Text(if (x.blue) "Bluetooth" else "Wi-Fi") }) }
                    item {
                        Busy(if (s.peers.isEmpty()) "Looking for phones that are hosting" else "Still looking")
                        Heading("Can't see them?")
                        OutlinedTextField(address, { address = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), label = { Text("Their phone's number") }, singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri))
                        Button({ s.join(address) }, Modifier.padding(16.dp, 8.dp), enabled = address.isNotBlank()) { Text("Connect") }
                        Hint("Some networks stop phones finding each other. Type the number shown on the phone that's hosting.")
                    }
                }
                else -> {
                    item {
                        if (p is LinkSession.Phase.Ended) Card2(p.why, false)
                        Heading("With another phone")
                        OutlinedTextField(name, { name = it.take(20); prefs.edit().putString("linkName", name).apply() }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), label = { Text("Your name") }, singleLine = true)
                        Row(Modifier.padding(16.dp, 10.dp), Arrangement.spacedBy(10.dp)) { Button({ s.startHosting(blue) }, Modifier.weight(1f)) { Text("Host") }; Button({ s.startLooking(blue) }, Modifier.weight(1f)) { Text("Join") } }
                        if (LinkSession.blueWorks) Switched("Use Bluetooth too", blue) { if (it) allow.launch(LinkSession.bluePermissions) else { blue = false; prefs.edit().putBoolean("linkBlue", false).apply() } }
                        Hint(if (rom.isDs) "DS wireless is an experiment. It needs good Wi-Fi, and some games may not connect or may drop out. One of you hosts, the other joins, then use the game's own wireless menu."
                            else "One of you hosts, the other joins. Use the same Wi-Fi, or one phone's hotspot. Bluetooth is slower, so it's best for trading. You both need a copy of both games, and you both carry on from where you left off.")
                        if (!rom.isDs) {
                            Heading("Over the internet")
                            Row(Modifier.padding(16.dp, 4.dp), Arrangement.spacedBy(10.dp)) { Button({ s.startInviting() }, Modifier.weight(1f)) { Text("Host online") }; Button({ s.joinInvite(pasted()) }, Modifier.weight(1f)) { Text("Paste a link") } }
                            Hint("For a friend somewhere else. You send them a link, they tap it, and your phones connect straight to each other. Home Wi-Fi works best for whoever hosts. If you're joining, tap their link, or copy it and paste it here.")
                        }
                        if (!rom.isDs) { Heading("With another game on this phone"); Hint(if (others.isEmpty()) "There's no other ${if (rom.system == "GBA") "GBA" else "Game Boy"} game on this phone to link with." else "Both games show at once, so you can trade with yourself. Tap a picture to pick which one the buttons work.") }
                    }
                    if (!rom.isDs) items(others, key = { it.file }) { o ->
                        ListItem({ Text(o.title) }, Modifier.clickable { scope.launch(Dispatchers.Main.immediate) { withContext(Dispatchers.IO) { runCatching { Rom.load(o) } }.onSuccess { started = true; go(Page.Play(g, rom, null, Cable.Pair(o, it))) }.onFailure { note = (it as? Problem)?.message } } }, trailingContent = { Text(Game.system(o)) })
                    }
                }
            }
        }
    }
    note?.let { Note(it) { note = null } }
}
@Composable
private fun Busy(t: String) = Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp); Text(t, Modifier.padding(start = 14.dp)) }

/** Someone's invite: which of your games do you want to link with? */
@Composable
fun JoinPage(p: Page.Join, back: () -> Unit, go: (Page) -> Unit) {
    val scope = rememberCoroutineScope(); val who = p.note.name.ifEmpty { "Someone" }
    var note by remember { mutableStateOf<String?>(null) }
    val games = remember { Game.all().filter { val s = Game.system(it); if (p.note.system == "GB") s == "GB" || s == "GBC" else s == p.note.system } }
    Titled("Link up with $who", back) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                Heading("Which game are you playing?")
                Hint(if (games.isEmpty()) "There's no ${if (p.note.system == "GBA") "GBA" else "Game Boy"} game on this phone to link with." else "$who wants to link up. You both need a copy of both games, and you both carry on from where you left off.")
            }
            items(games, key = { it.file }) { g ->
                ListItem({ Text(g.title) }, Modifier.clickable { scope.launch(Dispatchers.Main.immediate) { withContext(Dispatchers.IO) { runCatching { Rom.load(g) } }.onSuccess { go(Page.LinkUp(g, it, p.code)) }.onFailure { note = (it as? Problem)?.message ?: "This game couldn't be opened." } } }, trailingContent = { Text(Game.system(g)) })
            }
        }
    }
    note?.let { Note(it) { note = null } }
}
