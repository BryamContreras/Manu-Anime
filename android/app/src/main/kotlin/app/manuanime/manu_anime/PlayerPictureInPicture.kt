package app.manuanime.manu_anime

import android.app.Activity
import android.app.PictureInPictureParams
import android.app.PictureInPictureUiState
import android.content.pm.PackageManager
import android.os.Build
import android.util.Rational
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class PlayerPictureInPicture(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "app.manuanime/player_picture_in_picture")
    private val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    private var videoAspect: Rational? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "setVideoAspect") {
                val aspect = (call.arguments as? Number)?.toDouble()
                videoAspect = aspect?.takeIf { it.isFinite() }?.let {
                    // Android restricts PiP to ratios between 1:2.39 and 2.39:1.
                    Rational((it * 1000).toInt().coerceIn(419, 2390), 1000)
                }
                if (supported && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    !activity.isFinishing && !activity.isDestroyed
                ) {
                    activity.setPictureInPictureParams(params())
                }
                result.success(null)
            } else if (call.method == "releaseVideo") {
                if (supported && activity.isInPictureInPictureMode) activity.moveTaskToBack(true)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    fun onUserLeaveHint() {
        if (supported && Build.VERSION.SDK_INT in Build.VERSION_CODES.O until Build.VERSION_CODES.S &&
            videoAspect != null && !activity.isInPictureInPictureMode && !activity.isFinishing
        ) {
            activity.enterPictureInPictureMode(params())
        }
    }

    fun onModeChanged(active: Boolean) {
        channel.invokeMethod("modeChanged", active)
    }

    fun onUiStateChanged(state: PictureInPictureUiState) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM && state.isTransitioningToPip) {
            onModeChanged(true)
        }
    }

    fun onVisibilityChanged(visible: Boolean) {
        channel.invokeMethod("visibilityChanged", visible)
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }

    private fun params(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
        videoAspect?.let { builder.setAspectRatio(it) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(videoAspect != null)
        }
        return builder.build()
    }
}
