package com.elvinea.emulator

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The purple shelf look: colours, lettering and cartridges. */
object Look {
    val ink = Color(0xFF14131F); val lime = Color(0xFFD7FF5E); val soft = Color(0xFFD9D5EA); val warm = Color(0xFFFF9D5C); val gold = Color(0xFFFFD35C)
    fun wall(ds: Boolean) = Color(if (ds) 0xFF0B6674 else 0xFF5636C9)
    fun plank(ds: Boolean) = Color(if (ds) 0xFF0F8293 else 0xFF7A5CEC)
    fun under(ds: Boolean) = Color(if (ds) 0xFF084A55 else 0xFF3A2299)
    private var family: FontFamily? = null
    fun font(c: Context) = family ?: FontFamily(Font("Fonts/ChakraPetch-Medium.ttf", c.assets, FontWeight.Medium), Font("Fonts/ChakraPetch-SemiBold.ttf", c.assets, FontWeight.SemiBold), Font("Fonts/ChakraPetch-Bold.ttf", c.assets, FontWeight.Bold)).also { family = it }
    private var bold: Typeface? = null
    fun typeface(c: Context): Typeface = bold ?: Typeface.createFromAsset(c.assets, "Fonts/ChakraPetch-Bold.ttf").also { bold = it }
    private val bodies = longArrayOf(0xFFFF9D5C, 0xFF8FE08A, 0xFFFFD35C, 0xFF8FD8FF, 0xFFD5D0E6, 0xFFFF8FB8, 0xFFC3B2FF, 0xFF8DF0C4)
    private val signs = listOf("M12 2c1 4 6 6 6 12a6 6 0 0 1-12 0c0-3 2-4 2-7 2 1 3 2 3 4 1-2 2-5 1-9Z", "M4 20C3 9 9 3 21 3c0 12-6 18-15 16l5-7-7 8Z", "M12 2l3 7 7 .6-5.4 4.6 1.7 7.3L12 17.5 5.7 21.5l1.7-7.3L2 9.6 9 9Z",
        "M12 2c5 6 7 9 7 13a7 7 0 0 1-14 0c0-4 2-7 7-13Z", "M20 15A9 9 0 1 1 10 3a7 7 0 0 0 10 12Z", "M14 1 4 14h6l-2 9L20 9h-7Z")
    /** The same number for the same name every time, so a cartridge keeps its colour. */
    private fun pick(g: Game) = g.title.fold(7) { a, ch -> (a * 31 + ch.code) and 0xFFFF }
    fun body(g: Game) = Color(bodies[pick(g) % bodies.size])
    fun sign(g: Game): Path = PathParser().parsePathString(signs[pick(g) / 8 % signs.size]).toPath()
    @Composable fun text(size: Int, weight: FontWeight = FontWeight.Bold, color: Color = Color.White) = TextStyle(color = color, fontSize = size.sp, fontWeight = weight, fontFamily = font(LocalContext.current), lineHeight = (size * 1.15f).sp)
}

@Composable
fun Sign(g: Game, m: Modifier) { val p = remember(g) { Look.sign(g) }; val c = Look.body(g); Canvas(m) { scale(size.width / 24, size.height / 24, androidx.compose.ui.geometry.Offset.Zero) { drawPath(p, c) } } }

/** A game on the shelf: a cartridge with its name and the last thing you saw in it. */
@Composable
fun Cartridge(g: Game, system: String, m: Modifier = Modifier, open: () -> Unit) {
    val ds = system == "NDS"; val body = Look.body(g)
    val picture by produceState<Bitmap?>(null, g) { withContext(Dispatchers.Main) { value = withContext(Dispatchers.IO) { g.auto.picture() } } }
    Box(m.height(164.dp).clip(RoundedCornerShape(if (ds) 10.dp else 18.dp, if (ds) 28.dp else 18.dp)).background(body).clickable(role = Role.Button, onClick = open).semantics(mergeDescendants = true) { contentDescription = g.title }) {
        Box(Modifier.fillMaxWidth().height(3.dp).background(Color.White.copy(alpha = 0.3f)))
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(8.dp).background(Color.Black.copy(alpha = 0.18f)))
        Box(Modifier.align(Alignment.TopCenter).padding(top = 8.dp).size(64.dp, 5.dp).background(Color.Black.copy(alpha = 0.3f), CircleShape))
        Box(Modifier.padding(12.dp, 20.dp, 12.dp, 14.dp).fillMaxSize().clip(RoundedCornerShape(10.dp)).background(Look.ink)) {
            val p = picture
            if (p != null) {
                Image(p.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = 0.9f, filterQuality = FilterQuality.None)
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Look.ink, 0.25f to Look.ink.copy(alpha = 0.85f), 0.55f to Look.ink.copy(alpha = 0f))))
            } else Sign(g, Modifier.align(Alignment.BottomEnd).padding(4.dp).size(74.dp))
            Column(Modifier.fillMaxSize().padding(10.dp), Arrangement.SpaceBetween) {
                Text(g.title, style = Look.text(18), maxLines = 3, overflow = TextOverflow.Ellipsis)
                Text(if (ds) "DS" else system, Modifier.background(Color.White, RoundedCornerShape(6.dp)).padding(7.dp, 1.dp), style = Look.text(13, color = Look.ink))
            }
        }
    }
}

@Composable
fun PlayButton(size: Dp = 76.dp, name: String = "Play", go: () -> Unit) = Box(Modifier.size(size).clip(CircleShape).background(Look.lime).clickable(role = Role.Button, onClickLabel = name, onClick = go).semantics { contentDescription = name }, Alignment.Center) {
    Icon(Icons.Default.PlayArrow, null, Modifier.size(size * 0.66f), tint = Look.ink)
}

@Composable
fun RoundButton(icon: androidx.compose.ui.graphics.vector.ImageVector, name: String, fill: Color = Color.Black.copy(alpha = 0.3f), ink: Color = Color.White, go: () -> Unit) =
    Box(Modifier.size(48.dp).clip(CircleShape).background(fill).clickable(role = Role.Button, onClick = go).semantics { contentDescription = name }, Alignment.Center) { Icon(icon, null, tint = ink) }

@Composable
fun Slab(t: String, m: Modifier = Modifier, fill: Color = Look.ink, ink: Color = Color.White, go: () -> Unit) =
    Box(m.heightIn(min = 52.dp).clip(RoundedCornerShape(14.dp)).background(fill).clickable(role = Role.Button, onClick = go).padding(8.dp, 6.dp), Alignment.Center) { Text(t, style = Look.text(17, color = ink), maxLines = 1) }
