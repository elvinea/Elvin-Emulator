package com.elvinea.emulator

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/** Pictures of Pokémon. None come with the app: each is downloaded from PokeAPI's public collection the first time it's on screen, then kept on the phone. */
object Sprites {
    private const val BASE = "https://raw.githubusercontent.com/PokeAPI/sprites/98a4cf94388cbe17071e060640be8a217a1c7a93/sprites/pokemon/versions/generation-v/black-white/"
    private val memory = LruCache<String, ImageBitmap>(700)
    private val line = Semaphore(6)
    /** If the site says no or there's no connection, leave it alone for a bit. */
    @Volatile private var restUntil = 0L
    /** The demo never downloads any, so its screenshots don't have any in. */
    @Volatile var demo = false

    fun ready(n: Int, shiny: Boolean): ImageBitmap? = memory.get(name(n, shiny))
    private fun name(n: Int, shiny: Boolean) = (if (shiny) "shiny/" else "") + "$n.png"
    suspend fun get(c: Context, n: Int, shiny: Boolean = false): ImageBitmap? {
        if (n !in 1..649) return null
        val name = name(n, shiny); memory.get(name)?.let { return it }
        if (demo) return disc(n).asImageBitmap().also { memory.put(name, it) }
        return withContext(Dispatchers.IO) {
            val f = File(File(c.cacheDir, "sprites"), name.replace('/', '-'))
            fun read(d: ByteArray) = BitmapFactory.decodeByteArray(d, 0, d.size)?.asImageBitmap()?.also { memory.put(name, it) }
            if (f.exists()) runCatching { read(f.readBytes()) }.getOrNull()?.let { return@withContext it }
            line.withPermit {
                if (System.currentTimeMillis() < restUntil) return@withPermit null
                try {
                    val h = URL(BASE + name).openConnection() as HttpURLConnection; h.connectTimeout = 15000; h.readTimeout = 20000
                    try {
                        val d = if (h.responseCode == 200) h.inputStream.use { it.upTo(1 shl 18) } else null
                        val i = d?.let(::read)
                        if (i == null) restUntil = System.currentTimeMillis() + 60000 else runCatching { f.parentFile!!.mkdirs(); f.writeSafely(d!!) }
                        i
                    } finally { h.disconnect() }
                } catch (e: java.io.IOException) { restUntil = System.currentTimeMillis() + 20000; null }
            }
        }
    }
    private fun disc(n: Int) = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888).also { Canvas(it).drawCircle(48f, 48f, 32f, Paint().apply { isAntiAlias = true; color = android.graphics.Color.HSVToColor(floatArrayOf(n * 37 % 360f, 0.6f, 0.75f)) }) }
}

@Composable
fun Picture(species: Int, m: Modifier = Modifier, shiny: Boolean = false, tint: ColorFilter? = null, alpha: Float = 1f) {
    val c = LocalContext.current
    var i by remember(species, shiny) { mutableStateOf(Sprites.ready(species, shiny)) }
    LaunchedEffect(species, shiny) { if (i == null) i = Sprites.get(c, species, shiny) }
    Box(m) { i?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit, alpha = alpha, colorFilter = tint, filterQuality = FilterQuality.None) } }
}
