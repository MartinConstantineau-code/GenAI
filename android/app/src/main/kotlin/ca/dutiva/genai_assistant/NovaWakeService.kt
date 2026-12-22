package ca.dutiva.genai_assistant

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/// Foreground service that keeps the process (and its microphone access)
/// alive while the always-on wake word listener runs with the screen off.
/// The actual keyword spotting happens in Dart inside the existing Flutter
/// engine — this service only provides the foreground priority and mic
/// entitlement Android 12+ requires. It dies with the app process and
/// does not restart itself: wake word coverage is best-effort, not a
/// system-level guarantee.
class NovaWakeService : Service() {

    companion object {
        const val CHANNEL_ID = "nova_wakeword"
        const val NOTIF_ID = 7100
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val mgr = getSystemService(NotificationManager::class.java)
        mgr.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Wake word",
                NotificationManager.IMPORTANCE_MIN,
            ).apply { setShowBadge(false) },
        )
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this,
            1,
            Intent(this, NovaWakeService::class.java).setAction("stop"),
            PendingIntent.FLAG_IMMUTABLE,
        )
        if (intent?.action == "stop") {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val notif = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Nova is listening")
            .setContentText("Say \u201chey Nova\u201d — tap to open, or stop listening")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(open)
            .addAction(
                Notification.Action.Builder(null, "Stop", stop).build(),
            )
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                NOTIF_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            )
        } else {
            startForeground(NOTIF_ID, notif)
        }
        return START_STICKY
    }
}
