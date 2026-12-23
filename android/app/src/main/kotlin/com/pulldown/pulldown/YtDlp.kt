package com.pulldown.pulldown

import org.json.JSONObject

/**
 * What the person wants out of a link. [height] 0 means best available. [format] is the file type
 * ("mp4", "mkv", "mp3", "original"…); empty means the default chosen in Settings.
 */
data class Spec(val kind: String, val height: Int, val format: String = "") {
    val label: String
        get() {
            val type = if (format.isEmpty()) "" else if (format == ORIGINAL) " original" else " ${format.uppercase()}"
            return when {
                kind == AUDIO -> if (format.isEmpty()) "Audio only" else "Audio (${type.trim()})"
                height == 0 -> "Best quality$type"
                else -> "${height}p" + type.ifEmpty { " video" }
            }
        }

    companion object {
        const val VIDEO = "video"
        const val AUDIO = "audio"
        const val ORIGINAL = "original"
        val VIDEO_FORMATS = listOf("mp4", "mov", "mkv", "webm", "avi", ORIGINAL)
        val AUDIO_FORMATS = listOf("mp3", "m4a", "opus", "wav", "flac", "ogg", ORIGINAL)
        val CHOICES = listOf(
            Spec(VIDEO, 0), Spec(VIDEO, 1080), Spec(VIDEO, 720),
            Spec(VIDEO, 480), Spec(VIDEO, 360), Spec(AUDIO, 0),
        )
    }
}

/** Everything that depends on yt-dlp's command line and output. No Android classes here. */
object YtDlp {
    private const val META = "PDM "
    private const val PROGRESS = "PDP "
    private const val FILE = "PDF "

    fun args(
        spec: Spec,
        dir: String,
        maxItems: Int,
        cookieFile: String? = null,
        userAgent: String? = null,
        format: String = if (spec.kind == Spec.AUDIO) "mp3" else "mp4",
        language: String = "",
    ): List<String> = buildList {
        addAll(listOf("--no-playlist", "--no-warnings", "--no-mtime", "--windows-filenames"))
        if (maxItems > 0) addAll(listOf("-I", "1:$maxItems"))
        addAll(listOf("--match-filters", "!is_live"))
        addAll(listOf("-N", "4", "--retries", "10", "--fragment-retries", "10"))
        addAll(listOf("--socket-timeout", "30"))
        addAll(listOf("-P", dir, "-o", "%(title).80B [%(id).40B].%(ext)s"))
        add("--embed-metadata")
        if (cookieFile != null) addAll(listOf("--cookies", cookieFile))
        if (userAgent != null) addAll(listOf("--user-agent", userAgent))

        // A sound track in the chosen language when the video has dubbed versions; otherwise
        // yt-dlp's own order, which puts the original language first.
        val audio = if (language.isNotEmpty()) "ba[language^=$language]/ba" else "ba"
        if (spec.kind == Spec.AUDIO) {
            addAll(listOf("-f", "$audio/b", "-x"))
            when (format) {
                Spec.ORIGINAL -> addAll(listOf("--audio-format", "best"))
                "ogg" -> addAll(listOf("--audio-format", "vorbis", "--audio-quality", "0"))
                else -> addAll(listOf("--audio-format", format, "--audio-quality", "0"))
            }
        } else {
            val res = if (spec.height > 0) "res:${spec.height}" else "res"
            addAll(listOf("-f", "bv*+$audio/b"))
            // H.264/AAC first at equal resolution: it plays in every gallery app and on WhatsApp.
            val compatible = "$res,vcodec:h264,acodec:aac"
            when (format) {
                Spec.ORIGINAL -> addAll(listOf("-S", res))
                "mkv" -> addAll(listOf("-S", res, "--merge-output-format", "mkv", "--remux-video", "mkv"))
                // WebM only holds VP8/VP9/AV1 with Opus/Vorbis, so prefer those and convert if needed.
                "webm" -> addAll(
                    listOf("-S", "$res,vcodec:vp9,acodec:opus", "--merge-output-format", "webm", "--recode-video", "webm")
                )
                "mov" -> addAll(listOf("-S", compatible, "--merge-output-format", "mov", "--remux-video", "mov"))
                "avi" -> addAll(listOf("-S", compatible, "--merge-output-format", "mkv", "--remux-video", "avi"))
                else -> addAll(listOf("-S", compatible, "--merge-output-format", "mp4", "--remux-video", "mp4"))
            }
        }

        // Machine-readable output, parsed by Parser below.
        addAll(listOf("--no-simulate", "--newline", "--progress"))
        addAll(
            listOf(
                "--print",
                "before_dl:$META%(.{title,thumbnail,extractor_key,format_id,playlist_index,n_entries})j",
                "--print", "after_move:$FILE%(filepath)j",
                "--progress-template",
                "download:$PROGRESS%(progress.downloaded_bytes)s %(progress.total_bytes)s " +
                    "%(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s %(info.format_id)s",
            )
        )
    }

    sealed interface Event
    data class Meta(val title: String, val thumbnail: String?, val site: String, val item: Int, val items: Int) : Event
    data class Progress(val fraction: Float, val speed: Long, val eta: Int) : Event
    data class Finished(val path: String) : Event

    /** Turns yt-dlp's lines into one 0..1 figure across video+audio tracks and multi-video posts. */
    class Parser {
        private var tracks = 1
        private var item = 1
        private var items = 1
        private val seenTracks = LinkedHashSet<String>()
        private var last = 0f

        fun parse(line: String): Event? = runCatching {
            when {
                line.startsWith(META) -> meta(JSONObject(line.substring(META.length)))
                line.startsWith(PROGRESS) -> progress(line.substring(PROGRESS.length).trim().split(' '))
                line.startsWith(FILE) ->
                    // A bare JSON string; wrapping it lets JSONObject do the unescaping.
                    Finished(JSONObject("{\"p\":${line.substring(FILE.length)}}").getString("p"))
                else -> null
            }
        }.getOrNull()

        private fun meta(o: JSONObject): Meta {
            tracks = o.optString("format_id").split('+').size.coerceAtLeast(1)
            item = o.optInt("playlist_index", 1).coerceAtLeast(1)
            items = o.optInt("n_entries", 1).coerceAtLeast(item)
            seenTracks.clear()
            return Meta(
                title = o.text("title") ?: "Video",
                thumbnail = o.text("thumbnail"),
                site = o.text("extractor_key") ?: "",
                item = item,
                items = items,
            )
        }

        private fun progress(f: List<String>): Progress {
            val done = f[0].toDoubleOrNull() ?: 0.0
            val total = f[1].toDoubleOrNull() ?: f[2].toDoubleOrNull() ?: 0.0
            val part = if (total > 0) (done / total).coerceIn(0.0, 1.0).toFloat() else 0f
            seenTracks.add(f.getOrElse(5) { "" })
            // The picture is nearly all of the bytes, so it gets nearly all of the bar.
            val inItem = when {
                tracks < 2 -> part
                seenTracks.size == 1 -> part * 0.9f
                else -> 0.9f + part * 0.1f
            }
            last = maxOf(last, (item - 1 + inItem) / items)
            return Progress(last, f[3].toDoubleOrNull()?.toLong() ?: 0, f[4].toDoubleOrNull()?.toInt() ?: -1)
        }

        private fun JSONObject.text(key: String): String? =
            if (isNull(key)) null else optString(key).takeIf { it.isNotBlank() }
    }

    private val link = Regex("""https?://[^\s<>"]+""", RegexOption.IGNORE_CASE)

    /** Share text is often "Check this out! https://…", so pick the link out of it. */
    fun findUrl(text: CharSequence?): String? =
        text?.let { link.find(it)?.value }?.trimEnd('.', ',', ';', ')', ']', '!', '\'')

    /** Failures that usually mean the site changed and a newer yt-dlp will cope. */
    fun looksOutdated(error: String): Boolean = listOf(
        "unable to extract", "failed to parse", "failed to extract", "http error 403",
        "confirm you are on the latest version", "requested format is not available",
    ).any { error.contains(it, ignoreCase = true) }

    fun explain(error: String): String {
        fun has(vararg s: String) = s.any { error.contains(it, ignoreCase = true) }
        return when {
            has("drm") -> "This video is copy-protected (DRM), so it can't be downloaded."
            has("not a bot") ->
                "YouTube is blocking this network for now. Try again later or switch between Wi-Fi and mobile data."
            has("no space left") -> "Your phone is out of storage. Free some space, then retry."
            has("http error 404", "http error 410") -> "This video is unavailable or has been removed."
            has("http error 429") -> "The site is limiting downloads right now. Wait a few minutes, then retry."
            has("http error 403") -> "The site refused the download. Sign in to it under Settings, then retry."
            has("unable to download webpage", "name resolution", "no address associated",
                "timed out", "network is unreachable", "connection reset") ->
                "Couldn't reach the site. Check your connection, then retry."
            has("unsupported url") -> "No downloadable video was found at this link."
            has("no video in this post", "no video could be found", "no video formats") ->
                "This post has no video in it."
            has("login", "log in", "cookies", "sign in", "private", "empty media response", "rate-limit", "registered users") ->
                "This post needs an account. Sign in to the site under Settings, then retry."
            has("not available in your country", "geo restrict", "geo-restrict") ->
                "The owner hasn't made this video available in your country."
            has("removed", "unavailable") -> "This video is unavailable or has been removed."
            else -> error.lineSequence().lastOrNull { it.startsWith("ERROR:") }
                ?.removePrefix("ERROR:")?.trim()?.take(200) ?: "The download failed. Retry, or update the engine in Settings."
        }
    }
}
