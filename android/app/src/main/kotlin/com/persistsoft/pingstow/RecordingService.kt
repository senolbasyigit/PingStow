package com.persistsoft.pingstow

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder

/** Keep the user-initiated recording session visible and interruptible. */
class RecordingService : Service() {
    companion object {
        private const val CHANNEL = "recording"
        private const val STOP = "com.persistsoft.pingstow.PAUSE"
        var visible = false
        var running = false
            private set

        fun preferred(c: Context) = Archive.prefs(c).getBoolean("foreground", true)
        private fun needed(c: Context) = Archive.active(c) && preferred(c) && Archive.connected

        // Android restricts foreground-service starts from the background.
        fun sync(c: Context) {
            val intent = Intent(c, RecordingService::class.java)
            if (!needed(c)) {
                c.stopService(intent)
            } else if (visible && !running) {
                try {
                    if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(intent)
                    else c.startService(intent)
                } catch (_: IllegalStateException) {
                    Archive.signal()
                } catch (_: SecurityException) {
                    Archive.signal()
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            Archive.enable(this,false)
            Archive.signal()
        }
        if (!needed(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL, "Arka planda kayıt", NotificationManager.IMPORTANCE_LOW
            ).apply { setShowBadge(false) })
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        val immutable = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), immutable)
        val pause = PendingIntent.getService(this, 1,
            Intent(this, RecordingService::class.java).setAction(STOP), immutable)
        val notification = builder.setSmallIcon(R.drawable.ic_recording)
            .setContentTitle("PingStow kayıt yapıyor")
            .setContentText("Bildirimler bu cihazda saklanıyor.")
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .addAction(Notification.Action.Builder(null, "Kaydı durdur", pause).build())
            .build()
        try {
            startForeground(41, notification)
            running = true
            Archive.signal()
        } catch (_: RuntimeException) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        Archive.signal()
        super.onDestroy()
    }
}

