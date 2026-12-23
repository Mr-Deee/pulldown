package com.pulldown.pulldown

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class SavedFile(val uri: String, val name: String, val mime: String, val size: Long)

data class Job(
    val id: String,
    val url: String,
    val spec: Spec,
    val status: String = QUEUED,
    val title: String = "",
    val site: String = "",
    val thumb: String = "",
    val progress: Float = 0f,
    val speed: Long = 0,
    val eta: Int = -1,
    val item: Int = 1,
    val items: Int = 1,
    val error: String = "",
    val files: List<SavedFile> = emptyList(),
) {
    val active get() = status == QUEUED || status == RUNNING || status == PROCESSING

    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("url", url).put("kind", spec.kind).put("height", spec.height)
        .put("format", spec.format).put("status", status).put("title", title).put("site", site).put("thumb", thumb)
        .put("progress", progress.toDouble()).put("speed", speed).put("eta", eta)
        .put("item", item).put("items", items).put("error", error)
        .put("files", JSONArray(files.map {
            JSONObject().put("uri", it.uri).put("name", it.name).put("mime", it.mime).put("size", it.size)
        }))

    companion object {
        const val QUEUED = "queued"
        const val RUNNING = "running"
        const val PROCESSING = "processing"
        const val DONE = "done"
        const val FAILED = "failed"
        const val CANCELED = "canceled"

        fun fromJson(o: JSONObject) = Job(
            id = o.getString("id"), url = o.getString("url"),
            spec = Spec(o.getString("kind"), o.getInt("height"), o.optString("format")),
            status = o.getString("status"), title = o.optString("title"), site = o.optString("site"),
            thumb = o.optString("thumb"), progress = o.optDouble("progress", 0.0).toFloat(),
            item = o.optInt("item", 1), items = o.optInt("items", 1), error = o.optString("error"),
            files = o.optJSONArray("files")?.objects()?.map {
                SavedFile(it.getString("uri"), it.getString("name"), it.getString("mime"), it.getLong("size"))
            } ?: emptyList(),
        )
    }
}

/** A named way to download, offered in the share sheet and on the home screen. */
data class Shortcut(val id: String, val name: String, val spec: Spec) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("name", name).put("kind", spec.kind).put("height", spec.height)
        .put("format", spec.format)

    companion object {
        fun fromJson(o: JSONObject) =
            Shortcut(
                o.getString("id"), o.getString("name"),
                Spec(o.getString("kind"), o.getInt("height"), o.optString("format")),
            )
    }
}

fun JSONArray.objects(): List<JSONObject> = (0 until length()).map { getJSONObject(it) }

/** The one source of truth for jobs, shortcuts and settings. Works with or without the UI open. */
class Store private constructor(private val context: Context) {
    private val prefs = context.getSharedPreferences("pulldown", Context.MODE_PRIVATE)
    private val file = File(context.filesDir, "jobs.json")
    private val main = Handler(Looper.getMainLooper())
    private val jobs = LinkedHashMap<String, Job>()
    private var notifyPending = false

    /** Called on the main thread, at most a few times a second. */
    var listener: (() -> Unit)? = null

    init {
        runCatching {
            if (file.exists()) JSONArray(file.readText()).objects().map(Job::fromJson).forEach {
                // Anything still "active" on disk was cut off when the process died.
                jobs[it.id] = if (it.active) it.copy(status = Job.FAILED, error = INTERRUPTED) else it
            }
        }
        if (!prefs.contains("shortcuts")) {
            saveShortcuts(
                listOf(
                    Shortcut("seed-mp3", "MP3 audio", Spec(Spec.AUDIO, 0, "mp3")),
                    Shortcut("seed-480", "Data saver", Spec(Spec.VIDEO, 480)),
                )
            )
        }
    }

    // ---- jobs ----

    @Synchronized
    fun all(): List<Job> = jobs.values.toList()

    @Synchronized
    fun get(id: String): Job? = jobs[id]

    /** Returns null when the same link is already on its way in the same format. */
    @Synchronized
    fun add(url: String, spec: Spec): Job? {
        if (jobs.values.any { it.active && it.url == url && it.spec == spec }) return null
        val job = Job(UUID.randomUUID().toString(), url, spec)
        jobs[job.id] = job
        changed(save = true)
        return job
    }

    /** Claims the oldest queued job, so two workers can never take the same one. */
    @Synchronized
    fun claimNext(): Job? {
        val next = jobs.values.firstOrNull { it.status == Job.QUEUED } ?: return null
        return next.copy(status = Job.RUNNING).also {
            jobs[it.id] = it
            changed(save = true)
        }
    }

    @Synchronized
    fun update(id: String, save: Boolean = true, change: (Job) -> Job) {
        val old = jobs[id] ?: return
        jobs[id] = change(old)
        changed(save)
    }

    @Synchronized
    fun remove(id: String) {
        jobs.remove(id)
        File(thumbDir, "$id.jpg").delete()
        changed(save = true)
    }

    val thumbDir: File get() = File(context.filesDir, "thumbs").apply { mkdirs() }

    private fun changed(save: Boolean) {
        if (save) {
            val tmp = File(file.path + ".tmp")
            tmp.writeText(JSONArray(jobs.values.map { it.toJson() }).toString())
            tmp.renameTo(file)
        }
        if (!notifyPending) {
            notifyPending = true
            main.postDelayed({
                synchronized(this) { notifyPending = false }
                listener?.invoke()
            }, 200)
        }
    }

    // ---- settings ----

    /** null means "ask me each time". */
    var defaultSpec: Spec?
        get() = when (val kind = prefs.getString("kind", Spec.VIDEO)!!) {
            "ask" -> null
            else -> Spec(kind, prefs.getInt("height", 1080))
        }
        set(v) {
            prefs.edit().putString("kind", v?.kind ?: "ask").putInt("height", v?.height ?: 0).apply()
            refresh()
        }

    /** File types used when a format doesn't name one. */
    var videoFormat: String
        get() = prefs.getString("videoFormat", "mp4")!!
        set(v) {
            prefs.edit().putString("videoFormat", v).apply()
            refresh()
        }

    var audioFormat: String
        get() = prefs.getString("audioFormat", "mp3")!!
        set(v) {
            prefs.edit().putString("audioFormat", v).apply()
            refresh()
        }

    /** A language code, "" for the original language, or "device" for the phone's language. */
    var audioLanguage: String
        get() = prefs.getString("audioLanguage", "")!!
        set(v) {
            prefs.edit().putString("audioLanguage", v).apply()
            refresh()
        }

    fun formatFor(spec: Spec): String =
        spec.format.ifEmpty { if (spec.kind == Spec.AUDIO) audioFormat else videoFormat }

    /** The language code to ask yt-dlp for, or "" for the original. */
    val languageCode: String
        get() = audioLanguage.let { if (it == "device") java.util.Locale.getDefault().language else it }

    var maxItems: Int
        get() = prefs.getInt("maxItems", 10)
        set(v) {
            prefs.edit().putInt("maxItems", v).apply()
            refresh()
        }

    var lastUpdateCheck: Long
        get() = prefs.getLong("updateCheck", 0)
        set(v) = prefs.edit().putLong("updateCheck", v).apply()

    var userAgent: String?
        get() = prefs.getString("ua", null)
        set(v) = prefs.edit().putString("ua", v).apply()

    val shortcuts: List<Shortcut>
        get() = JSONArray(prefs.getString("shortcuts", "[]")).objects().map(Shortcut::fromJson)

    fun saveShortcuts(list: List<Shortcut>) {
        prefs.edit().putString("shortcuts", JSONArray(list.map { it.toJson() }).toString()).apply()
        Shortcuts.publish(context, list)
        refresh()
    }

    @Synchronized
    fun refresh() = changed(save = false)

    fun snapshot(): String {
        val default = defaultSpec
        return JSONObject()
            .put("jobs", JSONArray(all().reversed().map { it.toJson() }))
            .put("shortcuts", JSONArray(shortcuts.map { it.toJson() }))
            .put("logins", JSONArray(Logins.domains(context)))
            .put("defaultKind", default?.kind ?: "ask").put("defaultHeight", default?.height ?: 0)
            .put("maxItems", maxItems)
            .put("videoFormat", videoFormat).put("audioFormat", audioFormat).put("audioLanguage", audioLanguage)
            .put("engineVersion", Engine.version(context)).put("engineBusy", Engine.updating)
            .toString()
    }

    companion object {
        const val INTERRUPTED = "The download was interrupted. Retry to carry on where it stopped."

        @Volatile
        private var instance: Store? = null

        fun of(context: Context): Store = instance ?: synchronized(this) {
            instance ?: Store(context.applicationContext).also { instance = it }
        }
    }
}
