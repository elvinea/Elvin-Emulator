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
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color

object Prefs {
    fun of(c: Context): SharedPreferences = c.applicationContext.getSharedPreferences("emulator", Context.MODE_PRIVATE)
}

/** Buttons from a Bluetooth or USB controller, whichever screen is showing. */
interface PadListener { val isDs: Boolean; fun keys(k: Int); fun menu(); fun fast(on: Boolean) }

class MainActivity : ComponentActivity() {
    var padListener: PadListener? = null
    var padSeen by mutableStateOf(false)
    private var buttons = 0
    private var stick = 0

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        enableEdgeToEdge(navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT))
        Folders.make(this)
        if (intent.getBooleanExtra("demo", false)) Demo.seed(this)
        setContent { AppTheme { Surface { Home() } } }
    }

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
        val x = e.getAxisValue(MotionEvent.AXIS_X).let { if (kotlin.math.abs(it) > 0.45f) it else e.getAxisValue(MotionEvent.AXIS_HAT_X) }
        val y = e.getAxisValue(MotionEvent.AXIS_Y).let { if (kotlin.math.abs(it) > 0.45f) it else e.getAxisValue(MotionEvent.AXIS_HAT_Y) }
        val s = (if (x > 0.45f) RIGHT else if (x < -0.45f) LEFT else 0) or (if (y > 0.45f) DOWN else if (y < -0.45f) UP else 0)
        if (s != stick) { stick = s; padSeen = true; l.keys(buttons or stick) }
        return true
    }
    fun padReset() { buttons = 0; stick = 0 }
}

@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val accent = Color(0xFFD7493F)
    val colors = if (isSystemInDarkTheme()) darkColorScheme(
        primary = Color(0xFFFF8A7E), onPrimary = Color(0xFF3B0905), primaryContainer = accent, onPrimaryContainer = Color.White, secondaryContainer = Color(0xFF3A3F4E), onSecondaryContainer = Color(0xFFE6E8EF),
        background = Color(0xFF15171E), surface = Color(0xFF15171E), surfaceVariant = Color(0xFF2A2E3A), surfaceContainer = Color(0xFF1F222B), surfaceContainerHigh = Color(0xFF262A35), surfaceContainerLow = Color(0xFF1B1E26), onSurface = Color(0xFFECEDF2), onSurfaceVariant = Color(0xFFB4B8C5),
    ) else lightColorScheme(
        primary = Color(0xFFB5352C), onPrimary = Color.White, primaryContainer = accent, onPrimaryContainer = Color.White, secondaryContainer = Color(0xFFE3E5EC), onSecondaryContainer = Color(0xFF23262F),
        background = Color(0xFFF6F6F9), surface = Color(0xFFF6F6F9), surfaceVariant = Color(0xFFE5E7EE), surfaceContainer = Color(0xFFEDEEF3), surfaceContainerHigh = Color(0xFFE7E8EF), surfaceContainerLow = Color(0xFFF1F2F6), onSurface = Color(0xFF1B1D25), onSurfaceVariant = Color(0xFF565B69),
    )
    MaterialTheme(colorScheme = colors, content = content)
}

/** Fills the app with the built-in test program, for the automated checks only. */
object Demo {
    fun seed(c: Context) {
        listOf(Folders.games, Folders.saves, Folders.cheats, Folders.states).forEach { it.deleteRecursively(); it.mkdirs() }
        val rom = c.assets.open("testrom.gba").use { it.readBytes() }
        for ((name, code) in listOf("Button Test" to "TEST", "Kanto Demo" to "BPRE", "Hyrule Demo" to "BZME", "Mushroom Demo" to "AA2E")) {
            code.toByteArray().copyInto(rom, 0xAC)
            Folders.games.resolve("$name.gba").writeBytes(rom)
        }
        val ds = c.assets.open("testrom.nds").use { it.readBytes() }
        "CPUE".toByteArray().copyInto(ds, 0x0C)
        Folders.games.resolve("Sinnoh Demo.nds").writeBytes(ds)
    }
}
