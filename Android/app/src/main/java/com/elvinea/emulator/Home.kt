package com.elvinea.emulator

import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

sealed interface Page {
    data object Shelf : Page
    data object Repos : Page
    data object Link : Page
    data object Settings : Page
    class Files(val repo: SavedRepo) : Page
    class Play(val game: Game, val rom: Rom, val from: Slot?, val link: Cable = Cable.None) : Page
    class One(val game: Game) : Page
    class LinkUp(val game: Game, val rom: Rom, val invite: String? = null) : Page
    class Join(val code: String, val note: FarWire.Note) : Page
    class Cheats(val list: CheatList) : Page
    class Bank(val from: Game?, val practice: Boolean = false) : Page
}
/** What a game's linked to, if anything. */
sealed interface Cable { data object None : Cable; class Pair(val game: Game, val rom: Rom) : Cable; class Phone(val session: LinkSession) : Cable }

@Composable
fun Home() {
    var page by remember { mutableStateOf<Page>(Page.Shelf) }
    val act = LocalContext.current as? MainActivity
    var note by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(act?.incoming) {
        val t = act?.incoming ?: return@LaunchedEffect
        act.incoming = null
        val n = FarWire.read(t); val who = n?.name?.ifEmpty { null } ?: "Someone"
        if (n == null) note = "That link isn't one this app knows. Ask them to send a new one."
        else if (n.reply) { val s = LinkSession.inviting; if (s == null) note = "That link is a reply to an invite that's closed. Tap Host online again and send a new one." else if (!s.reply(t)) note = s.trouble }
        else if (page is Page.Play) note = "$who wants to link up. Leave the game you're in, then tap their link again."
        else if (LinkSession.inviting != null) note = "You're hosting at the moment. Cancel that first, then tap their link again."
        else page = Page.Join(t, n)
    }
    note?.let { Note(it) { note = null } }
    when (val p = page) {
        Page.Shelf -> Shelf { page = it }
        Page.Repos -> Repos({ page = Page.Shelf }) { page = Page.Files(it) }
        Page.Link -> WebGamePage { page = Page.Shelf }
        Page.Settings -> SettingsPage { page = Page.Shelf }
        is Page.Files -> RepoFiles(p.repo) { page = Page.Repos }
        is Page.Play -> key(p) { Player(p) { page = Page.One(p.game) } }
        is Page.Cheats -> CheatPages(p.list) { page = Page.One(p.list.game) }
        is Page.Bank -> key(p) { BankPage(p.from, p.practice, { page = if (p.practice) Page.Bank(null) else p.from?.let { Page.One(it) } ?: Page.Shelf }) { page = it } }
        is Page.One -> key(p) { GamePage(p.game, { page = Page.Shelf }) { page = it } }
        is Page.Join -> key(p) { JoinPage(p, { page = Page.Shelf }) { page = it } }
        is Page.LinkUp -> LinkPage(p.game, p.rom, p.invite, { page = Page.One(p.game) }) { page = it }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Titled(title: String, back: (() -> Unit)?, actions: @Composable RowScope.() -> Unit = {}, body: @Composable (PaddingValues) -> Unit) {
    if (back != null) BackHandler(onBack = back)
    Scaffold(
        topBar = {
            TopAppBar(title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) }, actions = actions,
                navigationIcon = { if (back != null) IconButton(back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") } })
        }, content = body)
}

@Composable
fun Note(text: String, close: () -> Unit) = AlertDialog(close, { TextButton(close) { Text("OK") } }, text = { Text(text) })

@Composable
fun Heading(t: String) = Text(t, Modifier.padding(16.dp, 20.dp, 16.dp, 6.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
@Composable
fun Hint(t: String, m: Modifier = Modifier) = Text(t, m.padding(16.dp, 6.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
@Composable
fun Card2(text: String, warn: Boolean) = Surface(Modifier.fillMaxWidth().padding(16.dp, 8.dp), RoundedCornerShape(12.dp), if (warn) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.surfaceContainerHigh) {
    Text(text, Modifier.padding(14.dp), color = if (warn) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSurface, style = MaterialTheme.typography.bodyMedium)
}

/** The repos you've added. Everything copied from them stays on the phone, whatever happens to the repo later. */
@Composable
private fun Repos(back: () -> Unit, open: (SavedRepo) -> Unit) {
    val c = LocalContext.current
    var repos by remember { mutableStateOf(SavedRepo.all(c)) }
    var link by remember { mutableStateOf("") }
    var key by remember { mutableStateOf("") }
    var problem by remember { mutableStateOf<String?>(null) }
    Titled("Repos", back) { inset ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = inset) {
            if (repos.isNotEmpty()) {
                item { Heading("Your repos") }
                items(repos, key = { it.id }) { r ->
                    ListItem({ Text(r.name) }, Modifier.combinedClickableSimple { open(r) }, supportingContent = { Text(r.owner) }, trailingContent = {
                        IconButton({ Keys.write(c, r.id, ""); repos = repos - r; SavedRepo.store(c, repos) }) { Icon(Icons.Default.Close, "Take ${r.name} off this list") }
                    })
                }
                item { Hint("Taking a repo off this list keeps the games you've copied.") }
            }
            item {
                Heading("Add a repo")
                OutlinedTextField(link, { link = it; problem = null }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), label = { Text("Repo link, or owner/name") }, singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri), isError = problem != null, supportingText = problem?.let { { Text(it) } })
                OutlinedTextField(key, { key = it }, Modifier.fillMaxWidth().padding(16.dp, 4.dp), label = { Text("Access key, if it's private") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Password))
                Button({
                    val r = SavedRepo.parse(link)
                    if (r == null) problem = "That doesn't look like a GitHub repo. Try something like github.com/name/games."
                    else if (key.isNotBlank() && !Keys.write(c, r.id, key.trim())) problem = "The key couldn't be stored, so the repo wasn't added."
                    else { if (repos.none { it.id == r.id }) { repos = repos + r; SavedRepo.store(c, repos) }; open(r) }
                }, Modifier.padding(16.dp, 8.dp), enabled = link.isNotBlank()) { Text("Add repo") }
                Hint("For files over 25 MB, attach them to a Release in the repo. The app finds those too.")
                Hint("Games are copied onto this phone, so you can delete the repo afterwards and they'll still play.")
                Hint("For a private repo, make a key on GitHub: Settings, Developer settings, Fine-grained tokens. Choose only that repo, with Contents: Read-only. It's stored encrypted on this phone.")
            }
        }
    }
}
@OptIn(ExperimentalFoundationApi::class)
private fun Modifier.combinedClickableSimple(f: () -> Unit) = combinedClickable(onClick = f)

fun size(b: Long) = if (b >= 1 shl 20) "%.1f MB".format(b / 1048576.0) else "${(b + 1023) / 1024} KB"

@Composable
private fun RepoFiles(repo: SavedRepo, back: () -> Unit) {
    val c = LocalContext.current
    val scope = rememberCoroutineScope()
    var list by remember { mutableStateOf<RepoListing?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var copying by remember { mutableStateOf<String?>(null) }
    var key by remember { mutableStateOf("") }
    var hasKey by remember { mutableStateOf(Keys.read(c, repo.id).isNotEmpty()) }
    var tick by remember { mutableIntStateOf(0) }
    var done by remember { mutableFloatStateOf(0f) }
    val view = androidx.compose.ui.platform.LocalView.current
    // A sleeping phone would cut a big download off
    DisposableEffect(copying != null) { view.keepScreenOn = copying != null; onDispose { view.keepScreenOn = false } }
    fun remote() = GameRepo(repo, Keys.read(c, repo.id))
    fun check() { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true; error = null
        withContext(Dispatchers.IO) { runCatching { remote().list() } }.onSuccess { list = it }.onFailure { list = null; error = if (it is Problem) it.message else "GitHub sent something unexpected. Try again shortly." }
        busy = false
    } }
    fun copy(files: List<RepoFile>) { if (!busy) scope.launch(Dispatchers.Main.immediate) {
        busy = true; error = null
        for (f in files) {
            copying = f.name; done = 0f
            val r = withContext(Dispatchers.IO) { runCatching { Folders.forFile(f.name)!!.replaceWith { t -> remote().download(f, t) { done = it } }; CopyLog.done(c, f) } }
            tick++
            if (r.isFailure) { error = (r.exceptionOrNull() as? Problem)?.message ?: "${f.name} couldn't be saved. Check the phone has free space."; break }
        }
        copying = null; busy = false
    } }
    LaunchedEffect(repo) { check() }
    Titled(repo.name, { if (copying == null) back() }, { IconButton({ check() }, enabled = !busy) { Icon(Icons.Default.Refresh, "Check again") } }) { inset ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = inset) {
            error?.let { item { Card2("$it\n\nGames already copied to this phone aren't affected.", true) } }
            val l = list
            if (l == null && busy) item { Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp); Text("Looking in ${repo.name}…", Modifier.padding(start = 14.dp)) } }
            if (l != null) {
                val states = tick.let { l.files.associateWith { CopyLog.status(c, it) } }
                val waiting = l.files.filter { states[it] != Copied.HERE }
                if (l.isPublic) item { Card2("This repo is public, so anyone can download what's in it. If these are your games, make it private on GitHub and add an access key here.", true) }
                if (l.files.isEmpty()) item { Card2("There are no games in this repo yet. It looks for .gba, .gb, .gbc, .nds and .zip files, here and in its Releases, plus .sav and .cheats.", false) }
                if (waiting.isNotEmpty()) item { Button({ copy(waiting) }, Modifier.fillMaxWidth().padding(16.dp, 10.dp), enabled = !busy) { Text((if (waiting.size == 1) "Copy 1 new file" else "Copy ${waiting.size} new files") + " (${size(waiting.sumOf { it.size })})") } }
                items(l.files, key = { it.path }) { f ->
                    ListItem({ Text(if (Game.isGame(f.name)) Game(f.name).title else f.name) }, supportingContent = { Text(size(f.size)) }, trailingContent = {
                        if (copying == f.name && f.size > 5_000_000) Text("${(done * 100).toInt()}%")
                        else if (copying == f.name) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                        else if (states[f] == Copied.HERE) Icon(Icons.Default.Check, "On this phone", tint = Color(0xFF3FA267))
                        else FilledTonalButton({ copy(listOf(f)) }, enabled = !busy) { Text(if (states[f] == Copied.NEW) "Copy" else "Update") }
                    })
                }
                if (l.truncated) item { Hint("This repo is too big for GitHub to list in full, so some files are missing here.") }
            }
            item {
                Heading("Access key")
                OutlinedTextField(key, { key = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), label = { Text(if (hasKey) "Paste a new key to replace it" else "Access key, if it's private") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Password))
                Row(Modifier.padding(16.dp, 8.dp)) {
                    Button({ if (Keys.write(c, repo.id, key.trim())) { key = ""; hasKey = true; check() } else error = "The key couldn't be stored." }, enabled = key.isNotBlank() && !busy) { Text("Save key") }
                    if (hasKey) TextButton({ Keys.write(c, repo.id, ""); hasKey = false }) { Text("Forget the key") }
                }
            }
        }
    }
}

@Composable
fun Switched(title: String, on: Boolean, help: String = "", set: (Boolean) -> Unit) = ListItem({ Text(title) }, Modifier.toggleableRow(on, set), supportingContent = if (help.isEmpty()) null else ({ Text(help) }), trailingContent = { Switch(on, null) })


@Composable
private fun SettingsPage(back: () -> Unit) {
    val p = Prefs.of(LocalContext.current)
    val web = LocalUriHandler.current
    val c = LocalContext.current
    var note by remember { mutableStateOf<String?>(null) }
    var zip by remember { mutableStateOf<ByteArray?>(null) }
    val out = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { u -> val d = zip; if (u != null && d != null) note = saveTo(c, u, d) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { u ->
        if (u != null) note = try { Vault.restoreAll(c.contentResolver.openInputStream(u)!!.use { it.readBytes() }).let { "Restored saves for $it game${if (it == 1) "" else "s"}. The ones you had are still under each game's Restore button." } } catch (e: Exception) { (e as? Problem)?.message ?: "That file couldn't be read." }
    }
    note?.let { Note(it) { note = null } }
    var sound by remember { mutableStateOf(p.getBoolean("sound", true)) }
    var cheats by remember { mutableStateOf(p.getBoolean("showCheats", false)) }
    var smooth by remember { mutableStateOf(p.getBoolean("smooth", false)) }
    var haptics by remember { mutableStateOf(p.getBoolean("haptics", true)) }
    var strength by remember { mutableFloatStateOf(p.getFloat("strength", 0.6f)) }
    var speed by remember { mutableIntStateOf(p.getInt("speed", 3)) }
    Titled("Settings", back) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                Heading("Saves")
                ListItem({ Text("Back up every save") }, Modifier.combinedClickableSimple { try { zip = Vault.zip(null); out.launch("Game Shelf backup.zip") } catch (e: Problem) { note = e.message } })
                ListItem({ Text("Restore a backup") }, Modifier.combinedClickableSimple { pick.launch(arrayOf("*/*")) })
                Hint("One zip with the bank and every game's save, save states and cheats. It works on the iPhone and Android versions of this app.")
                Heading("Sound")
                Switched("Game sound", sound) { sound = it; p.edit().putBoolean("sound", it).apply() }
                Heading("Screen and buttons")
                Switched("Smooth pixels", smooth) { smooth = it; p.edit().putBoolean("smooth", it).apply() }
                Switched("Vibrate on button press", haptics) { haptics = it; p.edit().putBoolean("haptics", it).apply() }
                ListItem({ Text("Button strength when sideways") }, supportingContent = { Slider(strength, { strength = it }, valueRange = 0.2f..1f, onValueChangeFinished = { p.edit().putFloat("strength", strength).apply() }) })
                Heading("Cheats")
                Switched("Show cheats", cheats) { cheats = it; p.edit().putBoolean("showCheats", it).apply() }
                Hint("Adds Cheats to each game and its menu. While this is off, no cheats run, even ones you've switched on before.")
                Heading("Fast forward speed")
                Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { for (s in listOf(2, 3, 4, 6)) FilterChip(speed == s, { speed = s; p.edit().putInt("speed", s).apply() }, { Text("$s×") }) }
                Heading("About")
                ListItem({ Text("Version") }, trailingContent = { Text(LocalContext.current.let { it.packageManager.getPackageInfo(it.packageName, 0).versionName ?: "" }) })
                TextButton({ web.openUri("https://github.com/mgba-emu/mgba") }, Modifier.padding(horizontal = 4.dp)) { Text("mGBA 0.10.5 by Jeffrey Pfau (MPL 2.0)") }
                TextButton({ web.openUri("https://github.com/melonDS-emu/melonDS") }, Modifier.padding(horizontal = 4.dp)) { Text("melonDS 1.1 by Arisotura and team (GPL 3)") }
                TextButton({ web.openUri("https://github.com/PokeAPI/sprites") }, Modifier.padding(horizontal = 4.dp)) { Text("Pokémon pictures downloaded from PokeAPI") }
                TextButton({ web.openUri("https://github.com/kwsch/PKHeX") }, Modifier.padding(horizontal = 4.dp)) { Text("Pokémon save formats from PKHeX (GPL 3)") }
                TextButton({ web.openUri("https://github.com/elvinea/Elvin-Emulator") }, Modifier.padding(horizontal = 4.dp)) { Text("This app's source code (GPL 3)") }
                TextButton({ web.openUri("https://fonts.google.com/specimen/Chakra+Petch") }, Modifier.padding(horizontal = 4.dp)) { Text("Lettering: Chakra Petch by Cadson Demak (OFL)") }
                TextButton({ web.openUri("https://github.com/libretro/libretro-database") }, Modifier.padding(horizontal = 4.dp)) { Text("Published codes: libretro database") }
                Hint("Uninstalling the app deletes its games and saves.")
            }
        }
    }
}
