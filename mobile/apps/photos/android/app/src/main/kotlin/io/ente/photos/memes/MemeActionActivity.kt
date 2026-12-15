package io.ente.photos.memes

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import io.ente.photos.R
import kotlin.concurrent.thread

/**
 * Invisible activity behind the notification's "Yes": moves the picture to
 * Pictures/Memes. Android 11+ may show its own consent dialog, unless the
 * app holds the "Media management" special access.
 */
class MemeActionActivity : ComponentActivity() {
    private var mediaId: String? = null
    private var notificationId = 0
    private var sourceFolder = ""

    private val consent = registerForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult(),
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            moveInBackground()
        } else {
            done(moved = false, cancelled = true)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        mediaId = intent.getStringExtra(MemeNotifier.EXTRA_ID)
        notificationId = intent.getIntExtra(MemeNotifier.EXTRA_NOTIFICATION_ID, 0)
        val id = mediaId
        if (id == null || savedInstanceState != null) {
            finish()
            return
        }
        MemeNotifier.cancel(this, notificationId)
        sourceFolder = relativePath(this, id) ?: ""
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val request = MediaStore.createWriteRequest(contentResolver, listOf(uriFor(id)))
                consent.launch(IntentSenderRequest.Builder(request.intentSender).build())
            } catch (e: Exception) {
                done(moved = false)
            }
        } else {
            moveInBackground()
        }
    }

    private fun moveInBackground() {
        val id = mediaId ?: return finish()
        thread(name = "meme-move") {
            val moved = try {
                update(id)
            } catch (e: RecoverableSecurityException) {
                // Android 10: ask once, then retry.
                runOnUiThread {
                    consent.launch(
                        IntentSenderRequest.Builder(e.userAction.actionIntent.intentSender).build(),
                    )
                }
                return@thread
            } catch (e: Exception) {
                false
            }
            runOnUiThread { done(moved) }
        }
    }

    private fun update(id: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return LegacyMove.move(this, id, MEMES_PATH)
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.RELATIVE_PATH, MEMES_PATH)
        }
        return contentResolver.update(uriFor(id), values, null, null) > 0
    }

    private fun done(moved: Boolean, cancelled: Boolean = false) {
        val id = mediaId
        if (id != null && moved) {
            MemeInbox.addMove(this, id, sourceFolder.ifEmpty { "Pictures/" }, MEMES_PATH)
            MemeInbox.addLabel(this, id, true)
            Toast.makeText(this, R.string.meme_inbox_moved, Toast.LENGTH_SHORT).show()
        } else if (id != null && !cancelled) {
            // Still a meme, even if the move failed; the app can move it later.
            MemeInbox.addLabel(this, id, true)
            Toast.makeText(this, R.string.meme_inbox_move_failed, Toast.LENGTH_SHORT).show()
        }
        finish()
    }

    companion object {
        const val MEMES_PATH = "Pictures/Memes/"

        fun uriFor(id: String): Uri =
            ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id.toLong())

        fun relativePath(context: Context, id: String): String? {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return LegacyMove.relativePath(context, id)
            return try {
                context.contentResolver.query(
                    uriFor(id),
                    arrayOf(MediaStore.MediaColumns.RELATIVE_PATH),
                    null,
                    null,
                    null,
                )?.use { if (it.moveToFirst()) it.getString(0) else null }
            } catch (e: Exception) {
                null
            }
        }
    }
}

/** File-system moves for Android 9 and older (no RELATIVE_PATH). */
internal object LegacyMove {
    @Suppress("DEPRECATION")
    private fun dataPath(context: Context, id: String): String? = try {
        context.contentResolver.query(
            MemeActionActivity.uriFor(id),
            arrayOf(MediaStore.MediaColumns.DATA),
            null,
            null,
            null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null }
    } catch (e: Exception) {
        null
    }

    @Suppress("DEPRECATION")
    fun relativePath(context: Context, id: String): String? {
        val path = dataPath(context, id) ?: return null
        val root = android.os.Environment.getExternalStorageDirectory().path
        val parent = java.io.File(path).parent ?: return null
        return parent.removePrefix(root).trim('/') + "/"
    }

    @Suppress("DEPRECATION")
    fun move(context: Context, id: String, target: String): Boolean {
        val from = java.io.File(dataPath(context, id) ?: return false)
        val folder = java.io.File(android.os.Environment.getExternalStorageDirectory(), target)
        if (!folder.exists() && !folder.mkdirs()) return false
        var to = java.io.File(folder, from.name)
        var index = 1
        while (to.exists()) {
            to = java.io.File(folder, "${from.nameWithoutExtension} ($index).${from.extension}")
            index++
        }
        if (!from.renameTo(to)) return false
        android.media.MediaScannerConnection.scanFile(context, arrayOf(from.path, to.path), null, null)
        return true
    }
}
