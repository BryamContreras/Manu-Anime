import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

final class PlayerPictureInPicture {
  PlayerPictureInPicture(this._onVisibilityChanged) {
    _active = this;
    _channel.setMethodCallHandler(_handlePlatformCall);
  }

  static const _channel = MethodChannel(
    'app.manuanime/player_picture_in_picture',
  );
  static final _activeView =
      ValueNotifier<({bool visible, VideoController? video})>((
        visible: false,
        video: null,
      ));
  static PlayerPictureInPicture? _active;

  static bool get usesAndroidLifecycle =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final ValueChanged<bool> _onVisibilityChanged;
  VideoController? _video;
  double? _aspectRatio;

  void update(VideoController? video, double? aspectRatio) {
    if (_active != this) return;
    _video = video;
    if (_aspectRatio != aspectRatio) {
      _aspectRatio = aspectRatio;
      unawaited(_send('setVideoAspect', aspectRatio));
    }
  }

  Future<void> _send(String method, [double? aspectRatio]) async {
    try {
      await _channel.invokeMethod<void>(method, aspectRatio);
    } on PlatformException {
      // The system can disallow picture-in-picture for the current window.
    } on MissingPluginException {
      // The native channel may be unavailable in embedding or widget tests.
    }
  }

  static Future<void> _handlePlatformCall(MethodCall call) async {
    if (call.arguments is! bool) return;
    final value = call.arguments as bool;
    switch (call.method) {
      case 'modeChanged':
        _activeView.value = (
          visible: value,
          video: value ? _active?._video : null,
        );
      case 'visibilityChanged':
        _active?._onVisibilityChanged(value);
    }
  }

  void dispose() {
    if (_active != this) return;
    update(null, null);
    _active = null;
    unawaited(_send('releaseVideo'));
    // Disposal can happen while Navigator is rebuilding its descendants.
    scheduleMicrotask(() {
      if (_active == null && _activeView.value.visible) {
        _activeView.value = (visible: true, video: null);
      }
    });
  }

  static Widget wrap(Widget navigator) {
    if (!usesAndroidLifecycle) return navigator;
    return ValueListenableBuilder(
      valueListenable: _activeView,
      child: navigator,
      builder: (context, state, child) {
        final controller = state.video;
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: state.visible,
              child: TickerMode(enabled: !state.visible, child: child!),
            ),
            if (state.visible)
              ColoredBox(
                color: Colors.black,
                child: controller == null
                    ? const SizedBox.expand()
                    : Video(
                        controller: controller,
                        controls: NoVideoControls,
                        wakelock: false,
                        pauseUponEnteringBackgroundMode: false,
                        fit: BoxFit.contain,
                      ),
              ),
          ],
        );
      },
    );
  }
}
