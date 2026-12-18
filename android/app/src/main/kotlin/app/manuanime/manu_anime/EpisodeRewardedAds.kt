package app.manuanime.manu_anime

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.unity3d.ads.InitializationConfiguration
import com.unity3d.ads.LoadConfiguration
import com.unity3d.ads.RewardedAd
import com.unity3d.ads.RewardedShowListener
import com.unity3d.ads.ShowConfiguration
import com.unity3d.ads.ShowFinishState
import com.unity3d.ads.UnityAds
import com.unity3d.ads.UnityAdsError
import com.unity3d.ads.UnityAdsExperimental
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

@OptIn(UnityAdsExperimental::class)
internal class EpisodeRewardedAds(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "app.manuanime/episode_rewarded_ads")
    private val mainThread = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var timeout: Runnable? = null
    private var presenting = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    val gameId = call.argument<String>("gameId")?.trim().orEmpty()
                    val placementId = call.argument<String>("placementId")?.trim().orEmpty()
                    val testMode = call.argument<Boolean>("testMode") ?: true
                    if (pending != null || !canPresent() || gameId.isEmpty() || placementId.isEmpty()) {
                        result.success("unavailable")
                    } else {
                        start(result, gameId, placementId, testMode)
                    }
                }
                "cancel" -> {
                    if (!presenting) pending?.let { finish(it, "cancelled") }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun canPresent() =
        !activity.isFinishing && !activity.isDestroyed && activity.hasWindowFocus()

    private fun start(request: MethodChannel.Result, gameId: String, placementId: String, testMode: Boolean) {
        pending = request
        setTimeout(request, 12_000)
        try {
            if (UnityAds.isInitialized) {
                load(request, placementId)
                return
            }
            UnityAds.userConsent = false
            UnityAds.userOptOut = true
            UnityAds.nonBehavioral = true
            val configuration = InitializationConfiguration.Builder(gameId)
                .withTestMode(testMode)
                .build()
            UnityAds.initialize(configuration) { error ->
                onMain(request) {
                    when {
                        error != null -> unavailable(request, "initialize", error)
                        canPresent() -> {
                            Log.i(TAG, "Unity Ads initialized (testMode=$testMode)")
                            load(request, placementId)
                        }
                        else -> finish(request, "unavailable")
                    }
                }
            }
        } catch (error: Exception) {
            Log.w(TAG, "Unity Ads initialization failed", error)
            finish(request, "unavailable")
        }
    }

    private fun load(request: MethodChannel.Result, placementId: String) {
        try {
            val configuration = LoadConfiguration.Builder(placementId).build()
            RewardedAd.load(configuration) { ad, error ->
                onMain(request) {
                    when {
                        ad == null -> unavailable(request, "load", error)
                        canPresent() -> show(request, ad)
                        else -> finish(request, "unavailable")
                    }
                }
            }
        } catch (error: Exception) {
            Log.w(TAG, "Unity Ads load failed", error)
            finish(request, "unavailable")
        }
    }

    private fun show(request: MethodChannel.Result, ad: RewardedAd) {
        presenting = true
        setTimeout(request, 180_000)
        try {
            val listener = object : RewardedShowListener {
                override fun onStarted(unityAd: RewardedAd) = onMain(request) {
                    Log.i(TAG, "Unity rewarded ad displayed")
                }

                override fun onClicked(unityAd: RewardedAd) = Unit
                override fun onRewarded(unityAd: RewardedAd) = Unit

                override fun onCompleted(unityAd: RewardedAd, state: ShowFinishState) = onMain(request) {
                    // Start playback only after the fullscreen ad has closed.
                    finish(request, if (state == ShowFinishState.COMPLETED) "earned" else "skipped")
                }

                override fun onFailed(unityAd: RewardedAd, error: UnityAdsError) = onMain(request) {
                    unavailable(request, "show", error)
                }
            }
            ad.show(activity, ShowConfiguration.Builder().build(), listener)
        } catch (error: Exception) {
            Log.w(TAG, "Unity Ads show failed", error)
            finish(request, "unavailable")
        }
    }

    private fun onMain(request: MethodChannel.Result, action: () -> Unit) {
        activity.runOnUiThread { if (pending === request) action() }
    }

    private fun setTimeout(request: MethodChannel.Result, milliseconds: Long) {
        timeout?.let(mainThread::removeCallbacks)
        timeout = Runnable {
            Log.w(TAG, "Unity Ads request timed out")
            finish(request, "unavailable")
        }.also {
            mainThread.postDelayed(it, milliseconds)
        }
    }

    private fun unavailable(request: MethodChannel.Result, stage: String, error: UnityAdsError?) {
        val reason = error?.let { "${it.code}: ${it.message}" } ?: "No ad returned"
        Log.w(TAG, "Unity Ads $stage failed ($reason)")
        finish(request, "unavailable")
    }

    private fun finish(request: MethodChannel.Result, status: String) {
        if (pending !== request) return
        pending = null
        presenting = false
        timeout?.let(mainThread::removeCallbacks)
        timeout = null
        if (status == "earned") Log.i(TAG, "Unity reward earned and ad closed")
        request.success(status)
    }

    fun close() {
        pending?.let { finish(it, "unavailable") }
        channel.setMethodCallHandler(null)
    }

    private companion object {
        const val TAG = "ManuEpisodeAds"
    }
}
