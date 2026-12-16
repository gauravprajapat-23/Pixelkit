package com.example.pixelkit

/** Main-thread state only. A ticket is unique and cannot be reused after invalidation. */
internal class TestAdsSession {
    enum class Kind { CONSENT, PRIVACY, LOAD }
    class Ticket internal constructor(val kind: Kind, val revision: Long)
    private var pending: Ticket? = null
    private var eligibleRevision: Long? = null
    private var loaded = false
    private var checked = false
    var privacyOptionsRequired = false
        private set

    fun status(revision: Long): String = when {
        pending != null -> "busy"
        eligibleRevision == revision && loaded -> "adReady"
        eligibleRevision == revision -> "ready"
        checked -> "blocked"
        else -> "idle"
    }

    fun start(kind: Kind, revision: Long): Ticket? {
        if (pending != null) return null
        if (kind == Kind.LOAD) {
            if (eligibleRevision != revision || loaded) return null
        } else {
            eligibleRevision = null
            checked = true
            loaded = false
        }
        return Ticket(kind, revision).also { pending = it }
    }

    fun complete(ticket: Ticket, revision: Long, granted: Boolean, required: Boolean): Boolean {
        if (pending !== ticket) return false
        pending = null
        if (ticket.revision != revision) {
            eligibleRevision = null
            loaded = false
            return false
        }
        if (ticket.kind == Kind.LOAD) {
            loaded = granted && eligibleRevision == revision
        } else {
            privacyOptionsRequired = required
            eligibleRevision = if (granted) revision else null
        }
        return true
    }

    fun clear() {
        pending = null
        eligibleRevision = null
        loaded = false
        checked = false
        // Preserve a known-required Settings action; don't preserve ad eligibility.
    }
}

/** Shared by every engine/component in this Android process. No SDK state is persisted here. */
internal class TestAdsProcessGate {
    class Lease internal constructor(val revision: Long)
    var revision = 0L
        private set
    private var held: Lease? = null

    fun acquire(changeConsent: Boolean): Lease? {
        if (held != null) return null
        if (changeConsent) revision++
        return Lease(revision).also { held = it }
    }

    fun release(lease: Lease) {
        if (held === lease) held = null
    }
}
