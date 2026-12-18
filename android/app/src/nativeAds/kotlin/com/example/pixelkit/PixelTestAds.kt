package com.example.pixelkit

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import com.google.android.gms.ads.interstitial.InterstitialAd
import com.google.android.gms.ads.interstitial.InterstitialAdLoadCallback
import com.google.android.ump.ConsentInformation
import com.google.android.ump.ConsentRequestParameters
import com.google.android.ump.UserMessagingPlatform
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Test-only Settings diagnostic; deliberately never presents an ad. Constructor
 * does not call UMP or GMA. The opted AAR still owns its startup manifest provider.
 */
class PixelTestAds(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : AutoCloseable, Application.ActivityLifecycleCallbacks {
    private companion object {
        // This literal is Google's Android demo interstitial, not a merchant ID.
        const val TEST_INTERSTITIAL = "ca-app-pub-3940256099942544/1033173712"
        const val LOAD_DEADLINE_MS = 50_000L
        const val MIN_LOAD_INTERVAL_MS = 8_000L
        val process = TestAdsProcessGate()
        val main = Handler(Looper.getMainLooper())

        // Only read/write on the main looper. SDK establish itself off-thread.
        var init: Init = Init.NOT_STARTED
        var waitingForInit: ((Boolean) -> Unit)? = null
        var nextLoadAt = 0L

        fun initialize(context: Context, complete: (Boolean) -> Unit) {
            if (init == Init.READY) { complete(true); return }
            if (init == Init.FAILED) { complete(false); return }
            waitingForInit = complete
            if (init == Init.STARTING) return
            init = Init.STARTING
            fun done(ok: Boolean) {
                main.post {
                    if (init != Init.STARTING) return@post
                    init = if (ok) Init.READY else Init.FAILED
                    val waiter = waitingForInit
                    waitingForInit = null
                    waiter?.invoke(ok)
                }
            }
            try {
                Thread({
                    try {
                        MobileAds.initialize(context) { done(true) }
                    } catch (_: RuntimeException) {
                        done(false)
                    } catch (_: LinkageError) {
                        done(false)
                    }
                }, "pixelkit-test-ads-init").start()
            } catch (_: RuntimeException) {
                done(false)
            }
        }
    }

    private enum class Init { NOT_STARTED, STARTING, READY, FAILED }
    private class Operation(
        val lease: TestAdsProcessGate.Lease,
        val ticket: TestAdsSession.Ticket,
        val reply: MethodChannel.Result,
    ) {
        var timeout: Runnable? = null
        var awaitingInitialization = false
    }

    private val session = TestAdsSession()
    private val channel = MethodChannel(messenger, "pixelkit/test_ads")
    private var operation: Operation? = null
    private var resumed = false
    private var closed = false

    init {
        check(activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)
        activity.application.registerActivityLifecycleCallbacks(this)
        channel.setMethodCallHandler { call, reply ->
            if (call.method !in setOf(
                    "capabilities", "requestConsent", "showPrivacyOptions", "loadTestAd",
                    "cancelPending",
                )
            ) {
                reply.notImplemented()
            } else if (call.arguments != null) {
                respond(reply, "failed")
            } else {
                when (call.method) {
                    "capabilities" -> respond(reply, "ok")
                    "cancelPending" -> {
                        invalidate()
                        respond(reply, "cancelled")
                    }
                    "requestConsent" -> consent(TestAdsSession.Kind.CONSENT, reply)
                    "showPrivacyOptions" -> consent(TestAdsSession.Kind.PRIVACY, reply)
                    "loadTestAd" -> load(reply)
                }
            }
        }
    }

    private fun respond(reply: MethodChannel.Result, outcome: String) {
        reply.success(mapOf(
            "available" to !closed,
            "status" to if (closed) "unavailable" else session.status(process.revision),
            "privacyOptionsRequired" to (!closed && session.privacyOptionsRequired),
            "outcome" to if (closed) "unavailable" else outcome,
        ))
    }

    private fun live(requireFocus: Boolean = true): Boolean =
        !closed && resumed && !activity.isFinishing && !activity.isDestroyed &&
            (!requireFocus || activity.hasWindowFocus())

    private fun online(): Boolean = try {
        val manager = activity.getSystemService(ConnectivityManager::class.java)
        val caps = manager?.activeNetwork?.let { manager.getNetworkCapabilities(it) }
        caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    } catch (_: RuntimeException) {
        false
    }

    private fun begin(kind: TestAdsSession.Kind, reply: MethodChannel.Result): Operation? {
        if (operation != null) { respond(reply, "busy"); return null }
        if (!live()) { respond(reply, "blocked"); return null }
        if (!online()) {
            session.clear()
            respond(reply, "offline")
            return null
        }
        val lease = process.acquire(changeConsent = kind != TestAdsSession.Kind.LOAD)
        if (lease == null) { respond(reply, "busy"); return null }
        val ticket = session.start(kind, lease.revision)
        if (ticket == null) {
            process.release(lease)
            respond(reply, "blocked")
            return null
        }
        return Operation(lease, ticket, reply).also { operation = it }
    }

    private fun consent(kind: TestAdsSession.Kind, reply: MethodChannel.Result) {
        if (kind == TestAdsSession.Kind.PRIVACY &&
            !session.privacyOptionsRequired
        ) { respond(reply, "blocked"); return }
        val op = begin(kind, reply) ?: return
        try {
            val info = UserMessagingPlatform.getConsentInformation(activity.applicationContext)
            if (kind == TestAdsSession.Kind.PRIVACY) {
                UserMessagingPlatform.showPrivacyOptionsForm(activity) { error ->
                    main.post { onUmpComplete(op, info, error == null) }
                }
                return
            }
            info.requestConsentInfoUpdate(
                activity,
                ConsentRequestParameters.Builder().build(),
                { main.post { onUmpRefresh(op, info) } },
                { main.post { onUmpComplete(op, info, false) } },
            )
        } catch (_: RuntimeException) {
            finish(op, "failed")
        } catch (_: LinkageError) {
            finish(op, "failed")
        }
    }

    private fun onUmpRefresh(op: Operation, info: ConsentInformation) {
        if (operation !== op) { process.release(op.lease); return }
        if (!live(requireFocus = false)) { finish(op, "blocked", required = required(info)); return }
        if (!online()) { finish(op, "offline", required = required(info)); return }
        try {
            UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity) { error ->
                main.post { onUmpComplete(op, info, error == null) }
            }
        } catch (_: RuntimeException) {
            finish(op, "failed", required = required(info))
        } catch (_: LinkageError) {
            finish(op, "failed", required = required(info))
        }
    }

    private fun onUmpComplete(op: Operation, info: ConsentInformation, success: Boolean) {
        // A cancelled UMP operation still holds its process lease until its SDK
        // callback (not cancellable), but cannot approve a later UI/session.
        if (operation !== op) { process.release(op.lease); return }
        val required = required(info)
        when {
            !live(requireFocus = false) -> finish(op, "blocked", required = required)
            !online() -> finish(op, "offline", required = required)
            !success -> finish(op, "failed", required = required)
            !eligible(info) -> finish(op, "blocked", required = required)
            else -> finish(op, "ok", granted = true, required = required)
        }
    }

    private fun required(info: ConsentInformation): Boolean = try {
        info.privacyOptionsRequirementStatus ==
            ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED
    } catch (_: RuntimeException) {
        session.privacyOptionsRequired
    } catch (_: LinkageError) {
        session.privacyOptionsRequired
    }

    private fun eligible(info: ConsentInformation): Boolean = try {
        info.canRequestAds()
    } catch (_: RuntimeException) {
        false
    } catch (_: LinkageError) {
        false
    }

    private fun load(reply: MethodChannel.Result) {
        if (SystemClock.elapsedRealtime() < nextLoadAt) { respond(reply, "busy"); return }
        val op = begin(TestAdsSession.Kind.LOAD, reply) ?: return
        nextLoadAt = SystemClock.elapsedRealtime() + MIN_LOAD_INTERVAL_MS
        if (!eligibleNow()) { finish(op, "blocked", revoke = true); return }
        val deadline = Runnable { finish(op, "failed") }
        op.timeout = deadline
        main.postDelayed(deadline, LOAD_DEADLINE_MS)
        op.awaitingInitialization = true
        initialize(activity.applicationContext) { ready ->
            op.awaitingInitialization = false
            if (operation !== op) return@initialize
            when {
                !ready -> finish(op, "failed")
                !live() -> finish(op, "blocked", revoke = true)
                !online() -> finish(op, "offline", revoke = true)
                !eligibleNow() -> finish(op, "blocked", revoke = true)
                else -> loadFromSdk(op)
            }
        }
    }

    private fun eligibleNow(): Boolean = try {
        eligible(UserMessagingPlatform.getConsentInformation(activity.applicationContext))
    } catch (_: RuntimeException) {
        false
    } catch (_: LinkageError) {
        false
    }

    private fun loadFromSdk(op: Operation) {
        try {
            InterstitialAd.load(
                activity.applicationContext,
                TEST_INTERSTITIAL,
                AdRequest.Builder().build(),
                object : InterstitialAdLoadCallback() {
                    override fun onAdLoaded(ad: InterstitialAd) {
                        // Deliberately retain no ad object and provide no presentation path.
                        main.post {
                            if (operation !== op) return@post
                            when {
                                !live() -> finish(op, "blocked", revoke = true)
                                !online() -> finish(op, "offline", revoke = true)
                                !eligibleNow() -> finish(op, "blocked", revoke = true)
                                else -> finish(op, "ok", granted = true)
                            }
                        }
                    }

                    override fun onAdFailedToLoad(error: LoadAdError) {
                        val outcome = if (error.code == AdRequest.ERROR_CODE_NO_FILL) "noFill"
                            else "failed"
                        main.post {
                            if (operation !== op) return@post
                            if (!online()) finish(op, "offline", revoke = true)
                            else finish(op, outcome)
                        }
                    }
                },
            )
        } catch (_: RuntimeException) {
            finish(op, "failed")
        } catch (_: LinkageError) {
            finish(op, "failed")
        }
    }

    private fun releaseLocalWork(op: Operation) {
        op.timeout?.let { main.removeCallbacks(it) }
        op.timeout = null
        // A live process lease makes this the only init waiter.
        if (op.awaitingInitialization) waitingForInit = null
        op.awaitingInitialization = false
    }

    private fun finish(
        op: Operation,
        outcome: String,
        granted: Boolean = false,
        required: Boolean = session.privacyOptionsRequired,
        revoke: Boolean = false,
    ) {
        process.release(op.lease)
        if (operation !== op) return
        operation = null
        releaseLocalWork(op)
        val matched = session.complete(op.ticket, process.revision, granted, required)
        if (revoke) session.clear()
        respond(op.reply, if (matched) outcome else "cancelled")
    }

    private fun invalidate() {
        val op = operation
        operation = null
        session.clear()
        if (op != null) {
            releaseLocalWork(op)
            // Stale ad-load callbacks have no global consent side effects.
            // UMP forms/refresh must finish before another process owner can change consent.
            if (op.ticket.kind == TestAdsSession.Kind.LOAD) process.release(op.lease)
            respond(op.reply, "cancelled")
        }
    }

    override fun close() {
        if (closed) return
        invalidate()
        closed = true
        activity.application.unregisterActivityLifecycleCallbacks(this)
        channel.setMethodCallHandler(null)
    }

    override fun onActivityCreated(a: Activity, state: Bundle?) = Unit
    override fun onActivityStarted(a: Activity) = Unit
    override fun onActivityResumed(a: Activity) { if (a === activity) resumed = true }
    override fun onActivityPaused(a: Activity) {
        if (a !== activity) return
        resumed = false
        // A UMP form can temporarily lose foreground; actual stop still invalidates it.
        if (operation == null || operation?.ticket?.kind == TestAdsSession.Kind.LOAD) invalidate()
    }
    override fun onActivityStopped(a: Activity) { if (a === activity) invalidate() }
    override fun onActivitySaveInstanceState(a: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(a: Activity) { if (a === activity) close() }
}
