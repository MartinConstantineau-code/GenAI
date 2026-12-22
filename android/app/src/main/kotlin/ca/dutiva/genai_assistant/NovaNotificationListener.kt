package ca.dutiva.genai_assistant

import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

/// Inbox triage: listens to other apps' notifications (special user
/// permission) and logs them into shared preferences. Nova batches them
/// into a digest inside the morning briefing — no notification is ever
/// blocked or altered, only summarized.
class NovaNotificationListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        // Skip Nova's own notifications and ongoing/foreground noise.
        if (sbn.packageName == packageName) return
        if (sbn.isOngoing) return
        val extras = sbn.notification.extras
        val title = extras.getCharSequence("android.title")?.toString() ?: return
        val text = extras.getCharSequence("android.text")?.toString() ?: ""
        val app = packageManager.getApplicationLabel(
            try {
                packageManager.getApplicationInfo(sbn.packageName, 0)
            } catch (_: Exception) {
                return
            },
        ).toString()
        try {
            val prefs = getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE,
            )
            val raw = prefs.getString(KEY, "[]") ?: "[]"
            val arr = JSONArray(raw)
            val entry = JSONObject()
            entry.put("app", app)
            entry.put("title", title.take(120))
            entry.put("text", text.take(200))
            entry.put("time", sbn.postTime)
            arr.put(entry)
            // Cap the log — the digest only needs the recent past.
            while (arr.length() > 200) arr.remove(0)
            prefs.edit().putString(KEY, arr.toString()).apply()
        } catch (_: Exception) {}
    }

    companion object {
        const val KEY = "flutter.notif_log"
    }
}
