package com.pulldown.pulldown

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon

/** Publishes the person's shortcuts to the share sheet (Direct Share) and the app icon's long-press menu. */
object Shortcuts {
    const val MAX = 4
    private const val CATEGORY = "com.pulldown.pulldown.SHARE" // must match res/xml/shortcuts.xml

    private fun manager(context: Context) = context.getSystemService(ShortcutManager::class.java)

    private fun info(context: Context, s: Shortcut): ShortcutInfo {
        val icon = if (s.spec.kind == Spec.AUDIO) R.mipmap.ic_shortcut_audio else R.mipmap.ic_shortcut_video
        return ShortcutInfo.Builder(context, s.id)
            .setShortLabel(s.name)
            .setLongLabel("${s.name}: download copied link")
            .setIcon(Icon.createWithResource(context, icon))
            .setCategories(setOf(CATEGORY))
            .setLongLived(true)
            .setIntent(
                Intent(ShareActivity.ACTION_PASTE)
                    .setClass(context, ShareActivity::class.java)
                    .putExtra(Intent.EXTRA_SHORTCUT_ID, s.id)
            )
            .build()
    }

    fun publish(context: Context, list: List<Shortcut>) {
        runCatching {
            val infos = list.take(MAX).map { info(context, it) }
            manager(context).dynamicShortcuts = infos
            // Copies pinned to the home screen don't follow the dynamic list, so rename them too.
            manager(context).updateShortcuts(infos)
        }
    }

    fun disable(context: Context, id: String) {
        runCatching { manager(context).disableShortcuts(listOf(id), "This shortcut was deleted") }
    }

    fun pin(context: Context, s: Shortcut): Boolean {
        val m = manager(context)
        return m.isRequestPinShortcutSupported && m.requestPinShortcut(info(context, s), null)
    }

    fun used(context: Context, id: String) {
        runCatching { manager(context).reportShortcutUsed(id) }
    }
}
