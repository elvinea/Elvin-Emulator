package com.elvinea.emulator

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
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

data class RepoFile(val path: String, val size: Long, val sha: String) { val name get() = path.substringAfterLast('/') }
class RepoListing(val files: List<RepoFile>, val isPublic: Boolean, val truncated: Boolean)

/** Reads games from a GitHub repo. It never changes anything in the repo. */
class GameRepo(private val repo: SavedRepo, private val token: String, private val api: String = "https://api.github.com") {
    fun list(): RepoListing {
        val info = JSONObject(String(get("")))
        val branch = info.getString("default_branch").split("/").joinToString("/") { URLEncoder.encode(it, "UTF-8").replace("+", "%20") }
        val (files, cut) = parseTree(String(get("/git/trees/$branch?recursive=1", empty = true)))
        return RepoListing(files, !info.getBoolean("private"), cut)
    }
    fun download(f: RepoFile): ByteArray {
        val d = get("/git/blobs/${f.sha}", raw = true)
        if (blobSha(d) != f.sha) throw Problem("${f.name} didn't arrive in one piece. Try again.")
        return d
    }
    private fun get(path: String, raw: Boolean = false, empty: Boolean = false): ByteArray {
        val c: HttpURLConnection
        val code: Int
        try {
            c = URL("$api/repos/${repo.owner}/${repo.name}$path").openConnection() as HttpURLConnection
            c.connectTimeout = 20000; c.readTimeout = 60000; c.useCaches = false
            c.setRequestProperty("Accept", if (raw) "application/vnd.github.raw+json" else "application/vnd.github+json")
            c.setRequestProperty("X-GitHub-Api-Version", "2022-11-28")
            c.setRequestProperty("User-Agent", "elvin-emulator")
            if (token.isNotEmpty()) c.setRequestProperty("Authorization", "Bearer $token")
            code = c.responseCode
            if (code == 200) return c.inputStream.use { i -> ByteArrayOutputStream().also { i.copyTo(it) }.toByteArray() }
        } catch (e: IOException) { throw Problem("Couldn't reach GitHub. Check your connection.") }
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
