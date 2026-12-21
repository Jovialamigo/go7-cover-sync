package local.go7.sleepwifi

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.SystemClock
import android.util.Log

/** One private deadline for sleep or an abandoned temporary connection. No service or polling. */
class SleepTimer : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION) {
            WifiProvider.execute(context.applicationContext, "expire", intent.getLongExtra(DEADLINE, 0))
        }
    }

    companion object {
        const val TAG = "Go7Cover"
        private const val ACTION = "local.go7.sleepwifi.EXPIRE"
        private const val ONYX = "onyx.action.pm.set.lowwork.wifi.timeout"
        private const val DEADLINE = "deadline"
        private const val DELAY_MS = 15_000L
        private const val TEMPORARY_MS = 60_000L

        // This broadcast changes only the runtime policy. The persisted default stays -1.
        fun book(ctx: Context, active: Boolean): Boolean {
            if (Build.MODEL != "Go7" || !"ONYX".equals(Build.MANUFACTURER, true)) return false
            return try {
                ctx.sendBroadcast(
                    Intent(ONYX).setPackage("android")
                        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY)
                        .putExtra("args_timeout", if (active) 0L else -1L)
                )
                Log.i(TAG, if (active) "reader foreground" else "native sleep")
                true
            } catch (e: RuntimeException) {
                Log.w(TAG, "ONYX mode refused")
                false
            }
        }

        private fun alarm(ctx: Context, deadline: Long, flags: Int): PendingIntent? {
            val intent = Intent(ctx, SleepTimer::class.java).setAction(ACTION).putExtra(DEADLINE, deadline)
            return PendingIntent.getBroadcast(ctx, 15, intent, flags or PendingIntent.FLAG_IMMUTABLE)
        }

        fun cancel(ctx: Context, pref: SharedPreferences) {
            if (!pref.contains("due")) return
            pref.edit().remove("due").remove("dueBoot").remove("temporary").remove("sleepLoan").commit()
            alarm(ctx, 0, PendingIntent.FLAG_NO_CREATE)?.let {
                ctx.getSystemService(AlarmManager::class.java)?.cancel(it)
                it.cancel()
            }
            Log.i(TAG, "deadline cancelled")
        }

        fun schedule(ctx: Context, pref: SharedPreferences, boot: Int, temporary: Boolean = false, sleep: Boolean = false): Boolean {
            cancel(ctx, pref)
            val delay = if (temporary) TEMPORARY_MS else DELAY_MS
            val deadline = SystemClock.elapsedRealtime() + delay
            if (!pref.edit().putLong("due", deadline).putInt("dueBoot", boot)
                    .putBoolean("temporary", temporary).putBoolean("sleepLoan", sleep).commit()) return false
            return try {
                val manager = checkNotNull(ctx.getSystemService(AlarmManager::class.java))
                val pending = checkNotNull(alarm(ctx, deadline, PendingIntent.FLAG_CANCEL_CURRENT))
                manager.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, deadline, pending)
                Log.i(TAG, "deadline armed $delay ms")
                true
            } catch (e: RuntimeException) {
                cancel(ctx, pref)
                Log.w(TAG, "deadline rejected")
                false
            }
        }
    }
}
