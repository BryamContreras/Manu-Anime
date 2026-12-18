import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import 'sponsor_ad.dart';

class EpisodeRewardedAds {
  static const _channel = MethodChannel('app.manuanime/episode_rewarded_ads');
  static const _androidGame = String.fromEnvironment(
    'UNITY_ADS_ANDROID_GAME_ID',
  );
  static const _androidPlacement = String.fromEnvironment(
    'UNITY_ADS_ANDROID_REWARDED_PLACEMENT_ID',
  );
  static const _iosGame = String.fromEnvironment('UNITY_ADS_IOS_GAME_ID');
  static const _iosPlacement = String.fromEnvironment(
    'UNITY_ADS_IOS_REWARDED_PLACEMENT_ID',
  );
  static const _video = String.fromEnvironment('DESKTOP_AD_VIDEO_URL');
  static const _testMode = bool.fromEnvironment(
    'UNITY_ADS_TEST_MODE',
    defaultValue: true,
  );

  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;
  static String get _gameId => (_ios ? _iosGame : _androidGame).trim();
  static String get _placementId =>
      (_ios ? _iosPlacement : _androidPlacement).trim();
  static bool get _desktop => switch (defaultTargetPlatform) {
    TargetPlatform.linux || TargetPlatform.macOS => true,
    _ => false,
  };

  static bool get usesUnity =>
      !kIsWeb &&
      (_ios || defaultTargetPlatform == TargetPlatform.android) &&
      _gameId.isNotEmpty &&
      _placementId.isNotEmpty;

  static bool get enabled => !kIsWeb && (_desktop || _ios || usesUnity);

  static Future<bool> present(BuildContext context) async {
    if (usesUnity) return show();
    if (!enabled) return true;
    final video = _desktop ? SponsorAd.videoUri(_video) : null;
    return await Navigator.of(context).push<bool>(
          PageRouteBuilder<bool>(
            pageBuilder: (_, _, _) => SponsorAd(video: video),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          ),
        ) ??
        false;
  }

  static Future<bool> show() async {
    try {
      final status = await _channel.invokeMethod<String>('show', {
        'gameId': _gameId,
        'placementId': _placementId,
        'testMode': _testMode,
      });
      // If the network cannot serve an ad, continue to the video.
      return status != 'skipped' && status != 'cancelled';
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<void> cancel() async {
    if (!usesUnity) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // Native requests also have a timeout.
    } on MissingPluginException {
      // There is no native request to cancel.
    }
  }
}
