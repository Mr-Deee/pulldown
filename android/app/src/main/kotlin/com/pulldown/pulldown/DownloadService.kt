package com.pulldown.pulldown

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Runs downloads in the background, two at a time, whether or not the app is open. */
class DownloadService : Service() {
    private val workers = Executors.newFixedThreadPool(PARALLEL)
    private val main = Handler(Looper.getMainLooper())
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val store by lazy { Store.of(this) }
    private var busy = 0 // main thread only
    private var triedUpdate = false
    private var lastNotice = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_PROGRESS, "Downloads in progress", NotificationManager.IMPORTANCE_LOW)
        )
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL_DONE, "Finished downloads", NotificationManager.IMPORTANCE_DEFAULT)
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTICE_ID, progressNotice(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        pump()
        return START_NOT_STICKY
    }

    private fun pump() {
        while (busy < PARALLEL) {
            val job = store.claimNext() ?: break
            busy++
            workers.execute {
                try {
                    run(job)
                } finally {
                    main.post { busy--; pump() }
                }
            }
        }
        if (busy > 0) return
        // Queue is empty. People who only ever use the share menu get engine updates here.
        if (!triedUpdate && Engine.isStale(this)) {
            triedUpdate = true
            busy++
            workers.execute {
                Engine.updateIfStale(this)
                main.post { busy--; pump() }
            }
        } else {
            stopSelf()
        }
    }

    private fun run(job: Job) {
        val dir = workDir(this, job.id).apply { mkdirs() }
        var updated = false
        while (true) {
            val finished = ArrayList<String>()
            val error = attempt(job, dir, finished)

            if (job.id in canceled) {
                canceled.remove(job.id)
                dir.deleteRecursively()
                store.update(job.id) { it.copy(status = Job.CANCELED, speed = 0) }
                return
            }
            if (store.get(job.id)?.active != true) return // interrupted by Android
            if (finished.isEmpty() && error != null && !updated && YtDlp.looksOutdated(error)) {
                updated = true
                if (runCatching { Engine.update(this) }.getOrDefault(false)) continue
            }
            return conclude(job.id, dir, finished, error)
        }
    }

    /** Runs yt-dlp once. Returns its error output, or null when it succeeded. */
    private fun attempt(job: Job, dir: File, finished: MutableList<String>): String? = try {
        val parser = YtDlp.Parser()
        val cookies = Logins.cookieFile(this, dir)
        val args = YtDlp.args(
            job.spec, dir.path, store.maxItems, cookies?.path,
            store.userAgent.takeIf { Logins.covers(this, job.url) },
            store.formatFor(job.spec), store.languageCode,
        )
        Engine.download(this, job.id, job.url, args) { line ->
            // A cancel that arrived before the process existed is caught here.
            if (job.id in canceled) Engine.cancel(job.id)
            when (val e = parser.parse(line)) {
                is YtDlp.Meta -> store.update(job.id) {
                    it.copy(
                        status = Job.RUNNING, title = it.title.ifEmpty { e.title },
                        thumb = it.thumb.ifEmpty { e.thumbnail ?: "" },
                        site = e.site, item = e.item, items = e.items,
                    )
                }
                is YtDlp.Progress -> {
                    store.update(job.id, save = false) {
                        // All bytes are here; what's left is joining or converting them.
                        val status = if (e.fraction >= 0.999f) Job.PROCESSING else Job.RUNNING
                        it.copy(status = status, progress = e.fraction, speed = e.speed, eta = e.eta)
                    }
                    notice()
                }
                is YtDlp.Finished -> finished.add(e.path)
                null -> Unit
            }
        }
        null
    } catch (e: Exception) {
        e.message ?: e.javaClass.simpleName
    }

    private fun conclude(id: String, dir: File, finished: List<String>, error: String?) {
        val saved = ArrayList<SavedFile>()
        var problem = error?.let(YtDlp::explain)
        try {
            // In a multi-video post some parts can fail; keep the ones that worked.
            finished.map(::File).filter { it.exists() }.forEach { saved.add(Library.save(this, it)) }
        } catch (e: Exception) {
            problem = YtDlp.explain(e.message ?: "")
        }
        if (saved.isEmpty()) {
            store.update(id) {
                it.copy(
                    status = Job.FAILED, speed = 0,
                    error = problem ?: "Nothing to save here. Live streams can only be downloaded after they end.",
                )
            }
            store.get(id)?.let { finishedNotice(it) }
            return // the work folder stays, so a retry resumes
        }
        dir.deleteRecursively()
        val thumb = Library.thumbnail(this, saved.first(), File(store.thumbDir, "$id.jpg"))
        store.update(id) {
            it.copy(
                status = Job.DONE, progress = 1f, speed = 0, files = saved, error = "",
                title = it.title.ifEmpty { saved.first().name }, thumb = thumb ?: it.thumb,
            )
        }
        store.get(id)?.let { finishedNotice(it) }
    }

    // ---- notifications ----

    private fun notice() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastNotice < 700) return
        lastNotice = now
        main.post { if (busy > 0) notifications.notify(NOTICE_ID, progressNotice()) }
    }

    private fun progressNotice(): Notification {
        val active = store.all().filter { it.active }
        val current = active.firstOrNull { it.status == Job.RUNNING && it.progress > 0 } ?: active.firstOrNull()
        val builder = Notification.Builder(this, CHANNEL_PROGRESS)
            .setSmallIcon(R.drawable.ic_notice)
            .setContentTitle(current?.title?.ifEmpty { null } ?: "Getting the video")
            .setContentIntent(openApp())
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setProgress(100, ((current?.progress ?: 0f) * 100).toInt(), current == null || current.progress == 0f)
        if (active.size > 1) builder.setContentText("${active.size} downloads in progress")
        return builder.build()
    }

    private fun finishedNotice(job: Job) {
        val done = job.status == Job.DONE
        val tap = if (done) {
            PendingIntent.getActivity(this, job.id.hashCode(), viewIntent(job.files.first()), FLAGS)
        } else {
            openApp()
        }
        val title = job.title.ifEmpty { job.url }
        notifications.notify(
            job.id, 0,
            Notification.Builder(this, CHANNEL_DONE)
                .setSmallIcon(R.drawable.ic_notice)
                .setContentTitle(if (done) title else "Couldn't download")
                .setContentText(if (done) "Downloaded. Tap to open." else job.error)
                .setStyle(Notification.BigTextStyle().bigText(if (done) "Downloaded. Tap to open." else "$title\n${job.error}"))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun openApp() =
        PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), FLAGS)

    // ---- shutdown ----

    /** Android 15+ caps this kind of service at six hours a day; stop cleanly when told to. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        interrupt { it.active }
        stopSelf()
    }

    override fun onDestroy() {
        // Queued jobs are left alone: a fresh service may be starting for them right now.
        interrupt { it.status == Job.RUNNING || it.status == Job.PROCESSING }
        workers.shutdown()
        super.onDestroy()
    }

    private fun interrupt(which: (Job) -> Boolean) {
        store.all().filter(which).forEach { job ->
            store.update(job.id) { it.copy(status = Job.FAILED, speed = 0, error = Store.INTERRUPTED) }
            Engine.cancel(job.id)
        }
    }

    companion object {
        private const val PARALLEL = 2
        private const val NOTICE_ID = 1
        private const val CHANNEL_PROGRESS = "progress"
        private const val CHANNEL_DONE = "done"
        private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

        private val canceled: MutableSet<String> = ConcurrentHashMap.newKeySet()

        private fun workDir(context: Context, id: String) = File(context.filesDir, "work/$id")

        private fun wake(context: Context) {
            context.startForegroundService(Intent(context, DownloadService::class.java))
        }

        fun enqueue(context: Context, url: String, spec: Spec): Boolean {
            Store.of(context).add(url, spec) ?: return false
            wake(context)
            return true
        }

        fun retry(context: Context, id: String) {
            canceled.remove(id)
            Store.of(context).update(id) {
                if (it.active) it else it.copy(status = Job.QUEUED, error = "", progress = 0f)
            }
            wake(context)
        }

        fun cancel(context: Context, id: String) {
            val store = Store.of(context)
            val job = store.get(id) ?: return
            if (job.status == Job.QUEUED) {
                store.update(id) { it.copy(status = Job.CANCELED) }
            } else if (job.active) {
                canceled.add(id)
                Engine.cancel(id)
            }
        }

        fun remove(context: Context, id: String, deleteFiles: Boolean) {
            val store = Store.of(context)
            val job = store.get(id) ?: return
            if (deleteFiles) job.files.forEach { Library.delete(context, it) }
            workDir(context, id).deleteRecursively()
            store.remove(id)
        }

        fun viewIntent(file: SavedFile): Intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(Uri.parse(file.uri), file.mime)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
