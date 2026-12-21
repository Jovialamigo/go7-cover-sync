package local.go7.sleepwifi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log

/** A cached UID can report isHeld=true while Android disables its lock.
 * Promote only for the lifetime of a single, bounded sleep transfer. */
class SyncService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var current = 0L
    private val expire = Runnable {
        WifiProvider.stopSession(current, "timeout")
        stopSelf()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getLongExtra("session", 0L) ?: 0L
        try {
            val channel = "sleep_sync"
            val manager = checkNotNull(getSystemService(NotificationManager::class.java))
            manager.createNotificationChannel(NotificationChannel(
                channel, "Синхронизация при засыпании", NotificationManager.IMPORTANCE_LOW
            ).apply { setSound(null, null); setShowBadge(false) })
            val notification = Notification.Builder(this, channel)
                .setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentTitle("GO7 Cover Sync")
                .setContentText("Сверка прогресса чтения")
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .build()
            startForeground(8, notification)
            if (WifiProvider.activate(this, token)) {
                current = token
                handler.removeCallbacks(expire)
                handler.postDelayed(expire, (token + SyncHold.LIMIT - SystemClock.elapsedRealtime()).coerceAtLeast(1L))
            } else stopSelfResult(startId)
        } catch (_: RuntimeException) {
            Log.w(SleepTimer.TAG, "sleep service unavailable")
            WifiProvider.stopSession(token, "rejected")
            stopSelfResult(startId)
        }
        return START_NOT_STICKY
    }

    fun finishSession() {
        handler.removeCallbacks(expire)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        WifiProvider.stopSession(current, "destroy")
        super.onDestroy()
    }
}
