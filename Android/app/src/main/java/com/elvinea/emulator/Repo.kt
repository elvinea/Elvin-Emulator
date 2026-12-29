package com.elvinea.emulator

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** A repo you've added in the app. None are built in. */
data class SavedRepo(val owner: String, val name: String) {
    val id get() = "$owner/$name".lowercase()
    companion object {
        /** Reads whatever you'd naturally paste: a link to the repo or any page in it, a clone address, or owner/name. */
        fun parse(text: String): SavedRepo? {
            var t = text.trim()
            val m = Regex("""^(https?://)?([^/@\s]*@)?(www\.)?github\.com/|^(ssh://)?git@github\.com[:/]""", RegexOption.IGNORE_CASE).find(t)
            if (m != null) t = t.drop(m.range.last + 1) else if (t.contains("://") || t.contains("@")) return null
            val p = t.takeWhile { it != '?' && it != '#' }.split("/").filter { it.isNotEmpty() }
            if (p.size < 2) return null
            val n = if (p[1].lowercase().endsWith(".git")) p[1].dropLast(4) else p[1]
            return if (Regex("[A-Za-z0-9-]+").matches(p[0]) && Regex("[A-Za-z0-9._-]+").matches(n) && n != "." && n != "..") SavedRepo(p[0], n) else null
        }
        fun all(c: Context): List<SavedRepo> = (Prefs.of(c).getString("repos", "") ?: "").split("\n").mapNotNull(::parse)
        fun store(c: Context, r: List<SavedRepo>) = Prefs.of(c).edit().putString("repos", r.joinToString("\n") { it.owner + "/" + it.name }).apply()
    }
}

/** [sha] is git's fingerprint for a file in the repo. For a file attached to a Release it's the id and upload time. */
data class RepoFile(val path: String, val size: Long, val sha: String, val asset: Long? = null, val sha256: String? = null) { val name get() = path.substringAfterLast('/') }
class RepoListing(val files: List<RepoFile>, val isPublic: Boolean, val truncated: Boolean)

/** Reads games from a GitHub repo. It never changes anything in the repo. */
class GameRepo(private val repo: SavedRepo, private val token: String, private val api: String = "https://api.github.com") {
    fun list(): RepoListing {
        val info = JSONObject(String(get("")))
        val branch = info.getString("default_branch").split("/").joinToString("/") { URLEncoder.encode(it, "UTF-8").replace("+", "%20") }
        val (files, cut) = parseTree(String(get("/git/trees/$branch?recursive=1", empty = true)))
        val have = files.map { it.name.lowercase() }.toSet()
        val big = parseReleases(String(get("/releases?per_page=100"))).filter { it.name.lowercase() !in have }
        return RepoListing((files + big).sortedBy { it.name.lowercase() }, !info.getBoolean("private"), cut)
    }
    /** Downloads straight into a file, however big, and checks every byte arrived. */
    fun download(f: RepoFile, to: File, progress: (Float) -> Unit = {}) {
        val room = to.absoluteFile.parentFile?.usableSpace ?: Long.MAX_VALUE
        if (room < f.size + 50_000_000) throw Problem("There isn't enough free space on this phone for ${f.name}.")
        val git = MessageDigest.getInstance("SHA-1").apply { update("blob ${f.size}\u0000".toByteArray()) }
        val sha = MessageDigest.getInstance("SHA-256")
        var n = 0L
        val c = if (f.asset != null) open("/releases/assets/${f.asset}", "application/octet-stream") else open("/git/blobs/${f.sha}", "application/vnd.github.raw+json")
        try {
            c.inputStream.use { i -> to.outputStream().use { o ->
                val b = ByteArray(1 shl 18)
                while (true) {
                    val k = i.read(b); if (k < 0) break
                    o.write(b, 0, k); (if (f.asset == null) git else sha).update(b, 0, k)
                    n += k; if (f.size > 0) progress((n.toFloat() / f.size).coerceAtMost(1f))
                }
                o.fd.sync()
            } }
        } catch (e: IOException) {
            throw Problem(if (to.absoluteFile.parentFile!!.usableSpace < 1_000_000) "This phone is full." else "The connection dropped while copying ${f.name}. Try again.")
        } finally { c.disconnect() }
        fun hex(d: ByteArray) = d.joinToString("") { "%02x".format(it) }
        val ok = n == f.size && if (f.asset == null) hex(git.digest()) == f.sha else f.sha256 == null || hex(sha.digest()) == f.sha256
        if (!ok) throw Problem("${f.name} didn't arrive in one piece. Try again.")
    }
    private fun get(path: String, empty: Boolean = false): ByteArray = open(path, "application/vnd.github+json", empty).let { c ->
        try { c.inputStream.use { it.readBytes() } } catch (e: IOException) { throw Problem("Couldn't reach GitHub. Check your connection.") } finally { c.disconnect() }
    }
    private fun open(path: String, accept: String, empty: Boolean = false): HttpURLConnection {
        var url = URL("$api/repos/${repo.owner}/${repo.name}$path")
        val home = url.host
        var code = 0
        lateinit var c: HttpURLConnection
        try {
            for (hop in 0..5) {
                c = url.openConnection() as HttpURLConnection
                c.connectTimeout = 20000; c.readTimeout = 60000; c.useCaches = false; c.instanceFollowRedirects = false
                c.setRequestProperty("Accept", accept)
                c.setRequestProperty("User-Agent", "elvin-emulator")
                // GitHub hands big files over to a storage server. The access key must not go with them.
                if (url.host == home) {
                    c.setRequestProperty("X-GitHub-Api-Version", "2022-11-28")
                    if (token.isNotEmpty()) c.setRequestProperty("Authorization", "Bearer $token")
                }
                code = c.responseCode
                if (code !in listOf(301, 302, 303, 307, 308)) break
                val next = URL(url, c.getHeaderField("Location") ?: break)
                if (next.protocol != "https" && !api.startsWith("http://127")) break
                c.disconnect(); url = next
            }
        } catch (e: IOException) { throw Problem("Couldn't reach GitHub. Check your connection.") }
        if (code == 200) return c
        throw Problem(when {
            code == 409 && empty -> "The repo is empty. Upload your games to it, then try again."
            code == 401 -> "GitHub didn't accept the access key. It may have expired, so make a new one and paste it in."
            code == 429 || (code == 403 && c.getHeaderField("x-ratelimit-remaining") == "0") -> "GitHub is asking the app to slow down. Try again in a little while."
            code == 404 || code == 403 -> if (token.isEmpty()) "This repo can't be found. It may be private or deleted. If it's private, add an access key below." else "This repo can't be found. It may have been deleted or renamed, or your access key doesn't cover it."
            else -> "GitHub answered with error $code. Try again shortly."
        })
    }
    companion object {
        fun parseTree(json: String): Pair<List<RepoFile>, Boolean> {
            val o = JSONObject(json); val t = o.getJSONArray("tree"); val seen = HashSet<String>()
            val files = (0 until t.length()).map { t.getJSONObject(it) }
                .filter { it.getString("type") == "blob" && it.optLong("size") <= 100L * 1024 * 1024 }
                .map { RepoFile(it.getString("path"), it.optLong("size"), it.getString("sha")) }
                .filter { Folders.forFile(it.name) != null && seen.add(it.name.lowercase()) }
                .sortedBy { it.name.lowercase() }
            return files to o.optBoolean("truncated")
        }
        /** Files attached to Releases, which is where games over GitHub's 100 MB limit go. */
        fun parseReleases(json: String): List<RepoFile> {
            val a = JSONArray(json); val seen = HashSet<String>()
            return (0 until a.length()).map { a.getJSONObject(it).getJSONArray("assets") }.flatMap { l -> (0 until l.length()).map(l::getJSONObject) }
                .filter { it.optString("state", "uploaded") == "uploaded" && Folders.forFile(it.getString("name")) != null && seen.add(it.getString("name").lowercase()) }
                .map { RepoFile(it.getString("name"), it.getLong("size"), "release:${it.getLong("id")}:${it.optString("updated_at")}", it.getLong("id"), if (it.isNull("digest")) null else it.optString("digest").takeIf { d -> d.startsWith("sha256:") }?.drop(7)) }
        }
        /** The same fingerprint git uses, so a cut-off or altered download is always caught. */
        fun blobSha(d: ByteArray): String = MessageDigest.getInstance("SHA-1").run { update("blob ${d.size}\u0000".toByteArray()); update(d); digest() }.joinToString("") { "%02x".format(it) }
    }
}

/** Access keys, one per repo, encrypted with a key that never leaves the phone's secure storage. */
object Keys {
    private fun secret(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey("repo-keys", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("repo-keys", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    fun read(c: Context, repo: String): String = try {
        val d = Base64.decode(Prefs.of(c).getString("key:$repo", null) ?: return "", Base64.NO_WRAP)
        val x = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, d, 0, 12)) }
        String(x.doFinal(d, 12, d.size - 12))
    } catch (e: Exception) { "" }
    fun write(c: Context, repo: String, key: String): Boolean = try {
        if (key.isEmpty()) Prefs.of(c).edit().remove("key:$repo").apply() else {
            val x = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, secret()) }
            Prefs.of(c).edit().putString("key:$repo", Base64.encodeToString(x.iv + x.doFinal(key.toByteArray()), Base64.NO_WRAP)).apply()
        }
        true
    } catch (e: Exception) { false }
}

enum class Copied { NEW, CHANGED, HERE }
object CopyLog {
    fun status(c: Context, f: RepoFile): Copied {
        val to = Folders.forFile(f.name) ?: return Copied.HERE
        if (!to.exists()) return Copied.NEW
        val sha = Prefs.of(c).getString("copied:${f.name}", null)
        // Your save and cheats on the phone always win over the repo's.
        return if (!Game.isGame(f.name) || sha == null || sha == f.sha) Copied.HERE else Copied.CHANGED
    }
    fun done(c: Context, f: RepoFile) = Prefs.of(c).edit().putString("copied:${f.name}", f.sha).apply()
}
