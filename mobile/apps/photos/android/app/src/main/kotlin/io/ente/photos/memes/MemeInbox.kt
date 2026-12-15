package io.ente.photos.memes

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * State shared between the download watcher, the notification actions and the
 * Flutter app. Answers and moves made from the notification shade are queued
 * here until the app imports them (labels for training, journal for undo).
 */
object MemeInbox {
    private const val PREFS = "gallerymem_memes"
    private const val KEY_ENABLED = "download_watch_enabled"
    private const val KEY_LAST_SEEN_ID = "last_seen_image_id"
    private const val KEY_LABELS = "pending_labels"
    private const val KEY_MOVES = "pending_moves"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun isWatchEnabled(context: Context): Boolean = prefs(context).getBoolean(KEY_ENABLED, false)

    fun setWatchEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    fun lastSeenId(context: Context): Long = prefs(context).getLong(KEY_LAST_SEEN_ID, -1)

    fun setLastSeenId(context: Context, id: Long) {
        prefs(context).edit().putLong(KEY_LAST_SEEN_ID, id).apply()
    }

    @Synchronized
    fun addLabel(context: Context, id: String, isMeme: Boolean) {
        val prefs = prefs(context)
        val labels = JSONObject(prefs.getString(KEY_LABELS, "{}") ?: "{}")
        labels.put(id, isMeme)
        prefs.edit().putString(KEY_LABELS, labels.toString()).apply()
    }

    @Synchronized
    fun addMove(context: Context, id: String, from: String, to: String) {
        val prefs = prefs(context)
        val moves = JSONArray(prefs.getString(KEY_MOVES, "[]") ?: "[]")
        moves.put(
            JSONObject()
                .put("id", id)
                .put("from", from)
                .put("to", to)
                .put("time", System.currentTimeMillis()),
        )
        prefs.edit().putString(KEY_MOVES, moves.toString()).apply()
    }

    /** Returns everything queued so far and clears the queue. */
    @Synchronized
    fun take(context: Context): Map<String, Any> {
        val prefs = prefs(context)
        val labels = JSONObject(prefs.getString(KEY_LABELS, "{}") ?: "{}")
        val moves = JSONArray(prefs.getString(KEY_MOVES, "[]") ?: "[]")
        prefs.edit().remove(KEY_LABELS).remove(KEY_MOVES).apply()
        val labelMap = labels.keys().asSequence().associateWith { labels.getBoolean(it) }
        val moveList = (0 until moves.length()).map { index ->
            val move = moves.getJSONObject(index)
            mapOf(
                "id" to move.getString("id"),
                "from" to move.getString("from"),
                "to" to move.getString("to"),
                "time" to move.getLong("time"),
            )
        }
        return mapOf("labels" to labelMap, "moves" to moveList)
    }
}
