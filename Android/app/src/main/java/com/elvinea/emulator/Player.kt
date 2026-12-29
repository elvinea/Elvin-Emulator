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
    val emu = remember { Emulator.open(p.game, p.rom, cheats.text, prefs.getBoolean("sound", true))?.also { if (p.resume && p.game.auto.exists) it.load(p.game.auto) } }
    if (emu == null) { Note("This game won't start. Try copying it again.", leave); return }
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
            if (emu.isDs) ds = prefs.getInt("dsScreens", 0)
            onSwap = { ds = (ds + 1) % 3; prefs.edit().putInt("dsScreens", ds).apply() }
            onStylus = emu::touch
            setOnApplyWindowInsetsListener { _, w ->
                // Only the camera cut-out counts. The bars come and go, and the buttons must not move under your thumbs when they do.
                val i = WindowInsetsCompat.toWindowInsetsCompat(w).getInsets(WindowInsetsCompat.Type.displayCutout())
                insets(i.left, i.top, i.right, i.bottom)
                w
            }
        }
    }
    fun quit() { emu.pause(); emu.save(p.game.auto); emu.close(); leave() }

    LaunchedEffect(fast) { emu.speed = if (fast) speed else 1; view.fastOn = fast }
    LaunchedEffect(act.padSeen) { view.showPad = !act.padSeen }
    LaunchedEffect(menu, front) { if (menu || !front) { emu.pause(); view.release(); act.padReset() } else emu.play() }

    val owner = LocalLifecycleOwner.current
    DisposableEffect(Unit) {
        emu.onFrame = view::show
        cheats.changed = emu::cheats
        act.padListener = object : PadListener {
            override val isDs = emu.isDs
            override fun keys(k: Int) { held[1] = if (menu) 0 else k; emu.keys(held[0] or held[1]) }
            override fun menu() { menu = !menu }
            override fun fast(on: Boolean) { fast = on }
        }
        act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val watch = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_RESUME) front = true
            // Pause at once and keep a snapshot, in case Android closes the app while it's away.
            if (e == Lifecycle.Event.ON_PAUSE) { front = false; emu.pause() }
            if (e == Lifecycle.Event.ON_STOP) emu.save(p.game.auto)
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            act.padListener = null; act.padSeen = false; act.padReset()
            act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            emu.onFrame = null
            emu.close()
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
    if (menu) {
        if (cheating) CheatPages(cheats) { cheating = false }
        else GameMenu(p.game, emu, cheats, fast, speed, { fast = it }, { cheating = true }, { menu = false }, ::quit)
    }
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
                ListItem({ Text("Cheats") }, Modifier.clickable(onClick = openCheats), trailingContent = { if (cheats.onCount > 0) Text("${cheats.onCount} on") })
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
                ListItem({ Text("Back to games") }, Modifier.clickable(onClick = quit))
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
