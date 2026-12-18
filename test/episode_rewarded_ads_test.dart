import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/episode_rewarded_ads.dart';
import 'package:manu_anime/features/player/sponsor_ad.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.manuanime/episode_rewarded_ads');
  const gameId = String.fromEnvironment('UNITY_ADS_ANDROID_GAME_ID');
  const placementId = String.fromEnvironment(
    'UNITY_ADS_ANDROID_REWARDED_PLACEMENT_ID',
  );
  const iosGame = String.fromEnvironment('UNITY_ADS_IOS_GAME_ID');
  const iosPlacement = String.fromEnvironment(
    'UNITY_ADS_IOS_REWARDED_PLACEMENT_ID',
  );
  const testMode = bool.fromEnvironment(
    'UNITY_ADS_TEST_MODE',
    defaultValue: true,
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('uses independent Unity IDs for each mobile platform', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      EpisodeRewardedAds.enabled,
      gameId.trim().isNotEmpty && placementId.trim().isNotEmpty,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(EpisodeRewardedAds.enabled, isTrue);
    expect(
      EpisodeRewardedAds.usesUnity,
      iosGame.trim().isNotEmpty && iosPlacement.trim().isNotEmpty,
    );
  });

  testWidgets('iOS uses its own placement or the local promotion', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'earned';
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = EpisodeRewardedAds.present(
      tester.element(find.byType(Scaffold)),
    );
    await tester.pump();
    if (iosGame.trim().isEmpty || iosPlacement.trim().isEmpty) {
      expect(calls, isEmpty);
      expect(find.text('Manu Anime Premium VIP'), findsOneWidget);
      await tester.tap(find.text('Omitir'));
    } else {
      expect(calls.single.method, 'show');
      expect(calls.single.arguments, {
        'gameId': iosGame.trim(),
        'placementId': iosPlacement.trim(),
        'testMode': testMode,
      });
    }
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  test('only accepts HTTPS sponsor URLs without credentials', () {
    expect(SponsorAd.videoUri('file:///etc/file.mp4'), isNull);
    expect(SponsorAd.videoUri('http://example.org/file.mp4'), isNull);
    expect(
      SponsorAd.videoUri('https://user:pass@example.org/file.mp4'),
      isNull,
    );
    expect(
      SponsorAd.videoUri('https://example.org/file.mp4')?.host,
      'example.org',
    );
  });

  test('Windows has no playback ads', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(EpisodeRewardedAds.enabled, isFalse);
    expect(EpisodeRewardedAds.usesUnity, isFalse);
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.macOS]) {
    testWidgets('desktop promotion can be skipped or completed on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      expect(EpisodeRewardedAds.usesUnity, isFalse);
      expect(EpisodeRewardedAds.enabled, isTrue);
      bool? allowed;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                allowed = await EpisodeRewardedAds.present(context);
              },
              child: const Text('Play'),
            ),
          ),
        ),
      );
      for (final skip in [true, false]) {
        allowed = null;
        await tester.tap(find.text('Play'));
        await tester.pump();
        expect(find.text('Manu Anime Premium VIP'), findsOneWidget);
        expect(allowed, isNull);
        if (skip) {
          await tester.tap(find.text('Omitir'));
        } else {
          await tester.pump(const Duration(seconds: 5));
        }
        await tester.pumpAndSettle();
        expect(allowed, isTrue);
        expect(find.text('Play'), findsOneWidget);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  test(
    'passes direct Unity configuration and respects ad completion',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final statuses = ['earned', 'skipped', 'cancelled', 'unavailable'];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'show');
        expect(call.arguments, {
          'gameId': gameId.trim(),
          'placementId': placementId.trim(),
          'testMode': testMode,
        });
        return statuses.removeAt(0);
      });

      expect(await EpisodeRewardedAds.show(), isTrue);
      expect(await EpisodeRewardedAds.show(), isFalse);
      expect(await EpisodeRewardedAds.show(), isFalse);
      expect(await EpisodeRewardedAds.show(), isTrue);
    },
  );
}
