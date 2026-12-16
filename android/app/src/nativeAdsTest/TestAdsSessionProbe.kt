package com.example.pixelkit

/** Pure JVM checks. Excluded from every app source set; never loads Android or the SDK. */
fun main() {
    val gate = TestAdsProcessGate()
    val session = TestAdsSession()
    var passed = 0
    fun verify(condition: Boolean) { check(condition); passed++ }

    verify(session.status(gate.revision) == "idle")
    verify(session.start(TestAdsSession.Kind.LOAD, gate.revision) == null)

    val first = gate.acquire(changeConsent = true)!!
    val denied = session.start(TestAdsSession.Kind.CONSENT, first.revision)!!
    verify(gate.acquire(changeConsent = false) == null)
    verify(session.status(gate.revision) == "busy")
    verify(session.complete(denied, gate.revision, granted = false, required = true))
    gate.release(first)
    verify(session.status(gate.revision) == "blocked" && session.privacyOptionsRequired)
    verify(session.start(TestAdsSession.Kind.LOAD, gate.revision) == null)

    val second = gate.acquire(changeConsent = true)!!
    val accepted = session.start(TestAdsSession.Kind.PRIVACY, second.revision)!!
    verify(!session.complete(denied, gate.revision, granted = true, required = false))
    verify(session.complete(accepted, gate.revision, granted = true, required = true))
    gate.release(second)
    verify(session.status(gate.revision) == "ready")

    val load = gate.acquire(changeConsent = false)!!
    val noFill = session.start(TestAdsSession.Kind.LOAD, load.revision)!!
    verify(load.revision == second.revision)
    verify(session.start(TestAdsSession.Kind.LOAD, gate.revision) == null)
    verify(session.complete(noFill, gate.revision, granted = false, required = true))
    gate.release(load)
    verify(session.status(gate.revision) == "ready")
    val result = session.start(TestAdsSession.Kind.LOAD, gate.revision)!!
    verify(session.complete(result, gate.revision, granted = true, required = true))
    verify(session.status(gate.revision) == "adReady")
    verify(session.start(TestAdsSession.Kind.LOAD, gate.revision) == null)

    val other = gate.acquire(changeConsent = true)!!
    verify(session.status(gate.revision) == "blocked")
    verify(session.start(TestAdsSession.Kind.LOAD, gate.revision) == null)
    gate.release(first)
    verify(gate.acquire(changeConsent = true) == null)
    gate.release(other)
    val wait = gate.acquire(changeConsent = true)!!
    val closing = session.start(TestAdsSession.Kind.CONSENT, wait.revision)!!
    session.clear()
    verify(session.status(gate.revision) == "idle" && session.privacyOptionsRequired)
    verify(!session.complete(closing, gate.revision, granted = true, required = false))
    verify(gate.acquire(changeConsent = true) == null)
    gate.release(wait)
    verify(gate.acquire(changeConsent = true) != null)
    println("$passed native Ads consent/session guards passed")
}
