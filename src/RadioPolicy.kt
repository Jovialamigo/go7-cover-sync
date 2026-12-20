package local.go7.sleepwifi

/** Only restore Wi-Fi if this helper switched it off during the same boot. */
object RadioPolicy {
    interface Port {
        fun allowed(): Boolean
        fun awake(): Boolean
        fun on(): Boolean
        fun owned(): Boolean
        fun remember(value: Boolean): Boolean
        fun request(on: Boolean): Boolean
    }

    @JvmStatic
    fun current(token: Long, due: Long, scheduledBoot: Int, boot: Int, now: Long) =
        token > 0 && token == due && scheduledBoot == boot && boot >= 0 && now >= due

    @JvmStatic
    fun run(p: Port, op: String): Boolean {
        when (op) {
            "ready" -> return p.allowed() && p.awake() && p.on()
            "sleeping" -> return p.allowed() && !p.awake() && p.on()
            "restore" -> return p.owned() && p.awake() && (p.on() || p.request(true)) && p.remember(false)
            "off" -> if (!p.allowed() || p.awake() || !p.on() || !p.remember(true)) return false
            else -> return false
        }
        // A wake can occur between committing ownership and requesting the change.
        var accepted = false
        try {
            accepted = !p.awake() && p.request(false)
            return accepted
        } finally {
            if (!accepted) p.remember(false)
        }
    }
}
