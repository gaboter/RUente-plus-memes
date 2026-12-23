package io.ente.photos.memes

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.File

/**
 * Moves one media file on Android 10+ after the user granted write access.
 *
 * Normally only RELATIVE_PATH changes and the file keeps its MediaStore id.
 * Files in another app's `Android/media/<package>` folder (Telegram Images)
 * cannot leave it that way, so those are copied and the original is deleted;
 * the copy has a new id.
 */
object MediaStoreMove {
    private const val TAG = "MediaStoreMove"

    @Volatile
    private var lastError: String? = null

    /** Why the last move failed, once; null if it did not. */
    fun takeError(): String? = lastError.also { lastError = null }

    fun noteError(step: String, e: Exception) {
        lastError = "$step: ${e.javaClass.simpleName}: ${e.message}"
    }

    /** [id] is where the file lives now; [leftover] still has to be deleted. */
    data class Outcome(val id: String, val leftover: Uri? = null)

    /** Item uri in the images or the video collection, as fits the file. */
    fun uriFor(context: Context, id: String): Uri {
        val isVideo = try {
            context.contentResolver.query(
                ContentUris.withAppendedId(MediaStore.Files.getContentUri("external"), id.toLong()),
                arrayOf(MediaStore.Files.FileColumns.MEDIA_TYPE),
                null,
                null,
                null,
            )?.use {
                it.moveToFirst() &&
                    it.getInt(0) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
            } ?: false
        } catch (e: Exception) {
            false
        }
        val collection = if (isVideo) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        return ContentUris.withAppendedId(collection, id.toLong())
    }

    /** Throws [SecurityException] when access is missing; null on failure. */
    @RequiresApi(Build.VERSION_CODES.Q)
    fun move(context: Context, id: String, uri: Uri, target: String): Outcome? {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.RELATIVE_PATH, target)
        }
        try {
            if (context.contentResolver.update(uri, values, null, null) > 0) return Outcome(id)
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) throw e
            Log.w(TAG, "In-place move refused, copying instead", e)
        } catch (e: Exception) {
            Log.w(TAG, "In-place move refused, copying instead", e)
        }
        val copy = copy(context, uri, target) ?: return null
        val deleted = try {
            context.contentResolver.delete(uri, null, null) > 0
        } catch (e: Exception) {
            Log.w(TAG, "The original needs a separate delete request", e)
            false
        }
        return Outcome(ContentUris.parseId(copy).toString(), if (deleted) null else uri)
    }

    /** Removes a copy whose original could not be deleted. */
    fun discard(context: Context, id: String) {
        try {
            context.contentResolver.delete(uriFor(context, id), null, null)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to remove an unfinished copy", e)
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun copy(context: Context, source: Uri, target: String): Uri? {
        val resolver = context.contentResolver
        var modified = 0L
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.RELATIVE_PATH, target)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val found = resolver.query(
            source,
            arrayOf(
                MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.MIME_TYPE,
                MediaStore.MediaColumns.DATE_TAKEN,
                MediaStore.MediaColumns.DATE_MODIFIED,
            ),
            null,
            null,
            null,
        )?.use {
            if (!it.moveToFirst()) return@use false
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, it.getString(0))
            values.put(MediaStore.MediaColumns.MIME_TYPE, it.getString(1))
            if (!it.isNull(2)) values.put(MediaStore.MediaColumns.DATE_TAKEN, it.getLong(2))
            modified = it.getLong(3) * 1000
            true
        } ?: false
        if (!found) return null

        val isVideo = source.path.orEmpty().contains("/video/")
        val collection = if (isVideo) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }
        var copy: Uri? = null
        try {
            copy = resolver.insert(collection, values) ?: return null
            val expected = resolver.openFileDescriptor(source, "r")!!.use { it.statSize }
            val written = openOriginal(context, source).use { input ->
                resolver.openOutputStream(copy, "w")!!.use { input.copyTo(it) }
            }
            check(expected < 0 || written == expected) { "Copied $written of $expected bytes" }
            keepDate(context, copy, modified)
            val publish = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            check(resolver.update(copy, publish, null, null) > 0) { "Copy was not published" }
            return copy
        } catch (e: Exception) {
            Log.w(TAG, "Copying failed", e)
            noteError("copy to $target", e)
            copy?.let {
                try {
                    resolver.delete(it, null, null)
                } catch (_: Exception) {
                }
            }
            return null
        }
    }

    /** The unredacted file (with its location) when Android allows it. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun openOriginal(context: Context, source: Uri) = try {
        context.contentResolver.openInputStream(MediaStore.setRequireOriginal(source))!!
    } catch (e: Exception) {
        context.contentResolver.openInputStream(source)!!
    }

    /** Keeps the picture at its place in the timeline. */
    @Suppress("DEPRECATION")
    private fun keepDate(context: Context, copy: Uri, modified: Long) {
        if (modified <= 0) return
        try {
            context.contentResolver.query(
                copy,
                arrayOf(MediaStore.MediaColumns.DATA),
                null,
                null,
                null,
            )?.use { if (it.moveToFirst()) File(it.getString(0)).setLastModified(modified) }
        } catch (e: Exception) {
            Log.w(TAG, "Could not keep the file date", e)
        }
    }
}
