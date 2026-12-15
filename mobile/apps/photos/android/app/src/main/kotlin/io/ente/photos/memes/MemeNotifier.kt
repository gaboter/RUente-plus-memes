package io.ente.photos.memes

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.ente.photos.MainActivity
import io.ente.photos.R

/** Builds the "Is this a meme?" notification with a preview and Yes/No. */
object MemeNotifier {
    private const val CHANNEL_ID = "meme_inbox"
    private const val GROUP = "io.ente.photos.memes.INBOX"

    const val EXTRA_ID = "media_id"
    const val EXTRA_NOTIFICATION_ID = "notification_id"
    const val ACTION_NO = "io.ente.photos.memes.NO"
    const val ACTION_DISMISSED = "io.ente.photos.memes.DISMISSED"

    fun notificationId(mediaId: String): Int = (mediaId.toLong() % Int.MAX_VALUE).toInt()

    fun ask(context: Context, mediaId: String, name: String, folder: String) {
        ensureChannel(context)
        val notificationId = notificationId(mediaId)
        val uri = ContentUris.withAppendedId(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            mediaId.toLong(),
        )
        val preview = thumbnail(context, mediaId)

        val yes = PendingIntent.getActivity(
            context,
            notificationId,
            Intent(context, MemeActionActivity::class.java)
                .putExtra(EXTRA_ID, mediaId)
                .putExtra(EXTRA_NOTIFICATION_ID, notificationId)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_HISTORY),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val no = answerIntent(context, ACTION_NO, mediaId, notificationId)
        val dismissed = answerIntent(context, ACTION_DISMISSED, mediaId, notificationId)
        val open = PendingIntent.getActivity(
            context,
            notificationId,
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "image/*")
                .setClass(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.notification_icon)
            .setContentTitle(context.getString(R.string.meme_inbox_question))
            .setContentText(if (folder.isNotEmpty()) "$folder/$name" else name)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
            .setGroup(GROUP)
            .setAutoCancel(true)
            .setContentIntent(open)
            .setDeleteIntent(dismissed)
            .addAction(0, context.getString(R.string.meme_inbox_yes), yes)
            .addAction(0, context.getString(R.string.meme_inbox_no), no)
        if (preview != null) {
            builder
                .setLargeIcon(preview)
                .setStyle(
                    NotificationCompat.BigPictureStyle()
                        .bigPicture(preview)
                        .bigLargeIcon(null as Bitmap?),
                )
        }
        try {
            NotificationManagerCompat.from(context).notify(notificationId, builder.build())
        } catch (e: SecurityException) {
            // Notifications are not allowed; nothing to ask.
        }
    }

    fun cancel(context: Context, notificationId: Int) {
        NotificationManagerCompat.from(context).cancel(notificationId)
    }

    private fun answerIntent(
        context: Context,
        action: String,
        mediaId: String,
        notificationId: Int,
    ): PendingIntent = PendingIntent.getBroadcast(
        context,
        notificationId,
        Intent(context, MemeAnswerReceiver::class.java)
            .setAction(action)
            .putExtra(EXTRA_ID, mediaId)
            .putExtra(EXTRA_NOTIFICATION_ID, notificationId),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun thumbnail(context: Context, mediaId: String): Bitmap? = try {
        val uri = ContentUris.withAppendedId(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            mediaId.toLong(),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            context.contentResolver.loadThumbnail(uri, Size(720, 720), null)
        } else {
            @Suppress("DEPRECATION")
            MediaStore.Images.Thumbnails.getThumbnail(
                context.contentResolver,
                mediaId.toLong(),
                MediaStore.Images.Thumbnails.MINI_KIND,
                null,
            )
        }
    } catch (e: Exception) {
        null
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.meme_inbox_channel),
                NotificationManager.IMPORTANCE_DEFAULT,
            ),
        )
    }
}

/** "No" and swipe-away both mean "not a meme": the file stays where it is. */
class MemeAnswerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val mediaId = intent.getStringExtra(MemeNotifier.EXTRA_ID) ?: return
        MemeInbox.addLabel(context, mediaId, false)
        if (intent.action == MemeNotifier.ACTION_NO) {
            MemeNotifier.cancel(
                context,
                intent.getIntExtra(MemeNotifier.EXTRA_NOTIFICATION_ID, 0),
            )
        }
    }
}
