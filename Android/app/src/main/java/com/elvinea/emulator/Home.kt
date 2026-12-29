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
    class Play(val game: Game, val rom: Rom, val resume: Boolean) : Page
    class Cheats(val list: CheatList) : Page
}

@Composable
fun Home() {
    var page by remember { mutableStateOf<Page>(Page.Shelf) }
    when (val p = page) {
        Page.Shelf -> Shelf { page = it }
        Page.Repos -> Repos({ page = Page.Shelf }) { page = Page.Files(it) }
        Page.Link -> WebGamePage { page = Page.Shelf }
        Page.Settings -> SettingsPage { page = Page.Shelf }
        is Page.Files -> RepoFiles(p.repo) { page = Page.Repos }
        is Page.Play -> key(p) { Player(p) { page = Page.Shelf } }
        is Page.Cheats -> CheatPages(p.list) { page = Page.Shelf }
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
private fun Shelf(go: (Page) -> Unit) {
    val c = LocalContext.current
    val scope = rememberCoroutineScope()
    var games by remember { mutableStateOf(Game.all()) }
    var problem by remember { mutableStateOf<String?>(null) }
    var removing by remember { mutableStateOf<Game?>(null) }
    var add by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { u ->
        if (u.isNotEmpty()) scope.launch { busy = true; problem = withContext(Dispatchers.IO) { addFiles(c, u) }; games = Game.all(); busy = false }
    }
    fun load(g: Game, then: (Rom) -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            val r = withContext(Dispatchers.IO) { runCatching { Rom.load(g).also { CheatEngine.start(c) } } }
            busy = false
            r.onSuccess(then).onFailure { problem = if (it is Problem) it.message else "This game couldn't be opened." }
        }
    }
    fun play(g: Game, resume: Boolean = true) = load(g) { go(Page.Play(g, it, resume)) }

    Titled("Games", null, {
        IconButton({ go(Page.Settings) }) { Icon(Icons.Default.Settings, "Settings") }
        Box {
            IconButton({ add = true }) { Icon(Icons.Default.Add, "Add games") }
            DropdownMenu(add, { add = false }) {
                DropdownMenuItem({ Text("Copy from a repo") }, { add = false; go(Page.Repos) })
                DropdownMenuItem({ Text("Download from a link") }, { add = false; go(Page.Link) })
                DropdownMenuItem({ Text("Add from this phone") }, { add = false; pick.launch(arrayOf("*/*")) })
            }
        }
    }) { inset ->
        if (games.isEmpty()) Column(Modifier.fillMaxSize().padding(inset).padding(32.dp), Arrangement.Center, Alignment.CenterHorizontally) {
            Text("No games yet", style = MaterialTheme.typography.headlineSmall)
            Text("Copy them from a GitHub repo, download one from a link, or pick files already on this phone.", Modifier.padding(vertical = 14.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Button({ go(Page.Repos) }) { Text("Copy from a repo") }
            TextButton({ go(Page.Link) }) { Text("Download from a link") }
            TextButton({ pick.launch(arrayOf("*/*")) }) { Text("Add from this phone") }
        } else LazyVerticalGrid(GridCells.Adaptive(152.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, inset.calculateTopPadding() + 8.dp, 16.dp, inset.calculateBottomPadding() + 16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(games, key = { it.file }) { g -> Tile(g, { play(g) }, { play(g, false) }, { load(g) { go(Page.Cheats(CheatList(g, it))) } }, { removing = g }) }
        }
    }
    problem?.let { Note(it) { problem = null } }
    removing?.let { g ->
        AlertDialog({ removing = null }, { TextButton({ g.path.delete(); games = Game.all(); removing = null }) { Text("Remove") } }, dismissButton = { TextButton({ removing = null }) { Text("Cancel") } },
            title = { Text("Remove ${g.title}?") }, text = { Text("Your save and cheats stay on the phone.") })
    }
}

@Composable
fun Note(text: String, close: () -> Unit) = AlertDialog(close, { TextButton(close) { Text("OK") } }, text = { Text(text) })

/** A game on the shelf: the last thing you saw in it, or its name on a coloured card. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Tile(g: Game, play: () -> Unit, fresh: () -> Unit, cheats: () -> Unit, remove: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val picture by produceState<Bitmap?>(null, g) { value = withContext(Dispatchers.IO) { g.auto.picture() } }
    Column(Modifier.combinedClickable(onClickLabel = "Play", onLongClickLabel = "More", onLongClick = { menu = true }, onClick = play)) {
        Box(Modifier.fillMaxWidth().aspectRatio(1.5f).clip(RoundedCornerShape(12.dp)), Alignment.Center) {
            val p = picture
            if (p != null) Image(p.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, filterQuality = FilterQuality.None)
            else {
                val hue = (g.title.fold(7) { a, ch -> (a * 31 + ch.code) and 0xFFFF } % 360).toFloat()
                Box(Modifier.fillMaxSize().background(Color.hsv(hue, 0.45f, 0.42f)).padding(10.dp), Alignment.Center) {
                    Text(g.title, color = Color.White, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(g.title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, minLines = 2, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Box {
                IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "More for ${g.title}") }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Play") }, { menu = false; play() })
                    if (g.auto.exists) DropdownMenuItem({ Text("Start from title screen") }, { menu = false; fresh() })
                    DropdownMenuItem({ Text("Cheats") }, { menu = false; cheats() })
                    DropdownMenuItem({ Text("Remove") }, { menu = false; remove() })
                }
            }
        }
    }
}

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
    fun check() { if (!busy) scope.launch {
        busy = true; error = null
        withContext(Dispatchers.IO) { runCatching { remote().list() } }.onSuccess { list = it }.onFailure { list = null; error = if (it is Problem) it.message else "GitHub sent something unexpected. Try again shortly." }
        busy = false
    } }
    fun copy(files: List<RepoFile>) { if (!busy) scope.launch {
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
    var sound by remember { mutableStateOf(p.getBoolean("sound", true)) }
    var smooth by remember { mutableStateOf(p.getBoolean("smooth", false)) }
    var haptics by remember { mutableStateOf(p.getBoolean("haptics", true)) }
    var strength by remember { mutableFloatStateOf(p.getFloat("strength", 0.6f)) }
    var speed by remember { mutableIntStateOf(p.getInt("speed", 3)) }
    Titled("Settings", back) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                Heading("Sound")
                Switched("Game sound", sound) { sound = it; p.edit().putBoolean("sound", it).apply() }
                Heading("Screen and buttons")
                Switched("Smooth pixels", smooth) { smooth = it; p.edit().putBoolean("smooth", it).apply() }
                Switched("Vibrate on button press", haptics) { haptics = it; p.edit().putBoolean("haptics", it).apply() }
                ListItem({ Text("Button strength when sideways") }, supportingContent = { Slider(strength, { strength = it }, valueRange = 0.2f..1f, onValueChangeFinished = { p.edit().putFloat("strength", strength).apply() }) })
                Heading("Fast forward speed")
                Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) { for (s in listOf(2, 3, 4, 6)) FilterChip(speed == s, { speed = s; p.edit().putInt("speed", s).apply() }, { Text("$s×") }) }
                Heading("About")
                ListItem({ Text("Version") }, trailingContent = { Text(LocalContext.current.let { it.packageManager.getPackageInfo(it.packageName, 0).versionName ?: "" }) })
                TextButton({ web.openUri("https://github.com/mgba-emu/mgba") }, Modifier.padding(horizontal = 4.dp)) { Text("mGBA 0.10.5 by Jeffrey Pfau (MPL 2.0)") }
                TextButton({ web.openUri("https://github.com/melonDS-emu/melonDS") }, Modifier.padding(horizontal = 4.dp)) { Text("melonDS 1.1 by Arisotura and team (GPL 3)") }
                TextButton({ web.openUri("https://github.com/elvinea/Elvin-Emulator") }, Modifier.padding(horizontal = 4.dp)) { Text("This app's source code (GPL 3)") }
                TextButton({ web.openUri("https://github.com/libretro/libretro-database") }, Modifier.padding(horizontal = 4.dp)) { Text("Published codes: libretro database") }
                Hint("Uninstalling the app deletes its games and saves.")
            }
        }
    }
}
