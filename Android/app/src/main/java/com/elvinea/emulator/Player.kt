package com.elvinea.emulator

import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import java.text.DateFormat
import java.util.Date

fun Modifier.toggleableRow(on: Boolean, set: (Boolean) -> Unit) = toggleable(on, role = Role.Switch, onValueChange = set)

@Composable
fun Player(p: Page.Play, leave: () -> Unit) {
    val c = LocalContext.current
    val act = c as MainActivity
    val prefs = Prefs.of(c)
    val speed = prefs.getInt("speed", 3)
    val cheats = remember { CheatList(p.game, p.rom) }
    val allowed = remember { Prefs.of(c).getBoolean("showCheats", false) }
    val sound = prefs.getBoolean("sound", true)
    val session = (p.link as? Cable.Phone)?.session
    val linked = p.link !is Cable.None
    val emu = remember {
        when (val l = p.link) {
            is Cable.None -> Emulator.open(p.game, p.rom, if (allowed) cheats.text else "", sound)
            is Cable.Pair -> { Vault.keep(p.game); Vault.keep(l.game); Emulator.open(p.game, p.rom, l.game, l.rom, sound) }
            is Cable.Phone -> { if (p.rom.isDs) Vault.keep(p.game); l.session.box?.let { Emulator.open(c, p.game, p.rom, it, sound) } }
        }?.also { if ((!linked || p.rom.isDs) && p.from?.exists == true) it.load(p.from) }
    }
    if (emu == null) { Note("This game won't start. Try copying it again.") { session?.finish(null); leave() }; return }
    var over by remember { mutableStateOf<String?>(null) }
    var waiting by remember { mutableStateOf(false) }
    val friend = remember { session?.box?.peer(0) ?: "" }
    var menu by remember { mutableStateOf(false) }
    var cheating by remember { mutableStateOf(false) }
    var fast by remember { mutableStateOf(false) }
    val held = remember { intArrayOf(0, 0) }
    var front by remember { mutableStateOf(true) }
    val view = remember {
        PadView(c).apply {
            gba = p.rom.system == "GBA"
            smooth = prefs.getBoolean("smooth", false); haptics = prefs.getBoolean("haptics", true); strength = prefs.getFloat("strength", 0.6f)
            onKeys = { held[0] = it; emu.keys(held[0] or held[1]) }
            onMenu = { menu = true }
            onFast = { fast = it }
            onWake = { act.padSeen = false }
            fourWay = p.rom.fourWay; noFast = linked
            if (emu.isDs) ds = prefs.getInt("dsScreens", 0)
            if (p.link is Cable.Pair) {
                ds = 0; pair = if (gba) 2f / 3 else 0.9f
                onPick = { release(); chosen = it; emu.chosen = it }
                onSwap = { onPick?.invoke(1 - chosen) }
            } else onSwap = { ds = (ds + 1) % 3; prefs.edit().putInt("dsScreens", ds).apply() }
            onStylus = emu::touch
            setOnApplyWindowInsetsListener { _, w ->
                // Only the camera cut-out counts. The bars come and go, and the buttons must not move under your thumbs when they do.
                val i = WindowInsetsCompat.toWindowInsetsCompat(w).getInsets(WindowInsetsCompat.Type.displayCutout())
                insets(i.left, i.top, i.right, i.bottom)
                w
            }
        }
    }
    fun quit() { emu.pause(); if (!linked || p.rom.isDs) emu.save(p.game.auto); emu.close(); session?.finish(null); leave() }

    LaunchedEffect(fast) { if (linked) { fast = false; view.fastOn = false; return@LaunchedEffect }; emu.speed = if (fast) speed else 1; view.fastOn = fast }
    LaunchedEffect(act.padSeen) { view.showPad = !act.padSeen }
    LaunchedEffect(menu, front) { if (menu || !front) { emu.pause(); view.release(); act.padReset() } else emu.play() }

    val owner = LocalLifecycleOwner.current
    DisposableEffect(Unit) {
        emu.onFrame = view::show
        if (!linked && allowed) cheats.changed = emu::cheats
        emu.onLinkEnd = { why -> view.post { menu = false; over = LinkSession.why(why, friend) } }
        emu.onWaiting = { on -> view.post { waiting = on } }
        act.padListener = object : PadListener {
            override val isDs = emu.isDs
            override val fourWay = p.rom.fourWay
            override fun keys(k: Int) { held[1] = if (menu) 0 else k; emu.keys(held[0] or held[1]) }
            override fun menu() { menu = !menu }
            override fun fast(on: Boolean) { fast = on }
        }
        act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val watch = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_RESUME) front = true
            // Pause at once and keep a snapshot, in case Android closes the app while it's away.
            if (e == Lifecycle.Event.ON_PAUSE) { front = false; emu.pause() }
            if (e == Lifecycle.Event.ON_STOP && (!linked || p.rom.isDs)) emu.save(p.game.auto)
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            act.padListener = null; act.padSeen = false; act.padReset()
            act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            emu.onFrame = null; emu.onLinkEnd = null; emu.onWaiting = null
            emu.close()
            session?.finish(null)
        }
    }
    DisposableEffect(menu) {
        val bars = WindowCompat.getInsetsController(act.window, act.window.decorView)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (menu) bars.show(WindowInsetsCompat.Type.systemBars()) else bars.hide(WindowInsetsCompat.Type.systemBars())
        onDispose { bars.show(WindowInsetsCompat.Type.systemBars()) }
    }

    BackHandler(!menu) { menu = true }
    AndroidView({ view }, Modifier.fillMaxSize().testTag("pad"))
    if (waiting && !menu) Box(Modifier.fillMaxSize().padding(bottom = 200.dp), Alignment.Center) { Text("Waiting for ${friend.ifEmpty { "the other phone" }}…", Modifier.background(Look.ink.copy(alpha = 0.9f), RoundedCornerShape(24.dp)).padding(18.dp, 12.dp), style = Look.text(17)) }
    over?.let { Note("$it " + if (p.rom.isDs) "Your game carries on." else "Anything you saved in the game is safe.") { over = null; if (!p.rom.isDs) quit() } }
    if (menu) {
        if (linked) LinkMenu(p, { menu = false }, ::quit)
        else if (cheating) CheatPages(cheats) { cheating = false }
        else GameMenu(p.game, emu, cheats, fast, speed, { fast = it }, { cheating = true }, { menu = false }, ::quit)
    }
}

/** The menu while two games are linked. States, cheats and fast forward would put the two out of step. */
@Composable
private fun LinkMenu(p: Page.Play, close: () -> Unit, quit: () -> Unit) {
    var sure by remember { mutableStateOf(false) }
    Titled(p.game.title, close) { inset ->
        Column(Modifier.fillMaxSize().padding(inset)) {
            Button(close, Modifier.fillMaxWidth().padding(16.dp, 8.dp)) { Text("Keep playing") }
            Hint(if (p.link is Cable.Pair) "Tap a picture, or the button at the top middle, to pick which game the buttons work." else "The other phone waits while this menu is open.")
            ListItem({ Text("Unplug and go back") }, Modifier.clickable { sure = true })
            Hint("Finish any trade first, and save inside the game if you want to keep what you've done. Save states, cheats and fast forward are off while you're linked.")
        }
    }
    if (sure) AlertDialog({ sure = false }, { TextButton({ sure = false; quit() }) { Text("Unplug") } }, dismissButton = { TextButton({ sure = false }) { Text("Cancel") } }, text = { Text("Stop linking?") })
}

@Composable
private fun GameMenu(game: Game, emu: Emulator, cheats: CheatList, fast: Boolean, speed: Int, setFast: (Boolean) -> Unit, openCheats: () -> Unit, close: () -> Unit, quit: () -> Unit) {
    var tick by remember { mutableIntStateOf(0) }
    var note by remember { mutableStateOf<String?>(null) }
    var over by remember { mutableStateOf<Slot?>(null) }
    var restart by remember { mutableStateOf(false) }
    fun save(s: Slot) { note = if (emu.save(s)) "Saved to slot ${s.name}." else "That didn't save. Check the phone has free space."; tick++ }
    Titled(game.title, close) { inset ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = inset) {
            item {
                Button(close, Modifier.fillMaxWidth().padding(16.dp, 8.dp)) { Text("Keep playing") }
                if (Prefs.of(LocalContext.current).getBoolean("showCheats", false)) ListItem({ Text("Cheats") }, Modifier.clickable(onClick = openCheats), trailingContent = { if (cheats.onCount > 0) Text("${cheats.onCount} on") })
                Switched("Fast forward $speed×", fast, set = setFast)
                if (emu.isDs) {
                    ListItem({ Text("Blow into the microphone") }, Modifier.clickable { emu.blow(); close() })
                    ListItem({ Text("Close and open the DS") }, Modifier.clickable { emu.shutLid(); close() })
                    emu.measured?.let { Hint(if (it >= 97) "Running at full speed." else "Running at $it% speed.") }
                }
                Heading("Save states")
                Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(16.dp)) {
                    for (pair in listOf("1" to "2", "3" to "4")) Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        for (n in listOf(pair.first, pair.second)) key(n, tick) {
                            SlotCard(game.slot(n), Modifier.weight(1f), { if (it.exists) over = it else save(it) }, { if (emu.load(it)) close() else note = "That save state couldn't be opened." })
                        }
                    }
                }
                Hint(note ?: "These are snapshots of this exact moment. Saving inside the game works as normal too.")
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
                ListItem({ Text("Restart game") }, Modifier.clickable { restart = true })
                ListItem({ Text("Leave game") }, Modifier.clickable(onClick = quit))
            }
        }
    }
    over?.let { s -> AlertDialog({ over = null }, { TextButton({ over = null; save(s) }) { Text("Replace") } }, dismissButton = { TextButton({ over = null }) { Text("Cancel") } }, text = { Text("Replace this save state?") }) }
    if (restart) AlertDialog({ restart = false }, { TextButton({ emu.reset(); restart = false; close() }) { Text("Restart") } }, dismissButton = { TextButton({ restart = false }) { Text("Cancel") } }, title = { Text("Restart the game?") }, text = { Text("Anything you haven't saved will be lost.") })
}

@Composable
private fun SlotCard(s: Slot, m: Modifier, save: (Slot) -> Unit, load: (Slot) -> Unit) = Column(m, horizontalAlignment = Alignment.CenterHorizontally) {
    val picture = remember { s.picture() }
    Box(Modifier.fillMaxWidth().aspectRatio(1.5f).clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.surfaceVariant), Alignment.Center) {
        if (picture != null) Image(picture.asImageBitmap(), null, Modifier.fillMaxSize(), filterQuality = FilterQuality.None) else Text("Empty", color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Text(if (s.exists) DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(s.time)) else "Slot ${s.name}", Modifier.padding(top = 6.dp), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val pad = PaddingValues(4.dp)
        FilledTonalButton({ save(s) }, Modifier.weight(1f).testTag("save-${s.name}"), contentPadding = pad) { Text("Save") }
        FilledTonalButton({ load(s) }, Modifier.weight(1f).testTag("load-${s.name}"), enabled = s.exists, contentPadding = pad) { Text("Load") }
    }
}
