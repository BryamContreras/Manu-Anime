import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/player_fullscreen_mode.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows playback uses the native monitor fullscreen mode', () async {
    const channel = MethodChannel('app.manuanime/player_fullscreen');
    final calls = <String>[];
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = previousPlatform;
      messenger.setMockMethodCallHandler(channel, null);
    });

    await PlayerFullscreenMode.enter();
    await PlayerFullscreenMode.exit();

    expect(calls, ['enter', 'exit']);
  });
}
