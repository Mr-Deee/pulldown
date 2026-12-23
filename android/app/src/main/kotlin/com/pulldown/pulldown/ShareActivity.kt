package com.pulldown.pulldown

import android.app.Activity
import android.app.AlertDialog
import android.content.ClipboardManager
import android.content.Intent
import android.os.Bundle
import android.widget.Toast

/**
 * The "Pulldown" entry in every app's share menu. It is see-through: it queues the download and
 * closes, so the person never leaves the app they were in.
 */
class ShareActivity : Activity() {
    private var handled = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action == Intent.ACTION_SEND) {
            handled = true
            handle(intent.getCharSequenceExtra(Intent.EXTRA_TEXT) ?: intent.getStringExtra(Intent.EXTRA_SUBJECT))
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // Android only lets an app read the clipboard once its window has focus.
        if (hasFocus && !handled) {
            handled = true
            val clip = getSystemService(ClipboardManager::class.java).primaryClip
            handle(clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this))
        }
    }

    private fun handle(text: CharSequence?) {
        val url = YtDlp.findUrl(text)
        if (url == null) {
            val pasted = intent.action == ACTION_PASTE
            return finishWith(if (pasted) "Copy a video link first" else "There's no link in what you shared")
        }
        val store = Store.of(this)
        val shortcut = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
            ?.let { id -> store.shortcuts.firstOrNull { it.id == id } }
        if (shortcut != null) Shortcuts.used(this, shortcut.id)

        val spec = shortcut?.spec ?: store.defaultSpec
        if (spec != null) start(url, spec) else ask(url)
    }

    private fun ask(url: String) {
        AlertDialog.Builder(this)
            .setTitle("Download as")
            .setItems(Spec.CHOICES.map { it.label }.toTypedArray()) { _, i -> start(url, Spec.CHOICES[i]) }
            .setOnCancelListener { finish() }
            .show()
    }

    private fun start(url: String, spec: Spec) {
        val added = DownloadService.enqueue(this, url, spec)
        finishWith(if (added) "Downloading: ${spec.label}" else "Already downloading")
    }

    private fun finishWith(message: String) {
        Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
        finish()
    }

    companion object {
        const val ACTION_PASTE = "com.pulldown.pulldown.PASTE"
    }
}
