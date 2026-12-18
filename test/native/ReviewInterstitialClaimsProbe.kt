package com.example.pixelkit

import com.example.pixelkit.ReviewInterstitialClaims.CommitResult
import com.example.pixelkit.ReviewInterstitialClaims.EventResult
import com.example.pixelkit.ReviewInterstitialClaims.Invocation
import com.example.pixelkit.ReviewInterstitialClaims.SdkEvent
import java.util.concurrent.atomic.AtomicBoolean

private var passed = 0
private fun verify(condition: Boolean) {
    check(condition) { "Check ${passed + 1} failed" }
    passed++
}

private class Fixture {
    var now = 10L
    val gate = ReviewInterstitialClaims({ now }, maxInventoryAgeMs = 5_000, maxReservationAgeMs = 500)
    val adapter = gate.openAdapter()
    val route = gate.openRoute(adapter)
    val live = ReviewInterstitialClaims.Gate(
        epoch = ReviewInterstitialClaims.Epoch(adapter, 1),
        route = route,
        foreground = true,
        focused = true,
        modalFree = true,
        validatedOnline = true,
        umpCanRequestAds = true,
    )
    val ad = Any()
    val ready = gate.acceptVerifiedLoad(ad, live.epoch, live)!!
    fun reserve() = gate.reserve(ready, live)!!
}

fun main() {
    run {
        val f = Fixture()
        var calls = 0
        lateinit var ticket: ReviewInterstitialClaims.Presentation
        val held = f.reserve()
        verify(calls == 0 && f.gate.reserve(f.ready, f.live) == null)
        verify(f.gate.commit(held, f.ready, f.live) { staged, item ->
            ticket = staged
            verify(item === f.ad)
            calls++
            verify(f.gate.commit(held, f.ready, f.live) { _, _ ->
                error("duplicate show call")
            } == CommitResult.REJECTED)
            Invocation.ATTEMPTED
        } == CommitResult.AWAIT_TERMINAL)
        verify(calls == 1 && f.gate.reserve(f.ready, f.live) == null)
        verify(f.gate.onSdkEvent(ticket, SdkEvent.SHOWN, f.live) == EventResult.SHOWN)
        verify(f.gate.onSdkEvent(ticket, SdkEvent.SHOWN, f.live) == EventResult.IGNORED)
        verify(f.gate.onSdkEvent(ticket, SdkEvent.FAILED_TO_SHOW, f.live) == EventResult.IGNORED)
        verify(
            f.gate.onSdkEvent(ticket, SdkEvent.DISMISSED, f.live.copy(focused = false)) ==
                EventResult.TERMINAL_CURRENT_ROUTE,
        )
        verify(f.gate.onSdkEvent(ticket, SdkEvent.DISMISSED, f.live) == EventResult.IGNORED)
        verify(f.gate.acceptVerifiedLoad(f.ad, f.live.epoch, f.live) == null)
    }

    run {
        val f = Fixture()
        val old = f.reserve()
        verify(f.gate.releaseReservation(old))
        verify(!f.gate.releaseReservation(old))
        val exact = f.reserve()
        verify(f.gate.commit(old, f.ready, f.live) { _, _ -> error("stale reserve showed") } ==
            CommitResult.REJECTED)
        verify(f.gate.commit(exact, f.ready, f.live) { _, _ -> Invocation.PROVEN_NOT_INVOKED } ==
            CommitResult.PROVEN_SKIPPED)
        verify(f.gate.reserve(f.ready, f.live) == null)
        verify(f.gate.acceptVerifiedLoad(Any(), f.live.epoch, f.live) != null)
    }

    for (breakGate in listOf<(ReviewInterstitialClaims.Gate) -> ReviewInterstitialClaims.Gate>(
        { it.copy(foreground = false) },
        { it.copy(focused = false) },
        { it.copy(modalFree = false) },
        { it.copy(validatedOnline = false) },
        { it.copy(umpCanRequestAds = false) },
    )) {
        val f = Fixture()
        val held = f.reserve()
        verify(f.gate.commit(held, f.ready, breakGate(f.live)) { _, _ -> error("unsafe show") } ==
            CommitResult.REJECTED)
        verify(f.gate.reserve(f.ready, f.live) == null)
    }

    run {
        val f = Fixture()
        val held = f.reserve()
        val revised = f.live.copy(epoch = f.live.epoch.copy(consentRevision = 2))
        // A stale SDK callback may carry the first observation of a newer
        // live revision. It must invalidate rather than bless its old load.
        verify(f.gate.acceptVerifiedLoad(Any(), f.live.epoch, revised) == null)
        verify(f.gate.commit(held, f.ready, f.live) { _, _ -> error("consent rollback") } ==
            CommitResult.REJECTED)
        verify(f.gate.acceptVerifiedLoad(Any(), f.live.epoch, f.live) == null)
        val newReady = f.gate.acceptVerifiedLoad(Any(), revised.epoch, revised)!!
        val newHeld = f.gate.reserve(newReady, revised)!!
        verify(f.gate.commit(newHeld, f.ready, revised) { _, _ -> error("wrong inventory") } ==
            CommitResult.REJECTED)
        verify(f.gate.reserve(newReady, revised) != null)
    }

    run {
        val f = Fixture()
        val held = f.reserve()
        val otherRoute = f.gate.openRoute(f.adapter)
        verify(f.gate.commit(held, f.ready, f.live.copy(route = otherRoute)) { _, _ ->
            error("wrong route")
        } == CommitResult.REJECTED)
        val old = f.reserve()
        f.gate.retireRoute(f.route)
        verify(f.gate.reserve(f.ready, f.live) == null)
        val e = f.live.copy(route = otherRoute)
        val new = f.gate.reserve(f.ready, e)!!
        verify(f.gate.commit(old, f.ready, e) { _, _ -> error("old route showed") } ==
            CommitResult.REJECTED)
        val replacement = f.gate.acceptVerifiedLoad(Any(), e.epoch, e)!!
        verify(f.gate.commit(new, f.ready, e) { _, _ -> error("replacement mismatch") } ==
            CommitResult.REJECTED)
        verify(f.gate.reserve(replacement, e) != null)
    }

    run {
        val f = Fixture()
        val expired = f.reserve()
        f.now += 500
        verify(f.gate.commit(expired, f.ready, f.live) { _, _ -> error("late show") } ==
            CommitResult.REJECTED)
        val fresh = f.reserve()
        f.now = 5_010
        verify(f.gate.commit(fresh, f.ready, f.live) { _, _ -> error("expired inventory") } ==
            CommitResult.REJECTED)
        val later = f.gate.acceptVerifiedLoad(Any(), f.live.epoch, f.live)!!
        val held = f.gate.reserve(later, f.live)!!
        f.now--
        verify(f.gate.commit(held, later, f.live) { _, _ -> error("clock rollback") } ==
            CommitResult.REJECTED)
        verify(f.gate.reserve(later, f.live) == null)
    }

    run {
        val f = Fixture()
        lateinit var first: ReviewInterstitialClaims.Presentation
        verify(f.gate.commit(f.reserve(), f.ready, f.live) { ticket, _ ->
            first = ticket
            throw IllegalStateException("unverified post-commit transport exception")
        } == CommitResult.INVOCATION_UNCERTAIN)
        f.now += 100_000
        f.gate.reviewUncommitted(f.live.copy(foreground = false))
        verify(f.gate.acceptVerifiedLoad(Any(), f.live.epoch, f.live) == null)
        val another = f.gate.openAdapter()
        verify(f.gate.acceptVerifiedLoad(Any(), f.live.epoch, f.live) == null)
        val next = f.live.copy(
            epoch = ReviewInterstitialClaims.Epoch(another, 1),
            route = f.gate.openRoute(another),
        )
        verify(f.gate.acceptVerifiedLoad(Any(), next.epoch, next) == null)
        verify(f.gate.onSdkEvent(first, SdkEvent.DISMISSED, next) == EventResult.TERMINAL_RETIRED_ROUTE)
        verify(f.gate.acceptVerifiedLoad(f.ad, next.epoch, next) == null)
        val ready = f.gate.acceptVerifiedLoad(Any(), next.epoch, next)!!
        val held = f.gate.reserve(ready, next)!!
        lateinit var exact: ReviewInterstitialClaims.Presentation
        verify(f.gate.commit(held, ready, next) { ticket, _ ->
            exact = ticket
            Invocation.ATTEMPTED
        } == CommitResult.AWAIT_TERMINAL)
        verify(f.gate.onSdkEvent(first, SdkEvent.FAILED_TO_SHOW, next) == EventResult.IGNORED)
        verify(f.gate.onSdkEvent(exact, SdkEvent.FAILED_TO_SHOW, next) == EventResult.TERMINAL_CURRENT_ROUTE)
    }

    run {
        val f = Fixture()
        lateinit var saved: ReviewInterstitialClaims.Presentation
        verify(f.gate.commit(f.reserve(), f.ready, f.live) { ticket, _ ->
            saved = ticket
            verify(f.gate.onSdkEvent(ticket, SdkEvent.DISMISSED, f.live) == EventResult.TERMINAL_CURRENT_ROUTE)
            Invocation.ATTEMPTED
        } == CommitResult.TERMINAL_ALREADY_REPORTED)
        verify(f.gate.onSdkEvent(saved, SdkEvent.DISMISSED, f.live) == EventResult.IGNORED)
    }

    run {
        val f = Fixture()
        lateinit var active: ReviewInterstitialClaims.Presentation
        verify(f.gate.commit(f.reserve(), f.ready, f.live) { ticket, _ ->
            active = ticket
            verify(f.gate.onSdkEvent(ticket, SdkEvent.SHOWN, f.live) == EventResult.SHOWN)
            Invocation.PROVEN_NOT_INVOKED // Deliberately inconsistent adapter feedback.
        } == CommitResult.AWAIT_TERMINAL)
        val revised = f.live.copy(epoch = f.live.epoch.copy(consentRevision = 2))
        f.gate.reviewUncommitted(revised)
        verify(f.gate.onSdkEvent(active, SdkEvent.DISMISSED, f.live) == EventResult.TERMINAL_RETIRED_ROUTE)
        verify(f.gate.onSdkEvent(active, SdkEvent.DISMISSED, revised) == EventResult.IGNORED)
    }

    run {
        val f = Fixture()
        val held = f.reserve()
        val threadRejected = AtomicBoolean()
        val thread = Thread {
            try {
                f.gate.commit(held, f.ready, f.live) { _, _ -> error("wrong thread showed") }
            } catch (e: IllegalStateException) {
                threadRejected.set(e.message == "Interstitial state is thread-confined")
            }
        }
        thread.start()
        thread.join()
        verify(threadRejected.get())
        verify(f.gate.commit(held, f.ready, f.live) { _, _ -> Invocation.PROVEN_NOT_INVOKED } ==
            CommitResult.PROVEN_SKIPPED)
    }
    println("PASS $passed pure JVM native review claim invariants (no Android or ad SDK)")
}
