package io.ente.photos.memes

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import java.util.Locale
import kotlin.concurrent.thread

/**
 * Watches MediaStore for new images that look downloaded (not camera photos
 * or screenshots) and asks "Is this a meme?" in a notification.
 *
 * Uses a JobScheduler content trigger, so nothing runs while no new media
 * appears and no foreground service is needed.
 */
object DownloadWatcher {
    private const val TAG = "DownloadWatcher"
    private const val JOB_ID = 0x6D656D65 // "meme"
    private const val MAX_NOTIFICATIONS_PER_RUN = 10

    fun setEnabled(context: Context, enabled: Boolean) {
        MemeInbox.setWatchEnabled(context, enabled)
        if (enabled) {
            // Only ask about pictures that arrive from now on.
            MemeInbox.setLastSeenId(context, maxImageId(context))
            schedule(context)
        } else {
            scheduler(context).cancel(JOB_ID)
        }
    }

    /** Re-arms the trigger after boot or app start when the watch is on. */
    fun ensureScheduled(context: Context) {
        if (!MemeInbox.isWatchEnabled(context)) return
        if (MemeInbox.lastSeenId(context) < 0) {
            MemeInbox.setLastSeenId(context, maxImageId(context))
        }
        if (scheduler(context).getPendingJob(JOB_ID) == null) schedule(context)
    }

    /**
     * Asks about pictures that arrived while the trigger did not fire (Android
     * defers jobs of rarely used apps for hours). Called when the app opens.
     */
    fun catchUp(context: Context) {
        if (!MemeInbox.isWatchEnabled(context)) return
        thread(name = "meme-download-catch-up") {
            processNewImages(context)
            ensureScheduled(context)
        }
    }

    fun schedule(context: Context) {
        val job = JobInfo.Builder(JOB_ID, ComponentName(context, NewImageJobService::class.java))
            .addTriggerContentUri(
                JobInfo.TriggerContentUri(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS,
                ),
            )
            .setTriggerContentUpdateDelay(1_500)
            .setTriggerContentMaxDelay(10_000)
            .build()
        scheduler(context).schedule(job)
    }

    private fun scheduler(context: Context) =
        context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler

    fun maxImageId(context: Context): Long = try {
        context.contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.Images.Media._ID),
            null,
            null,
            "${MediaStore.Images.Media._ID} DESC",
        )?.use { if (it.moveToFirst()) it.getLong(0) else 0L } ?: 0L
    } catch (e: Exception) {
        Log.w(TAG, "Failed to read the newest image id", e)
        0L
    }

    /** Handles images newer than the last one seen. Runs off the main thread. */
    @Synchronized
    fun processNewImages(context: Context) {
        val lastSeen = MemeInbox.lastSeenId(context)
        val newImages = mutableListOf<NewImage>()
        var maxId = lastSeen
        val projection = mutableListOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            projection += MediaStore.MediaColumns.RELATIVE_PATH
            projection += MediaStore.MediaColumns.OWNER_PACKAGE_NAME
        } else {
            @Suppress("DEPRECATION")
            projection += MediaStore.MediaColumns.DATA
        }
        try {
            context.contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                projection.toTypedArray(),
                "${MediaStore.Images.Media._ID} > ?",
                arrayOf(lastSeen.toString()),
                "${MediaStore.Images.Media._ID} ASC",
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(0)
                    maxId = maxOf(maxId, id)
                    val name = cursor.getString(1) ?: ""
                    val path = cursor.getString(2) ?: ""
                    val owner = if (cursor.columnCount > 3) cursor.getString(3) else null
                    if (owner == context.packageName) continue
                    if (looksDownloaded(path)) newImages += NewImage(id, name, folderOf(path))
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to query new images", e)
        }
        MemeInbox.setLastSeenId(context, maxId)
        newImages.takeLast(MAX_NOTIFICATIONS_PER_RUN).forEach {
            MemeNotifier.ask(context, it.id.toString(), it.name, it.folder)
        }
    }

    /** Camera photos, screenshots and already sorted memes are not asked about. */
    internal fun looksDownloaded(pathOrData: String): Boolean {
        val path = pathOrData.replace('\\', '/').lowercase(Locale.ROOT)
        val relative = path.substringAfter("/emulated/0/", path).trimStart('/')
        if (relative.startsWith("dcim/")) return false
        if (relative.startsWith("pictures/memes")) return false
        if ("screenshot" in relative || "screen_recording" in relative) return false
        return true
    }

    private fun folderOf(pathOrData: String): String {
        val path = pathOrData.replace('\\', '/')
        val relative = path.substringAfter("/emulated/0/", path)
        val folder = if (relative.endsWith("/")) relative else relative.substringBeforeLast('/', "")
        return folder.trim('/')
    }

    private data class NewImage(val id: Long, val name: String, val folder: String)
}

class NewImageJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread(name = "meme-download-watch") {
            try {
                DownloadWatcher.processNewImages(applicationContext)
            } finally {
                jobFinished(params, false)
                // Content-trigger jobs fire once. Re-arm only after finishing:
                // scheduling the same id while it runs would cancel this run.
                DownloadWatcher.schedule(applicationContext)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        DownloadWatcher.schedule(applicationContext)
        return false
    }
}
