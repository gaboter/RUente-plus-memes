package io.ente.photos.update

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import androidx.fragment.app.FragmentActivity
import io.ente.photos.MainActivity
import io.ente.photos.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Installs a downloaded Gallery Mem APK over the running app with
 * PackageInstaller. On Android 12+ an app may update itself without a
 * confirmation dialog; older versions show the system install prompt.
 *
 * Some firmwares (MIUI/HyperOS) reject a session install by an app that is
 * not a whitelisted store with "Permission denied". Then the APK is handed
 * to the system installer screen, which asks the user to confirm the update,
 * and later updates go there directly.
 */
class AppUpdater(private val activity: FragmentActivity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
            "canInstall" -> result.success(canInstall())
            "openInstallSettings" -> {
                activity.startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${activity.packageName}"),
                    ),
                )
                result.success(null)
            }
            "install" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("invalid_argument", "path is required", null)
                    return
                }
                executor.execute {
                    val error = try {
                        install(File(path))
                        null
                    } catch (e: Exception) {
                        e.message ?: e.toString()
                    }
                    activity.runOnUiThread {
                        if (error == null) result.success(null) else result.error("install_failed", error, null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun canInstall(): Boolean = activity.packageManager.canRequestPackageInstalls()

    private fun install(apk: File) {
        if (sessionBlocked(activity)) {
            openSystemInstaller(activity, apk)
            return
        }
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            .apply {
                setAppPackageName(activity.packageName)
                setSize(apk.length())
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
            }
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            apk.inputStream().use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            val statusIntent = PendingIntent.getBroadcast(
                activity,
                sessionId,
                Intent(activity, InstallResultReceiver::class.java)
                    .putExtra(EXTRA_APK_PATH, apk.absolutePath),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            )
            session.commit(statusIntent.intentSender)
        }
    }

    companion object {
        const val CHANNEL = "gallerymem/updater"
        const val EXTRA_APK_PATH = "gallerymem.apk_path"
        private const val PREFS = "gallerymem_updater"
        private const val KEY_SESSION_BLOCKED = "session_blocked"

        fun sessionBlocked(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_SESSION_BLOCKED, false)

        fun markSessionBlocked(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_SESSION_BLOCKED, true).apply()
        }

        /** Opens the system "Update this app?" screen for [apk]. */
        fun openSystemInstaller(context: Context, apk: File) {
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", apk)
            @Suppress("DEPRECATION")
            val intent = Intent(Intent.ACTION_INSTALL_PACKAGE)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            context.startActivity(intent)
        }
    }
}

/** Serves downloaded update APKs from the cache to the system installer. */
class UpdateFileProvider : FileProvider()

/** Receives the PackageInstaller status; shows the system prompt if needed. */
class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                confirm?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (confirm != null) context.startActivity(confirm)
            }
            PackageInstaller.STATUS_SUCCESS -> Unit // MY_PACKAGE_REPLACED notifies.
            PackageInstaller.STATUS_FAILURE_ABORTED -> Unit // Declined by the user.
            else -> if (!fallBackToSystemInstaller(context, intent)) UpdateNotifier.show(
                context,
                context.getString(R.string.update_failed_title),
                intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                    ?: context.getString(R.string.update_failed_body),
            )
        }
    }

    private fun fallBackToSystemInstaller(context: Context, intent: Intent): Boolean {
        val apk = intent.getStringExtra(AppUpdater.EXTRA_APK_PATH)?.let(::File)
        if (apk == null || !apk.exists()) return false
        return try {
            AppUpdater.openSystemInstaller(context, apk)
            AppUpdater.markSessionBlocked(context)
            true
        } catch (e: Exception) {
            false
        }
    }
}

/** After the app replaced itself, offer to open the new version. */
class PackageReplacedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        UpdateNotifier.show(
            context,
            context.getString(R.string.update_done_title),
            context.getString(R.string.update_done_body),
        )
    }
}

internal object UpdateNotifier {
    private const val CHANNEL_ID = "app_updates"
    private const val NOTIFICATION_ID = 0x75706474 // "updt"

    fun show(context: Context, title: String, body: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        context.getString(R.string.update_channel),
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ),
                )
            }
        }
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.notification_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            // Notifications not allowed.
        }
    }
}
