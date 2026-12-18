package pixelkit.spike.ads

import android.app.Activity
import android.content.Context
import com.google.android.gms.ads.AdError
import com.google.android.gms.ads.AdLoader
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.FullScreenContentCallback
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import com.google.android.gms.ads.interstitial.InterstitialAd
import com.google.android.gms.ads.interstitial.InterstitialAdLoadCallback
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.rewarded.RewardedAd
import com.google.android.gms.ads.rewarded.RewardedAdLoadCallback
import com.google.android.ump.ConsentInformation
import com.google.android.ump.ConsentRequestParameters
import com.google.android.ump.UserMessagingPlatform

/**
 * Compile only against exact published SDK classes. Not an app component or a
 * runnable harness. No entry point, Android manifest, demo IDs or static calls.
 */
@Suppress("unused")
private object SdkApiProbe {
    fun refresh(activity: Activity, result: (Boolean, Boolean) -> Unit) {
        val consent = UserMessagingPlatform.getConsentInformation(activity.applicationContext)
        val params = ConsentRequestParameters.Builder().build()
        consent.requestConsentInfoUpdate(activity, params, {
            UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity) { error ->
                result(error == null && consent.canRequestAds(), required(consent))
            }
        }, {
            result(false, required(consent))
        })
    }

    fun required(consent: ConsentInformation): Boolean =
        consent.privacyOptionsRequirementStatus ==
            ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED

    fun privacy(activity: Activity, complete: (Boolean) -> Unit) {
        UserMessagingPlatform.showPrivacyOptionsForm(activity) { error -> complete(error == null) }
    }

    fun initialize(appContext: Context, complete: () -> Unit) {
        MobileAds.initialize(appContext.applicationContext) { complete() }
    }

    fun requestNative(context: Context, id: String, loaded: (NativeAd) -> Unit) {
        AdLoader.Builder(context, id).forNativeAd { loaded(it) }.build()
            .loadAd(AdRequest.Builder().build())
    }

    fun clearNative(loaded: NativeAd) = loaded.destroy()

    fun requestInterstitial(context: Context, id: String, loaded: (InterstitialAd?) -> Unit) {
        InterstitialAd.load(context, id, AdRequest.Builder().build(),
            object : InterstitialAdLoadCallback() {
                override fun onAdLoaded(ad: InterstitialAd) = loaded(ad)
                override fun onAdFailedToLoad(error: LoadAdError) = loaded(null)
            })
    }

    fun requestRewarded(context: Context, id: String, loaded: (RewardedAd?) -> Unit) {
        RewardedAd.load(context, id, AdRequest.Builder().build(),
            object : RewardedAdLoadCallback() {
                override fun onAdLoaded(ad: RewardedAd) = loaded(ad)
                override fun onAdFailedToLoad(error: LoadAdError) = loaded(null)
            })
    }

    fun showRewarded(
        activity: Activity,
        ad: RewardedAd,
        earned: (Int) -> Unit,
        finished: (Boolean) -> Unit,
    ) {
        ad.fullScreenContentCallback = object : FullScreenContentCallback() {
            override fun onAdDismissedFullScreenContent() = finished(true)
            override fun onAdFailedToShowFullScreenContent(error: AdError) = finished(false)
        }
        ad.show(activity) { reward -> earned(reward.amount) }
    }
}
