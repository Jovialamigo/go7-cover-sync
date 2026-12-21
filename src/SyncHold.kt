package local.go7.sleepwifi

/** Serialized by WifiProvider.execute. One bounded hold per sleep operation. */
class SyncHold {
    interface Lock {
        fun acquire(timeoutMs: Long)
        fun held(): Boolean
        fun release()
    }

    private var lock: Lock? = null
    private var started = 0L

    // 15 s to connect, three 12 s worker limits, 1 s retry gap and 3 s margin.
    companion object { const val LIMIT = 55_000L }

    fun active(now: Long): Boolean =
        lock?.held() == true && now - started in 0 until LIMIT

    fun begin(now: Long, eligible: Boolean, create: () -> Lock): Boolean {
        if (!eligible || lock?.held() == true) return false
        lock = null
        return try {
            val next = create()
            lock = next
            started = now
            next.acquire(LIMIT)
            if (next.held()) true else {
                end(now)
                false
            }
        } catch (_: RuntimeException) {
            end(now)
            false
        }
    }

    fun end(now: Long): Long? {
        val current = lock ?: return null
        lock = null
        if (current.held()) current.release()
        return now - started
    }
}
