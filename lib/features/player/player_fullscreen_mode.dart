import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

abstract final class PlayerFullscreenMode {
  static const _nativeMode = MethodChannel('app.manuanime/player_fullscreen');

  static bool get supportsWindowBrightness =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get supportsFullscreenWindow =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  static Future<void> enter() {
    if (kIsWeb) return Future.value();
    if (supportsFullscreenWindow) {
      return _nativeMode.invokeMethod<void>('enter');
    }
    return defaultEnterNativeFullscreen();
  }

  static Future<void> exit() {
    if (kIsWeb) return Future.value();
    if (supportsFullscreenWindow) {
      return _nativeMode.invokeMethod<void>('exit');
    }
    return defaultExitNativeFullscreen();
  }

  static Future<double> currentBrightness() async {
    if (!supportsWindowBrightness) return .5;
    return (await _nativeMode.invokeMethod<double>('brightness') ?? .5).clamp(
      0.0,
      1.0,
    );
  }

  static Future<void> setBrightness(double level) {
    if (!supportsWindowBrightness) return Future.value();
    return _nativeMode.invokeMethod<void>(
      'setBrightness',
      level.clamp(0.0, 1.0),
    );
  }
}
