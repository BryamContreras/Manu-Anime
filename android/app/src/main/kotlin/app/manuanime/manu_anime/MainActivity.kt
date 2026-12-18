package app.manuanime.manu_anime

import android.app.PictureInPictureUiState
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.provider.Settings
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private data class FullscreenState(
        val barsBehavior: Int,
        val brightness: Float,
        val orientation: Int,
    )

    private var fullscreenState: FullscreenState? = null
    private val channelName = "app.manuanime/player_fullscreen"
    private var pictureInPicture: PlayerPictureInPicture? = null
    private var rewardedAds: EpisodeRewardedAds? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pictureInPicture = PlayerPictureInPicture(this, flutterEngine.dartExecutor.binaryMessenger)
        rewardedAds = EpisodeRewardedAds(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enter" -> {
                        enterFullscreen()
                        result.success(null)
                    }
                    "exit" -> {
                        exitFullscreen()
                        result.success(null)
                    }
                    "brightness" -> result.success(currentBrightness())
                    "setBrightness" -> {
                        val level = (call.arguments as? Number)?.toFloat()
                        if (level == null || !level.isFinite()) {
                            result.error("invalid_brightness", "Brightness must be a finite number.", null)
                        } else {
                            if (fullscreenState != null) updateBrightness(level.coerceIn(0f, 1f))
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        exitFullscreen()
        pictureInPicture?.close()
        pictureInPicture = null
        rewardedAds?.close()
        rewardedAds = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        pictureInPicture?.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, configuration: Configuration) {
        super.onPictureInPictureModeChanged(active, configuration)
        pictureInPicture?.onModeChanged(active)
    }

    override fun onPictureInPictureUiStateChanged(state: PictureInPictureUiState) {
        super.onPictureInPictureUiStateChanged(state)
        pictureInPicture?.onUiStateChanged(state)
    }

    override fun onStart() {
        super.onStart()
        pictureInPicture?.onVisibilityChanged(true)
    }

    override fun onStop() {
        pictureInPicture?.onVisibilityChanged(false)
        super.onStop()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && fullscreenState != null) {
            WindowCompat.getInsetsController(window, window.decorView)
                .hide(WindowInsetsCompat.Type.systemBars())
        }
    }

    private fun enterFullscreen() {
        if (fullscreenState != null) return
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        fullscreenState = FullscreenState(
            controller.systemBarsBehavior,
            window.attributes.screenBrightness,
            requestedOrientation,
        )
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
    }

    private fun exitFullscreen() {
        val previous = fullscreenState ?: return
        fullscreenState = null
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = previous.barsBehavior
        controller.show(WindowInsetsCompat.Type.systemBars())
        updateBrightness(previous.brightness)
        requestedOrientation = previous.orientation
    }

    private fun currentBrightness(): Double {
        val override = window.attributes.screenBrightness
        if (override >= 0f) return override.toDouble().coerceIn(0.0, 1.0)
        val level = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128)
        return (level / 255.0).coerceIn(0.0, 1.0)
    }

    private fun updateBrightness(level: Float) {
        window.attributes = window.attributes.apply { screenBrightness = level }
    }
}
