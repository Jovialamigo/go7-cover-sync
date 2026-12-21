package local.go7.sleepwifi

private class TestLock : SyncHold.Lock {
    var live = false
    var releases = 0
    var failure = false
    override fun acquire(timeoutMs: Long) {
        check(timeoutMs == 55_000L)
        live = true
        if (failure) throw SecurityException()
    }
    override fun held() = live
    override fun release() {
        check(live)
        releases++
        live = false
    }
}
fun main() {
    val h = SyncHold()
    val l = TestLock()
    check(!h.begin(0, false) { error("ineligible") })
    check(!h.begin(0, true) { throw SecurityException() })
    check(!h.active(5) && h.end(5) == null)
    check(h.begin(100, true) { l })
    check(!h.begin(500, true) { error("duplicate") })
    check(h.active(55_099) && !h.active(55_100))
    l.live = false // Android timeout, no second release
    check(h.end(55_101) == 55_001L && l.releases == 0)
    check(h.begin(60_000, true) { l })
    check(h.end(60_400) == 400L && l.releases == 1)
    check(!h.active(60_500) && h.end(60_500) == null)
    l.failure = true
    check(!h.begin(61_000, true) { l } && !l.live && l.releases == 2)
    println("ok bounded sleep CPU hold, expiry and cleanup")
}
