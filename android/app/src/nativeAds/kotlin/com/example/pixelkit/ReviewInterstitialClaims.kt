package com.example.pixelkit

import java.lang.ref.WeakReference

/**
 * Unwired native state proof. No SDK dependency, Android entry point, ad request,
 * UI command, or registration. Construct one process-wide owner on the Android
 * main looper only in a separately authorized future test adapter.
 *
 * The adapter must use genuine current facts, process-local identities, and a
 * synchronous main-thread show call inside commit, never post/schedule it.
 * This class owns inventory/claim/terminal state, not Dart job credit, spacing,
 * Flutter navigation or final policy.
 */
internal class ReviewInterstitialClaims(
    private val clockMs: () -> Long,
    private val maxInventoryAgeMs: Long = 45 * 60_000L,
    private val maxReservationAgeMs: Long = 1_000L,
) {
    class AdapterGeneration internal constructor(internal val owner: Any) {
        internal var latestConsentRevision = -1L
    }

    class Route internal constructor(internal val adapter: AdapterGeneration) {
        internal var retired = false
    }

    class Ready internal constructor()
    class Reservation internal constructor()
    class Presentation internal constructor()

    data class Epoch(val adapter: AdapterGeneration, val consentRevision: Long)

    data class Gate(
        val epoch: Epoch,
        val route: Route?,
        val foreground: Boolean,
        val focused: Boolean,
        val modalFree: Boolean,
        val validatedOnline: Boolean,
        val umpCanRequestAds: Boolean,
    ) {
        internal val eligible: Boolean get() =
            epoch.consentRevision >= 0 && foreground && focused && modalFree &&
                validatedOnline && umpCanRequestAds
    }

    enum class Invocation { ATTEMPTED, PROVEN_NOT_INVOKED }

    enum class CommitResult {
        REJECTED,
        PROVEN_SKIPPED,
        AWAIT_TERMINAL,
        INVOCATION_UNCERTAIN,
        TERMINAL_ALREADY_REPORTED,
    }

    enum class SdkEvent { SHOWN, FAILED_TO_SHOW, DISMISSED }
    enum class EventResult { IGNORED, SHOWN, TERMINAL_CURRENT_ROUTE, TERMINAL_RETIRED_ROUTE }

    private class Cached(
        val token: Ready,
        val item: Any,
        val epoch: Epoch,
        val loadedAtMs: Long,
    )

    private class Pending(
        val token: Reservation,
        val cached: Cached,
        val route: Route,
        val reservedAtMs: Long,
    )

    private class Active(
        val presentation: Presentation,
        val route: Route,
        val epoch: Epoch,
    ) {
        var shown = false
        var continuationRetired = false
    }

    private val thread = Thread.currentThread()
    private val owner = Any()
    private var lastTimeMs = -1L
    private var adapter: AdapterGeneration? = null
    private var cached: Cached? = null
    private var pending: Pending? = null
    private var active: Active? = null
    // Exact SDK objects must never be republished, including after terminal.
    // Weak identity only: this audit ledger does not keep a vendor object alive.
    private val seen = mutableListOf<WeakReference<Any>>()

    init {
        require(maxInventoryAgeMs in 1..(45 * 60_000L))
        require(maxReservationAgeMs in 1..minOf(maxInventoryAgeMs, 1_000L))
    }

    /** Replacing a detached/recreated engine retires old generations, not claims. */
    fun openAdapter(): AdapterGeneration {
        checkThread()
        adapter?.let(::detachAdapter)
        return AdapterGeneration(owner).also { adapter = it }
    }

    fun openRoute(generation: AdapterGeneration): Route {
        checkThread()
        check(adapter === generation)
        return Route(generation)
    }

    /** Publish solely from a verified SDK onAdLoaded callback, never its load request. */
    fun acceptVerifiedLoad(item: Any, loadedFor: Epoch, live: Gate): Ready? {
        checkThread()
        val now = refreshUnused(live) ?: return null
        if (!sameEpoch(loadedFor, live.epoch) || !live.eligible || active != null) return null
        seen.removeAll { it.get() == null }
        if (seen.any { it.get() === item } || seen.size >= 64) return null
        seen.add(WeakReference(item))
        // Replacing inventory invalidates any old reservation before a new claim.
        pending = null
        return Ready().also { cached = Cached(it, item, loadedFor, now) }
    }

    /** An optional no-visual reservation. The only returned value is an opaque receipt. */
    fun reserve(expectedReady: Ready, live: Gate): Reservation? {
        checkThread()
        if (active != null || cached?.token !== expectedReady) return null
        val now = refreshUnused(live) ?: return null
        val supply = cached ?: return null
        val route = live.route ?: return null
        if (pending != null || !valid(route) || route.adapter !== live.epoch.adapter) return null
        return Reservation().also { pending = Pending(it, supply, route, now) }
    }

    /** A cancelled reservation does not consume an unused ad, but it can never commit. */
    fun releaseReservation(reservation: Reservation): Boolean {
        checkThread()
        if (pending?.token !== reservation) return false
        pending = null
        return true
    }

    /**
     * One-shot commit. The callback can report synchronous SDK events reentrantly;
     * run it directly, not later. PROVEN_NOT_INVOKED is legal only when the
     * adapter knows the SDK call wasn't invoked, wasn't posted, and cannot happen.
     * Any exception at this boundary is ambiguous and retains the process slot.
     */
    fun commit(
        reservation: Reservation,
        expectedReady: Ready,
        live: Gate,
        invokeNow: (presentation: Presentation, loadedItem: Any) -> Invocation,
    ): CommitResult {
        checkThread()
        val offer = pending ?: return CommitResult.REJECTED
        if (offer.token !== reservation || active != null) return CommitResult.REJECTED
        refreshUnused(live) ?: return CommitResult.REJECTED
        if (pending !== offer) return CommitResult.REJECTED
        if (live.route !== offer.route || !valid(offer.route) ||
            cached !== offer.cached || offer.cached.token !== expectedReady
        ) {
            pending = null
            return CommitResult.REJECTED
        }

        val presentation = Active(Presentation(), offer.route, offer.cached.epoch)
        // Consume before invoking SDK. Neither the reservation nor the cached
        // object can return to inventory, even on a verified pre-call skip.
        clearUnused()
        active = presentation
        val invocation = try {
            invokeNow(presentation.presentation, offer.cached.item)
        } catch (_: Exception) {
            if (active !== presentation) return CommitResult.TERMINAL_ALREADY_REPORTED
            return CommitResult.INVOCATION_UNCERTAIN
        } catch (_: LinkageError) {
            if (active !== presentation) return CommitResult.TERMINAL_ALREADY_REPORTED
            return CommitResult.INVOCATION_UNCERTAIN
        }
        if (active !== presentation) return CommitResult.TERMINAL_ALREADY_REPORTED
        if (invocation == Invocation.PROVEN_NOT_INVOKED && !presentation.shown) {
            active = null
            return CommitResult.PROVEN_SKIPPED
        }
        return CommitResult.AWAIT_TERMINAL
    }

    /**
     * Handle only the exact SDK callback owner. Terminal continuation eligibility
     * is reported once; this class never navigates. Do not treat expected loss
     * of Android window focus under a fullscreen ad as Flutter route retirement.
     */
    fun onSdkEvent(presentation: Presentation, event: SdkEvent, current: Gate): EventResult {
        checkThread()
        val presenting = active ?: return EventResult.IGNORED
        if (presentation !== presenting.presentation) return EventResult.IGNORED
        if (event == SdkEvent.SHOWN) {
            if (presenting.shown) return EventResult.IGNORED
            presenting.shown = true
            return EventResult.SHOWN
        }
        if (event == SdkEvent.FAILED_TO_SHOW && presenting.shown) return EventResult.IGNORED
        active = null
        val resume = !presenting.continuationRetired && valid(presenting.route) &&
            current.route === presenting.route && sameEpoch(current.epoch, presenting.epoch) &&
            current.epoch.consentRevision == current.epoch.adapter.latestConsentRevision
        return if (resume) EventResult.TERMINAL_CURRENT_ROUTE else EventResult.TERMINAL_RETIRED_ROUTE
    }

    fun retireRoute(route: Route) {
        checkThread()
        if (route.adapter.owner !== owner) return
        route.retired = true
        if (pending?.route === route) pending = null
        if (active?.route === route) active?.continuationRetired = true
    }

    /** Recheck timers/focus for uncommitted inventory; never time out a possible display. */
    fun reviewUncommitted(live: Gate) {
        checkThread()
        refreshUnused(live)
    }

    /** Invalidate an exact detached adapter after true route/engine teardown, not mere focus loss. */
    fun detachAdapter(generation: AdapterGeneration) {
        checkThread()
        if (adapter !== generation) return
        adapter = null
        clearUnused()
        val inFlight = active
        if (inFlight?.epoch?.adapter === generation) inFlight.continuationRetired = true
    }

    private fun clearUnused() {
        pending = null
        cached = null
    }

    private fun refreshUnused(live: Gate): Long? {
        val epoch = live.epoch
        if (adapter !== epoch.adapter || epoch.consentRevision < 0 ||
            epoch.consentRevision < epoch.adapter.latestConsentRevision
        ) return null
        epoch.adapter.latestConsentRevision = epoch.consentRevision
        val now = try {
            clockMs()
        } catch (_: RuntimeException) {
            clearUnused()
            return null
        }
        if (now < 0 || now < lastTimeMs) {
            clearUnused()
            return null
        }
        lastTimeMs = now
        val supply = cached
        if (!live.eligible || (supply != null &&
                (!sameEpoch(supply.epoch, live.epoch) || now - supply.loadedAtMs >= maxInventoryAgeMs))
        ) {
            clearUnused()
            return now
        }
        val offer = pending
        if (offer != null && (now - offer.reservedAtMs >= maxReservationAgeMs || !valid(offer.route))) {
            pending = null
        }
        return now
    }

    private fun valid(route: Route): Boolean = adapter === route.adapter && !route.retired

    private fun sameEpoch(a: Epoch, b: Epoch): Boolean =
        a.adapter === b.adapter && a.consentRevision == b.consentRevision

    private fun checkThread() {
        check(Thread.currentThread() === thread) { "Interstitial state is thread-confined" }
    }
}
