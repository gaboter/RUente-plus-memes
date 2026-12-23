package io.ente.photos.memes

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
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
            done(null, cancelled = true)
        }
    }

    /** A copy waiting for the user to allow deleting its original. */
    private var copy: MediaStoreMove.Outcome? = null
    private val deleteConsent = registerForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult(),
    ) { result ->
        val outcome = copy
        if (result.resultCode == Activity.RESULT_OK) {
            done(outcome?.id)
        } else {
            val app = applicationContext
            if (outcome != null) thread { MediaStoreMove.discard(app, outcome.id) }
            done(null, cancelled = true)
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
                done(null)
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
                null
            }
            runOnUiThread { finishMove(moved) }
        }
    }

    private fun update(id: String): MediaStoreMove.Outcome? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return if (LegacyMove.move(this, id, MEMES_PATH)) MediaStoreMove.Outcome(id) else null
        }
        return MediaStoreMove.move(this, id, uriFor(id), MEMES_PATH)
    }

    private fun finishMove(outcome: MediaStoreMove.Outcome?) {
        val leftover = outcome?.leftover
        if (leftover == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            done(outcome?.id)
            return
        }
        copy = outcome
        val request = MediaStore.createDeleteRequest(contentResolver, listOf(leftover))
        deleteConsent.launch(IntentSenderRequest.Builder(request.intentSender).build())
    }

    /** [movedId] is the picture's id after the move, null if it stayed. */
    private fun done(movedId: String?, cancelled: Boolean = false) {
        if (movedId != null) {
            MemeInbox.addMove(this, movedId, sourceFolder.ifEmpty { "Pictures/" }, MEMES_PATH)
            MemeInbox.addLabel(this, movedId, true)
            Toast.makeText(this, R.string.meme_inbox_moved, Toast.LENGTH_SHORT).show()
        } else if (!cancelled) {
            // Still a meme, even if the move failed: "Collect" offers it.
            mediaId?.let { MemeInbox.addLabel(this, it, true) }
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
