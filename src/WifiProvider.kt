package local.go7.sleepwifi

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Binder
import android.os.Bundle
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** The IPC protocol carries one command and a boolean result. No reading data. */
class WifiProvider : ContentProvider() {
    override fun onCreate() = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val ctx = checkNotNull(context).applicationContext
        if (callingPackage != READER || !paired(ctx)) {
            throw SecurityException("Only paired KOReader may call this provider")
        }
        // "expire" is internal to the non-exported alarm receiver.
        val known = when (method) {
            "sleeping", "ready", "off", "restore", "enter", "leave", "delay",
            "sync_begin", "sync_held", "sync_end",
            "sleep_borrow", "sleep_active", "sleep_finish",
            "auto_pull", "show_conflicts", "close_push", "changing", "temporary", "demand", "borrow", "finish", "enable", "disable", "toggle" -> true
            else -> false
        }
        require(known && arg == null && extras == null) { "Invalid command" }
        val token = Binder.clearCallingIdentity()
        return try {
            Bundle().apply { putBoolean("ok", execute(ctx, method, 0)) }
        } finally {
            Binder.restoreCallingIdentity(token)
        }
    }

    override fun getType(uri: Uri): String? = null
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0

    companion object {
        private const val READER = "org.koreader.launcher"
        private const val CERT = "fd492a4fe001f17058b826da4358a1dceac38d26686f342522c5a497bcd4dccc"

        fun paired(ctx: Context): Boolean {
            val cert = ByteArray(32) { CERT.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
            return ctx.packageManager.hasSigningCertificate(READER, cert, PackageManager.CERT_INPUT_SHA256)
        }

        fun prefs(ctx: Context): SharedPreferences = ctx.getSharedPreferences("wifi", Context.MODE_PRIVATE)
        private fun time() = SimpleDateFormat("HH:mm:ss", Locale.ROOT).format(Date())

        private val hold = SyncHold()

        private var session = 0L
        private var service: SyncService? = null

        private fun releaseCpu(reason: String) {
            val running = service
            session = 0L
            service = null
            val ms = hold.end(SystemClock.elapsedRealtime())
            if (ms != null) Log.i(SleepTimer.TAG, "CPU release reason=$reason duration_ms=$ms")
            running?.finishSession()
        }

        // Generation checks prevent a delayed start or destruction from
        // reviving or tearing down the next transfer after a rapid wake.
        @Synchronized
        fun stopSession(token: Long, reason: String) {
            if (token != 0L && token == session) {
                service = null
                releaseCpu(reason)
            }
        }

        @Synchronized
        fun activate(owner: SyncService, token: Long): Boolean {
            if (token == 0L || token != session) return false
            val power = owner.getSystemService(PowerManager::class.java)
            val now = SystemClock.elapsedRealtime()
            val eligible = power != null && !power.isInteractive && now - token < 2000 &&
                prefs(owner).getBoolean("enabled", false)
            val ok = hold.begin(now, eligible) { cpuLock(checkNotNull(power)) }
            Log.i(SleepTimer.TAG, "CPU acquire held=$ok foreground=true")
            if (ok) service = owner else session = 0L
            return ok
        }

        private fun cpuLock(power: PowerManager): SyncHold.Lock {
            val lock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "GO7Cover:SleepSync")
            lock.setReferenceCounted(false)
            return object : SyncHold.Lock {
                override fun acquire(timeoutMs: Long) = lock.acquire(timeoutMs)
                override fun held() = lock.isHeld
                override fun release() = lock.release()
            }
        }

        // Serialize Binder, UI and timer requests that update the same preferences.
        @Synchronized
        fun execute(ctx: Context, command: String, deadline: Long): Boolean {
            if (command == "sync_end" || command == "leave" || command == "enter") {
                releaseCpu(command)
                if (command == "sync_end") return true
            }
            val pref = prefs(ctx)
            val wifi = ctx.getSystemService(WifiManager::class.java) ?: return false
            val power = ctx.getSystemService(PowerManager::class.java) ?: return false
            val boot = Settings.Global.getInt(ctx.contentResolver, Settings.Global.BOOT_COUNT, -1)
            if (boot < 0) return false
            val port = object : DemandPolicy.Port {
                override fun allowed() = pref.getBoolean("enabled", false)
                override fun awake() = power.isInteractive
                override fun on() = wifi.wifiState == WifiManager.WIFI_STATE_ENABLED
                override fun disabled() = wifi.wifiState == WifiManager.WIFI_STATE_DISABLED
                override fun temporary() = pref.getBoolean("temporary", false) &&
                    pref.getInt("dueBoot", -1) == boot
                override fun sleepEnabled() = pref.getBoolean("sleep_wifi", false)
                override fun arm(sleep: Boolean) = SleepTimer.schedule(ctx, pref, boot, temporary = true, sleep = sleep)
                override fun clear() = SleepTimer.cancel(ctx, pref)
                override fun owned() = pref.getInt("boot", -1) == boot
                override fun remember(value: Boolean) = pref.edit().putInt("boot", if (value) boot else -1).commit()
                @Suppress("DEPRECATION")
                override fun request(on: Boolean) = try {
                    wifi.setWifiEnabled(on)
                } catch (e: RuntimeException) {
                    false
                }
            }

            val demand = pref.getBoolean("demand", true)
            fun sleepLoan() = port.temporary() && pref.getBoolean("sleepLoan", false)
            fun finish(): Boolean {
                val temporary = port.temporary()
                val sleep = sleepLoan()
                val ok = DemandPolicy.finish(port)
                if (sleep) {
                    val note = if (ok) "  Временный Wi-Fi. Запрос отключения принят" else "  Проверьте отключение Wi-Fi"
                    pref.edit().putString("off", time() + note).remove("wake").commit()
                }
                Log.i(SleepTimer.TAG, "finish temporary=$temporary ok=$ok")
                return ok
            }
            when (command) {
                "sync_begin" -> {
                    val eligible = port.allowed() && !port.awake() && !port.owned() &&
                        !port.temporary() && (port.on() || port.sleepEnabled())
                    if (!eligible || session != 0L) return false
                    session = SystemClock.elapsedRealtime()
                    try {
                        val intent = Intent(ctx, SyncService::class.java).putExtra("session", session)
                        if (ctx.startForegroundService(intent) != null) return true
                    } catch (_: RuntimeException) {
                        Log.w(SleepTimer.TAG, "cannot start sleep service")
                    }
                    session = 0L
                    return false
                }
                "sync_held" -> return port.allowed() && !port.awake() && hold.active(SystemClock.elapsedRealtime())
                "close_push" -> return port.allowed() && pref.getBoolean("close_push", false)
                "auto_pull" -> return port.allowed() && port.awake() && pref.getBoolean("auto_pull", false)
                "show_conflicts" -> return port.allowed() && port.awake() &&
                    pref.getBoolean("auto_pull", false) && pref.getBoolean("show_conflicts", true)
                "changing" -> return port.allowed() && when (wifi.wifiState) {
                    WifiManager.WIFI_STATE_ENABLING, WifiManager.WIFI_STATE_DISABLING -> true
                    else -> false
                }
                "temporary" -> return port.temporary()
                "demand" -> return port.allowed() && demand
                "finish" -> return !sleepLoan() && finish()
                "sleep_finish" -> return !sleepLoan() || finish()
                "sleep_active" -> return sleepLoan() && port.allowed() && port.sleepEnabled() &&
                    !port.awake() && SystemClock.elapsedRealtime() < pref.getLong("due", 0)
                "sleep_borrow", "borrow", "enable", "disable", "toggle" -> {
                    if (command == "borrow" && !demand) return false
                    val ok = DemandPolicy.start(port, command)
                    Log.i(SleepTimer.TAG, "$command temporary=${port.temporary()} ok=$ok")
                    return ok
                }
                "leave", "enter" -> {
                    val enter = command == "enter"
                    if (enter && (!port.awake() || !port.allowed())) return false
                    if (port.temporary() && !finish()) return false
                    SleepTimer.cancel(ctx, pref)
                    return SleepTimer.book(ctx, enter)
                }
                "delay" -> return !port.temporary() && RadioPolicy.run(port, "sleeping") && !port.owned() &&
                    SleepTimer.schedule(ctx, pref, boot)
            }
            // A sleep operation must never acquire a manual connection for wake-up.
            val expired = command == "expire"
            if (!expired && port.temporary() && command != "ready") return false
            if (expired) {
                val current = RadioPolicy.current(
                    deadline, pref.getLong("due", 0), pref.getInt("dueBoot", -1),
                    boot, SystemClock.elapsedRealtime()
                )
                if (!current) return false
                if (sleepLoan()) releaseCpu("alarm")
                if (port.temporary()) return finish()
                pref.edit().remove("due").remove("dueBoot").remove("temporary").remove("sleepLoan").commit()
                if (port.owned() || !RadioPolicy.run(port, "sleeping")) return false
            }
            val op = if (expired) "off" else command
            if (op == "off" || (op == "restore" && port.awake())) SleepTimer.cancel(ctx, pref)
            val previous = port.owned()
            val wasOff = wifi.wifiState == WifiManager.WIFI_STATE_DISABLED
            val ok = RadioPolicy.run(port, op)
            if (op == "off") {
                Log.i(SleepTimer.TAG, (if (expired) "delayed" else "immediate") + " off=" + ok)
                val note = if (ok) "  Запрос отключения принят" else "  Отключение отклонено"
                val delay = if (expired) "  Через 15 с." else ""
                pref.edit().putString("off", time() + delay + note).remove("wake").commit()
            } else if (op == "restore" && previous) {
                var note = if (wasOff) "  Wi-Fi был выключен" else "  Отключение не подтверждено"
                if (!ok) note += ". Проверьте сеть"
                pref.edit().putString("wake", time() + note).commit()
            }
            return ok
        }
    }
}
