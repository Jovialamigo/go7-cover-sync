package local.go7.sleepwifi

private class Radio(var up: Boolean) : DemandPolicy.Port {
    var enabled = true
    var interactive = true
    var pending = false
    var saved = false
    var changing = false
    var alarmOK = true
    var accepted = true
    var requests = 0
    override fun allowed() = enabled
    override fun awake() = interactive
    override fun on() = up
    override fun disabled() = !up && !changing
    override fun temporary() = pending
    override fun owned() = saved
    var canSleep = false
    var wakeDuringArm = false
    var sleepLoan = false
    override fun sleepEnabled() = canSleep
    override fun arm(sleep: Boolean): Boolean {
        sleepLoan = sleep
        pending = alarmOK
        if (wakeDuringArm) interactive = true
        return pending
    }
    override fun clear() { pending = false }
    override fun remember(value: Boolean): Boolean { saved = value; return true }
    override fun request(on: Boolean): Boolean {
        requests++
        if (accepted) up = on
        return accepted
    }
}
fun main() {
    val r = Radio(false)
    fun act(cmd: String) = DemandPolicy.start(r, cmd)
    check(act("borrow") && r.up && r.pending)
    check(!act("borrow") && !act("toggle"))
    r.interactive = false
    check(DemandPolicy.finish(r) && !r.up && !r.pending)
    check(!act("enable") && !act("borrow"))
    r.interactive = true
    check(act("enable") && r.up)
    check(act("borrow") && !r.pending)
    check(DemandPolicy.finish(r) && r.up && r.requests == 3)
    check(act("toggle") && !r.up)
    check(act("disable") && r.requests == 4)
    r.saved = true
    check(!act("borrow"))
    r.saved = false
    r.enabled = false
    check(!act("enable"))
    r.enabled = true
    r.changing = true
    check(!act("borrow"))
    r.changing = false
    r.alarmOK = false
    check(!act("borrow") && !r.up && r.requests == 4)
    r.alarmOK = true
    r.accepted = false
    check(!act("borrow") && !r.pending)
    r.accepted = true
    check(act("borrow"))
    r.accepted = false
    check(!DemandPolicy.finish(r) && r.pending)
    r.accepted = true
    check(DemandPolicy.finish(r) && !r.up && !r.pending)
    println("ok demand radio policy")
    r.interactive = false
    check(!act("sleep_borrow"))
    r.canSleep = true
    r.interactive = true
    check(!act("sleep_borrow"))
    r.interactive = false
    r.up = true
    check(!act("sleep_borrow") && !r.pending && r.up)
    r.up = false
    r.changing = true
    check(!act("sleep_borrow"))
    r.changing = false
    r.wakeDuringArm = true
    check(!act("sleep_borrow") && !r.pending && !r.up)
    r.wakeDuringArm = false
    r.interactive = false
    r.enabled = false
    check(!act("sleep_borrow"))
    r.enabled = true
    r.accepted = false
    check(!act("sleep_borrow") && !r.pending)
    r.accepted = true
    r.alarmOK = false
    check(!act("sleep_borrow") && !r.pending)
    r.alarmOK = true
    check(act("sleep_borrow") && r.sleepLoan && r.pending && !r.saved && r.up)
    check(!act("sleep_borrow"))
    r.interactive = true
    r.canSleep = false
    check(DemandPolicy.finish(r) && !r.up && !r.pending && !r.saved)
    check(!RadioPolicy.run(r, "restore") && !r.up)
    println("ok sleep Wi-Fi policy")
}
