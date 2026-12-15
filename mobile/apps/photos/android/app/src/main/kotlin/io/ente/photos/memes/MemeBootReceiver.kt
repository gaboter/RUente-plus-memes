package io.ente.photos.memes

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Content-trigger jobs do not survive a reboot; re-arm the watcher. */
class MemeBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            DownloadWatcher.ensureScheduled(context)
        }
    }
}
