package local.go7.sleepwifi

/** Only a transition from DISABLED can start a temporary connection.
 * The alarm is persisted before asking Android to change the radio. */
object DemandPolicy {
    interface Port : RadioPolicy.Port {
        fun disabled(): Boolean
        fun temporary(): Boolean
        fun sleepEnabled(): Boolean
        fun arm(sleep: Boolean): Boolean
        fun clear()
    }

    fun finish(p: Port): Boolean {
        if (!p.temporary()) return true
        // Disabling while the adapter is still coming up is intentional.
        if (!p.request(false)) return false
        p.clear()
        return true
    }

    fun start(p: Port, action: String): Boolean {
        val sleep = action == "sleep_borrow"
        fun permitted() = p.allowed() && (if (sleep) !p.awake() && p.sleepEnabled() else p.awake())
        if (!permitted() || p.temporary() || p.owned()) return false
        val on = p.on()
        // Never turn an existing connection into one that must stay off on wake.
        if (sleep && on) return false
        if (!on && !p.disabled()) return false // changing state or unknown
        val target = when (action) {
            "borrow", "sleep_borrow", "enable" -> true
            "disable" -> false
            "toggle" -> !on
            else -> return false
        }
        if (on == target) return true
        val temporary = sleep || action == "borrow"
        if (temporary && !p.arm(sleep)) return false
        var accepted = false
        try {
            accepted = permitted() && (!sleep || p.disabled()) && p.request(target)
            return accepted
        } finally {
            if (temporary && !accepted) p.clear()
        }
    }
}
