package com.pulldown.pulldown

import android.content.Context
import android.webkit.CookieManager
import java.io.File

/**
 * Cookies from sites the person signed in to inside the app, so they can download posts their own
 * account can see. Stored in the app's private folder and sent only to the site they came from.
 */
object Logins {
    private fun dir(context: Context) = File(context.filesDir, "logins").apply { mkdirs() }

    fun domains(context: Context): List<String> =
        dir(context).listFiles()?.map { it.name }?.sorted() ?: emptyList()

    /** Returns false when the site hasn't set any cookies. */
    fun capture(context: Context, domain: String): Boolean {
        val cookies = CookieManager.getInstance().getCookie("https://www.$domain/")
            ?: CookieManager.getInstance().getCookie("https://$domain/") ?: return false
        // X still serves some of its API from the old domain.
        val targets = if (domain == "x.com") listOf("x.com", "twitter.com") else listOf(domain)
        val lines = targets.flatMap { d ->
            cookies.split("; ").filter { '=' in it }.map {
                val (name, value) = it.split("=", limit = 2)
                listOf(".$d", "TRUE", "/", "TRUE", "0", name, value).joinToString("\t")
            }
        }
        File(dir(context), domain).writeText(lines.joinToString("\n", postfix = "\n"))
        return true
    }

    fun forget(context: Context, domain: String) {
        File(dir(context), domain).delete()
        val manager = CookieManager.getInstance()
        for (url in listOf("https://www.$domain/", "https://$domain/")) {
            manager.getCookie(url)?.split("; ")?.forEach {
                val name = it.substringBefore('=')
                manager.setCookie(url, "$name=; Max-Age=0; Path=/; Domain=.$domain")
                manager.setCookie(url, "$name=; Max-Age=0; Path=/; Secure")
            }
        }
        manager.flush()
    }

    /** Writes a private copy for one download; yt-dlp rewrites the file it is given. */
    fun cookieFile(context: Context, workDir: File): File? {
        val files = dir(context).listFiles()?.takeIf { it.isNotEmpty() } ?: return null
        return File(workDir, "cookies.txt").apply {
            writeText("# Netscape HTTP Cookie File\n" + files.joinToString("") { it.readText() })
        }
    }

    fun covers(context: Context, url: String): Boolean {
        val host = runCatching { java.net.URI(url).host }.getOrNull() ?: return false
        return domains(context).any { host == it || host.endsWith(".$it") }
    }
}
