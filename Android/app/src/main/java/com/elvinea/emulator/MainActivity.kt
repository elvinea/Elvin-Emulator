package com.elvinea.emulator

import android.content.Context
import android.content.SharedPreferences
import android.os.Bundle
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object Prefs {
    fun of(c: Context): SharedPreferences = c.applicationContext.getSharedPreferences("emulator", Context.MODE_PRIVATE)
}

/** Buttons from a Bluetooth or USB controller, whichever screen is showing. */
interface PadListener { val isDs: Boolean; val fourWay: Boolean; fun keys(k: Int); fun menu(); fun fast(on: Boolean) }

class MainActivity : ComponentActivity() {
    var padListener: PadListener? = null
    var padSeen by mutableStateOf(false)
    /** A link that opened the app, until something's done about it. */
    var incoming by mutableStateOf<String?>(null)
    private var buttons = 0
    private var stick = 0

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT).let { enableEdgeToEdge(it, it) }
        Folders.make(this)
        if (intent.getBooleanExtra("demo", false)) Demo.seed(this)
        if (b == null) take(intent)
        setContent { AppTheme { Surface { Home() } } }
    }

    override fun onNewIntent(i: android.content.Intent) { super.onNewIntent(i); take(i) }
    private fun take(i: android.content.Intent?) { i?.data?.let { if (it.scheme == "gameshelf") incoming = it.toString() } }

    private fun fromPad(e: android.view.InputEvent) = e.source and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD || e.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK
    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        val l = padListener
        if (l == null || !(fromPad(e) || e.source and InputDevice.SOURCE_DPAD == InputDevice.SOURCE_DPAD && e.keyCode in KeyEvent.KEYCODE_DPAD_UP..KeyEvent.KEYCODE_DPAD_RIGHT)) return super.dispatchKeyEvent(e)
        val down = e.action == KeyEvent.ACTION_DOWN
        val m = when (e.keyCode) {
            KeyEvent.KEYCODE_BUTTON_A -> Key.A.mask
            KeyEvent.KEYCODE_BUTTON_B -> Key.B.mask
            KeyEvent.KEYCODE_BUTTON_X -> if (l.isDs) Key.X.mask else Key.B.mask
            KeyEvent.KEYCODE_BUTTON_Y -> if (l.isDs) Key.Y.mask else Key.START.mask
            KeyEvent.KEYCODE_BUTTON_L2 -> Key.START.mask
            KeyEvent.KEYCODE_BUTTON_L1 -> Key.L.mask
            KeyEvent.KEYCODE_BUTTON_R1 -> Key.R.mask
            KeyEvent.KEYCODE_BUTTON_SELECT -> Key.SELECT.mask
            KeyEvent.KEYCODE_DPAD_UP -> UP
            KeyEvent.KEYCODE_DPAD_DOWN -> DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> LEFT
            KeyEvent.KEYCODE_DPAD_RIGHT -> RIGHT
            KeyEvent.KEYCODE_BUTTON_START -> { if (down && e.repeatCount == 0) l.menu(); return true }
            KeyEvent.KEYCODE_BUTTON_R2 -> { if (e.repeatCount == 0) l.fast(down); return true }
            else -> return super.dispatchKeyEvent(e)
        }
        padSeen = true
        buttons = if (down) buttons or m else buttons and m.inv()
        l.keys(buttons or stick)
        return true
    }
    override fun dispatchGenericMotionEvent(e: MotionEvent): Boolean {
        val l = padListener
        if (l == null || !fromPad(e) || e.action != MotionEvent.ACTION_MOVE) return super.dispatchGenericMotionEvent(e)
        // The stick gets the same treatment as a thumb on the screen, so leaning a little doesn't count as a diagonal
        val x = e.getAxisValue(MotionEvent.AXIS_X); val y = e.getAxisValue(MotionEvent.AXIS_Y)
        val hx = e.getAxisValue(MotionEvent.AXIS_HAT_X); val hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y)
        val s = if (kotlin.math.hypot(x, y) > 0.45f) PadLayout.direction(x, y, l.fourWay, stick)
            else (if (hx > 0.45f) RIGHT else if (hx < -0.45f) LEFT else 0) or (if (hy > 0.45f) DOWN else if (hy < -0.45f) UP else 0)
        if (s != stick) { stick = s; padSeen = true; l.keys(buttons or stick) }
        return true
    }
    fun padReset() { buttons = 0; stick = 0 }
}

@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val c = androidx.compose.ui.platform.LocalContext.current
    val colors = darkColorScheme(
        primary = Look.lime, onPrimary = Look.ink, primaryContainer = Look.lime, onPrimaryContainer = Look.ink, secondaryContainer = Color(0xFF3A2299), onSecondaryContainer = Color.White, secondary = Look.warm, tertiary = Look.gold,
        background = Look.ink, surface = Look.ink, surfaceVariant = Color(0xFF2B2840), surfaceContainer = Color(0xFF1E1C2D), surfaceContainerHigh = Color(0xFF262338), surfaceContainerHighest = Color(0xFF322E48), surfaceContainerLow = Color(0xFF1A1828), onSurface = Color(0xFFF1EFFA), onSurfaceVariant = Look.soft, onBackground = Color(0xFFF1EFFA),
    )
    val f = Look.font(c); val t = androidx.compose.material3.Typography()
    val type = t.copy(headlineSmall = t.headlineSmall.copy(fontFamily = f, fontWeight = FontWeight.Bold), titleLarge = t.titleLarge.copy(fontFamily = f, fontWeight = FontWeight.Bold), titleSmall = t.titleSmall.copy(fontFamily = f, fontWeight = FontWeight.Bold), labelLarge = t.labelLarge.copy(fontFamily = f, fontWeight = FontWeight.Bold, fontSize = 16.sp))
    MaterialTheme(colorScheme = colors, typography = type, content = content)
}

/** Fills the app with the built-in test program, for the automated checks only. */
object Demo {
    fun seed(c: Context) {
        Sprites.demo = true
        Prefs.of(c).edit().putBoolean("shelfDS", false).putString("linkName", "James").putBoolean("showCheats", true).apply()
        listOf(Folders.games, Folders.saves, Folders.cheats, Folders.states, PokeBank.folder).forEach { it.deleteRecursively(); it.mkdirs() }
        val rom = c.assets.open("testrom.gba").use { it.readBytes() }
        for ((name, code) in listOf("Button Test" to "TEST", "Kanto Demo" to "BPRE", "Hyrule Demo" to "BZME", "Mushroom Demo" to "AA2E")) {
            code.toByteArray().copyInto(rom, 0xAC)
            Folders.games.resolve("$name.gba").writeBytes(rom)
        }
        c.assets.open("practice-e.sav").use { Folders.saves.resolve("Mushroom Demo.sav").writeBytes(it.readBytes()) }
        val ds = c.assets.open("testrom.nds").use { it.readBytes() }
        "CPUE".toByteArray().copyInto(ds, 0x0C)
        Folders.games.resolve("Sinnoh Demo.nds").writeBytes(ds)
    }
}
