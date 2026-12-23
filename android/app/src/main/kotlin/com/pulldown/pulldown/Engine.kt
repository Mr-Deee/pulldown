package com.pulldown.pulldown

import android.content.Context
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write

/** yt-dlp + ffmpeg running on the phone. Blocking: never call from the main thread. */
object Engine {
    private const val DAY = 24 * 60 * 60 * 1000L

    // Downloads share the engine; an update needs it to itself.
    private val lock = ReentrantReadWriteLock()

    @Volatile
    var updating = false
        private set

    private fun prepare(context: Context) {
        // Both are quick no-ops after the first run, which unpacks Python and ffmpeg.
        YoutubeDL.getInstance().init(context.applicationContext)
        FFmpeg.getInstance().init(context.applicationContext)
    }

    fun download(context: Context, id: String, url: String, args: List<String>, onLine: (String) -> Unit) {
        lock.read {
            prepare(context)
            val request = YoutubeDLRequest(url).addCommands(args)
            YoutubeDL.getInstance().execute(request, id) { _, _, line -> onLine(line) }
        }
    }

    fun cancel(id: String) {
        YoutubeDL.getInstance().destroyProcessById(id)
    }

    /** Returns true when a newer yt-dlp was installed. */
    fun update(context: Context): Boolean {
        val store = Store.of(context)
        updating = true
        store.refresh()
        try {
            return lock.write {
                prepare(context)
                val status = YoutubeDL.getInstance()
                    .updateYoutubeDL(context.applicationContext, YoutubeDL.UpdateChannel.STABLE)
                store.lastUpdateCheck = System.currentTimeMillis()
                status == YoutubeDL.UpdateStatus.DONE
            }
        } finally {
            updating = false
            store.refresh()
        }
    }

    /** Sites change often, so keep the engine fresh without the person having to think about it. */
    fun isStale(context: Context) =
        System.currentTimeMillis() - Store.of(context).lastUpdateCheck > 2 * DAY

    fun updateIfStale(context: Context) {
        if (isStale(context)) runCatching { update(context) }
    }

    fun version(context: Context): String =
        YoutubeDL.getInstance().version(context.applicationContext) ?: "built-in"
}
