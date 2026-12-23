package com.pulldown.pulldown

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.util.Size
import java.io.File
import java.io.IOException

/** Moves finished files into the phone's gallery / music library. Needs no storage permission. */
object Library {
    private val mimes = mapOf(
        "mp4" to "video/mp4", "m4v" to "video/mp4", "webm" to "video/webm", "mkv" to "video/x-matroska",
        "mov" to "video/quicktime", "3gp" to "video/3gpp", "flv" to "video/x-flv",
        "avi" to "video/x-msvideo",
        "mp3" to "audio/mpeg", "m4a" to "audio/mp4", "opus" to "audio/ogg", "ogg" to "audio/ogg",
        "wav" to "audio/wav", "flac" to "audio/flac", "aac" to "audio/aac",
    )

    fun save(context: Context, file: File): SavedFile {
        val mime = mimes[file.extension.lowercase()] ?: "application/octet-stream"
        val (collection, folder) = when {
            mime.startsWith("video/") -> MediaStore.Video.Media.getContentUri(VOLUME) to Environment.DIRECTORY_MOVIES
            mime.startsWith("audio/") -> MediaStore.Audio.Media.getContentUri(VOLUME) to Environment.DIRECTORY_MUSIC
            else -> MediaStore.Downloads.getContentUri(VOLUME) to Environment.DIRECTORY_DOWNLOADS
        }
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/Pulldown")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values) ?: throw IOException("Android refused to create the file")
        try {
            resolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out, 1 shl 20) } }
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        return SavedFile(uri.toString(), file.name, mime, file.length())
    }

    /** Site thumbnails expire, so keep a frame of our own. Returns its path, or null. */
    fun thumbnail(context: Context, saved: SavedFile, target: File): String? = runCatching {
        val bitmap = context.contentResolver.loadThumbnail(Uri.parse(saved.uri), Size(480, 360), null)
        target.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 82, it) }
        target.path
    }.getOrNull()

    fun delete(context: Context, saved: SavedFile) {
        runCatching { context.contentResolver.delete(Uri.parse(saved.uri), null, null) }
    }

    private const val VOLUME = MediaStore.VOLUME_EXTERNAL_PRIMARY
}
