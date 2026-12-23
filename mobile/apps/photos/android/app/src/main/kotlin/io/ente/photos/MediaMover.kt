package io.ente.photos

import android.app.Activity
import android.app.RecoverableSecurityException
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import io.ente.photos.memes.MediaStoreMove
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Moves media files between folders through MediaStore (Gallery Mem memes).
 *
 * Files keep their MediaStore id because only RELATIVE_PATH changes, so the
 * gallery's index and embeddings stay attached to them.
 */
class MediaMover(private val activity: FragmentActivity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()
    private var pendingConsent: ((Boolean) -> Unit)? = null
    private val consentLauncher: ActivityResultLauncher<IntentSenderRequest> =
        activity.registerForActivityResult(
            ActivityResultContracts.StartIntentSenderForResult(),
        ) { result ->
            val callback = pendingConsent
            pendingConsent = null
            callback?.invoke(result.resultCode == Activity.RESULT_OK)
        }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "relativePaths" -> {
                val ids = call.argument<List<String>>("ids").orEmpty()
                executor.execute {
                    val paths = ids.associateWith { relativePath(it) }
                    activity.runOnUiThread { result.success(paths) }
                }
            }
            "move" -> {
                val ids = call.argument<List<String>>("ids").orEmpty()
                val target = call.argument<String>("relativePath")
                if (target.isNullOrBlank()) {
                    result.error("invalid_argument", "relativePath is required", null)
                    return
                }
                move(ids, normalize(target), result)
            }
            "takeMoveError" -> result.success(MediaStoreMove.takeError())
            "setDownloadWatchEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                executor.execute {
                    io.ente.photos.memes.DownloadWatcher.setEnabled(activity, enabled)
                    activity.runOnUiThread { result.success(null) }
                }
            }
            "isDownloadWatchEnabled" ->
                result.success(io.ente.photos.memes.MemeInbox.isWatchEnabled(activity))
            "takeMemeInbox" -> {
                io.ente.photos.memes.DownloadWatcher.catchUp(activity.applicationContext)
                result.success(io.ente.photos.memes.MemeInbox.take(activity))
            }
            "isIgnoringBatteryOptimizations" -> {
                val pm = activity.getSystemService(android.os.PowerManager::class.java)
                result.success(pm.isIgnoringBatteryOptimizations(activity.packageName))
            }
            "requestIgnoreBatteryOptimizations" -> {
                try {
                    @android.annotation.SuppressLint("BatteryLife")
                    val intent = android.content.Intent(
                        android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:${activity.packageName}"),
                    )
                    activity.startActivity(intent)
                } catch (e: Exception) {
                    activity.startActivity(
                        android.content.Intent(
                            android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
                        ),
                    )
                }
                result.success(null)
            }
            "openAutostartSettings" -> {
                // MIUI keeps its own "Autostart" switch; without it the boot
                // receiver never runs. Other phones: app details.
                val miui = android.content.Intent().setComponent(
                    android.content.ComponentName(
                        "com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity",
                    ),
                )
                val fallback = android.content.Intent(
                    android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${activity.packageName}"),
                )
                try {
                    activity.startActivity(miui)
                } catch (e: Exception) {
                    activity.startActivity(fallback)
                }
                result.success(null)
            }
            "canManageMedia" -> result.success(
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    MediaStore.canManageMedia(activity),
            )
            "requestManageMedia" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    activity.startActivity(
                        android.content.Intent(
                            android.provider.Settings.ACTION_REQUEST_MANAGE_MEDIA,
                            Uri.parse("package:${activity.packageName}"),
                        ),
                    )
                    result.success(true)
                } else {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun move(ids: List<String>, target: String, result: MethodChannel.Result) {
        if (ids.isEmpty()) {
            result.success(emptyMap<String, String?>())
            return
        }
        val uris = ids.associateWith { uriFor(it) }
        // Answers with the id each file has now, or null where it stayed put.
        val finish = { granted: Boolean ->
            if (!granted) {
                result.success(ids.associateWith { null })
            } else {
                executor.execute {
                    val moved = uris.mapValues { (id, uri) -> update(id, uri, target) }
                    activity.runOnUiThread { deleteLeftovers(moved, result) }
                }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val request = MediaStore.createWriteRequest(
                    activity.contentResolver,
                    uris.values.toList(),
                )
                requestConsent(IntentSenderRequest.Builder(request.intentSender).build(), finish)
            } catch (e: Exception) {
                result.error("write_request_failed", e.message, null)
            }
        } else {
            finish(true)
        }
    }

    private fun requestConsent(request: IntentSenderRequest, onResult: (Boolean) -> Unit) {
        if (pendingConsent != null) {
            onResult(false)
            return
        }
        pendingConsent = onResult
        consentLauncher.launch(request)
    }

    /** Copied files whose originals Android would not delete silently. */
    private fun deleteLeftovers(
        moved: Map<String, MediaStoreMove.Outcome?>,
        result: MethodChannel.Result,
    ) {
        val leftovers = moved.values.mapNotNull { it?.leftover }
        val finish = { deleted: Boolean ->
            executor.execute {
                val ids = moved.mapValues { (_, outcome) ->
                    if (outcome?.leftover != null && !deleted) {
                        MediaStoreMove.discard(activity, outcome.id)
                        null
                    } else {
                        outcome?.id
                    }
                }
                activity.runOnUiThread { result.success(ids) }
            }
        }
        if (leftovers.isEmpty()) {
            finish(true)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val request = MediaStore.createDeleteRequest(activity.contentResolver, leftovers)
                requestConsent(IntentSenderRequest.Builder(request.intentSender).build(), finish)
            } catch (e: Exception) {
                finish(false)
            }
        } else {
            finish(false)
        }
    }

    /** Where the file ended up, or null when it stayed. Runs off the UI thread. */
    private fun update(id: String, uri: Uri, target: String): MediaStoreMove.Outcome? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return if (legacyMove(id, target)) MediaStoreMove.Outcome(id) else null
        }
        return try {
            MediaStoreMove.move(activity, id, uri, target)
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q && e is RecoverableSecurityException) {
                // Android 10 asks for consent one file at a time.
                val latch = java.util.concurrent.CountDownLatch(1)
                var granted = false
                activity.runOnUiThread {
                    requestConsent(
                        IntentSenderRequest.Builder(e.userAction.actionIntent.intentSender).build(),
                    ) {
                        granted = it
                        latch.countDown()
                    }
                }
                latch.await()
                if (!granted) return null
                try {
                    MediaStoreMove.move(activity, id, uri, target)
                } catch (e: Exception) {
                    MediaStoreMove.noteError("move to $target", e)
                    null
                }
            } else {
                MediaStoreMove.noteError("move to $target", e)
                null
            }
        } catch (e: Exception) {
            MediaStoreMove.noteError("move to $target", e)
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun legacyMove(id: String, target: String): Boolean {
        val source = dataPath(id) ?: return false
        val from = File(source)
        val folder = File(Environment.getExternalStorageDirectory(), target)
        if (!folder.exists() && !folder.mkdirs()) return false
        var to = File(folder, from.name)
        var index = 1
        while (to.exists()) {
            to = File(folder, "${from.nameWithoutExtension} ($index).${from.extension}")
            index++
        }
        if (!from.renameTo(to)) return false
        MediaScannerConnection.scanFile(activity, arrayOf(from.path, to.path), null, null)
        return true
    }

    private fun relativePath(id: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val path = dataPath(id) ?: return null
            val root = Environment.getExternalStorageDirectory().path
            val parent = File(path).parent ?: return null
            return normalize(parent.removePrefix(root))
        }
        return query(id, MediaStore.MediaColumns.RELATIVE_PATH)
    }

    @Suppress("DEPRECATION")
    private fun dataPath(id: String): String? = query(id, MediaStore.MediaColumns.DATA)

    private fun query(id: String, column: String): String? = try {
        activity.contentResolver.query(uriFor(id), arrayOf(column), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (e: Exception) {
        null
    }

    private fun uriFor(id: String): Uri = MediaStoreMove.uriFor(activity, id)

    companion object {
        const val CHANNEL = "gallerymem/media_mover"

        fun normalize(path: String): String {
            val trimmed = path.trim('/')
            return "$trimmed/"
        }
    }
}
