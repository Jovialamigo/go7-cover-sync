package local.go7.sleepwifi

/** Only a transition from DISABLED can start a temporary connection.
 * The alarm is persisted before asking Android to change the radio. */
object DemandPolicy {
    interface Port : RadioPolicy.Port {
        fun disabled(): Boolean
        fun temporary(): Boolean
        fun arm(): Boolean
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
        if (!p.allowed() || !p.awake() || p.temporary() || p.owned()) return false
        val on = p.on()
        if (!on && !p.disabled()) return false // changing state or unknown
        val target = when (action) {
            "borrow", "enable" -> true
            "disable" -> false
            "toggle" -> !on
            else -> return false
        }
        if (on == target) return true
        val temporary = action == "borrow"
        if (temporary && !p.arm()) return false
        var accepted = false
        try {
            accepted = p.awake() && p.allowed() && p.request(target)
            return accepted
        } finally {
            if (temporary && !accepted) p.clear()
        }
    }
}
