package com.pulldown.pulldown

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

/** Hosts the Flutter UI and connects it to the native download core. */
class MainActivity : FlutterActivity() {
    private val background = Executors.newSingleThreadExecutor()
    private val store by lazy { Store.of(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33 && savedInstanceState == null) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        Shortcuts.publish(this, store.shortcuts)
        if (store.all().none { it.active }) {
            val app = applicationContext
            background.execute { Engine.updateIfStale(app) }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "pulldown/state").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                store.listener = { events.success(store.snapshot()) }
                events.success(store.snapshot())
            }

            override fun onCancel(arguments: Any?) {
                store.listener = null
            }
        })
        MethodChannel(messenger, "pulldown/actions").setMethodCallHandler { call, result ->
            try {
                handle(call, result)
            } catch (e: ActivityNotFoundException) {
                result.error("no_app", "No app on this phone can open that file.", null)
            } catch (e: Exception) {
                result.error("failed", e.message ?: "Something went wrong.", null)
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        fun id() = call.argument<String>("id")!!
        fun spec() = Spec(
            call.argument<String>("kind")!!, call.argument<Int>("height")!!, call.argument<String>("format") ?: "",
        )
        when (call.method) {
            "add" -> {
                val url = YtDlp.findUrl(call.argument<String>("text"))
                    ?: return result.error("no_link", "That doesn't contain a link.", null)
                return result.success(DownloadService.enqueue(this, url, spec()))
            }
            "cancel" -> DownloadService.cancel(this, id())
            "retry" -> DownloadService.retry(this, id())
            "remove" -> DownloadService.remove(this, id(), call.argument<Boolean>("deleteFiles")!!)
            "open" -> startActivity(DownloadService.viewIntent(file(call)))
            "share" -> shareFiles(store.get(id())!!.files)
            "setDefault" ->
                store.defaultSpec = if (call.argument<String>("kind") == "ask") null else spec()
            "setMaxItems" -> store.maxItems = call.argument<Int>("value")!!
            "setOption" -> {
                val value = call.argument<String>("value")!!
                when (call.argument<String>("key")) {
                    "videoFormat" -> store.videoFormat = value
                    "audioFormat" -> store.audioFormat = value
                    "audioLanguage" -> store.audioLanguage = value
                }
            }
            "saveShortcut" -> {
                val edited = Shortcut(
                    call.argument<String>("id") ?: UUID.randomUUID().toString(),
                    call.argument<String>("name")!!, spec(),
                )
                val list = store.shortcuts
                store.saveShortcuts(
                    if (list.any { it.id == edited.id }) list.map { if (it.id == edited.id) edited else it }
                    else (list + edited).take(Shortcuts.MAX)
                )
            }
            "deleteShortcut" -> {
                store.saveShortcuts(store.shortcuts.filter { it.id != id() })
                Shortcuts.disable(this, id())
            }
            "pinShortcut" -> return result.success(Shortcuts.pin(this, store.shortcuts.first { it.id == id() }))
            "login" -> startActivity(
                Intent(this, LoginActivity::class.java)
                    .putExtra(LoginActivity.EXTRA_DOMAIN, call.argument<String>("domain"))
            )
            "logout" -> {
                Logins.forget(this, call.argument<String>("domain")!!)
                store.refresh()
            }
            "updateEngine" -> {
                val app = applicationContext
                background.execute {
                    val outcome = runCatching { Engine.update(app) }
                    runOnUiThread {
                        outcome.fold(
                            { result.success(it) },
                            { result.error("update", "Couldn't update. Check your connection and try again.", null) },
                        )
                    }
                }
                return
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun file(call: MethodCall): SavedFile =
        store.get(call.argument<String>("id")!!)!!.files[call.argument<Int>("index") ?: 0]

    private fun shareFiles(files: List<SavedFile>) {
        val uris = ArrayList(files.map { Uri.parse(it.uri) })
        val send = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        send.type = files.first().mime
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(Intent.createChooser(send, null))
    }

    override fun onDestroy() {
        background.shutdown()
        super.onDestroy()
    }
}
