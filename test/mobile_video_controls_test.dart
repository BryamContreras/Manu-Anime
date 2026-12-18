import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/fullscreen_video.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _TestVideoController extends Fake implements VideoController {
  _TestVideoController(this.player);

  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

class _TestPlayer extends PlatformPlayer {
  _TestPlayer() : super(configuration: const PlayerConfiguration()) {
    state = const PlayerState(
      playing: true,
      position: Duration(seconds: 30),
      duration: Duration(minutes: 1),
    );
  }
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'mobile video controls toggle and respond to one tap on $platform',
      (tester) async {
        final compactVideo = platform == TargetPlatform.iOS;
        if (compactVideo) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 180);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
        }
        final player = Player(platformPlayer: _TestPlayer());
        final controller = _TestVideoController(player);
        addTearDown(controller.notifier.dispose);
        final seeks = <Duration>[];
        var paused = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: FullscreenVideo(
              player: player,
              controller: controller,
              title: 'Video',
              showHeader: !compactVideo,
              showOpeningSkip: compactVideo,
              onExit: () {},
              onSeek: (position) async => seeks.add(position),
              onTogglePlayback: () async => paused++,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final pause = find.byTooltip('Pausar').hitTestable();
        final rewind = find.byTooltip('Retroceder 10 segundos').hitTestable();
        final forward = find.byTooltip('Avanzar 10 segundos').hitTestable();
        final timeline = find.byType(Slider).hitTestable();

        expect(pause, findsOneWidget);
        expect(timeline, findsOneWidget);
        await tester.tap(rewind);
        await tester.pump();
        await tester.tap(forward);
        await tester.pump();
        expect(seeks, [
          const Duration(seconds: 20),
          const Duration(seconds: 40),
        ]);
        await tester.tap(pause);
        await tester.pump();
        expect(paused, 1);

        // Tap the middle of the video above the transport buttons.
        final area = tester.getRect(find.byType(FullscreenVideo));
        final emptySpace = Offset(
          area.center.dx,
          area.top + (compactVideo ? 8 : area.height / 3),
        );
        await tester.tapAt(emptySpace);
        await tester.pumpAndSettle();
        expect(pause, findsNothing);
        expect(timeline, findsNothing);
        await tester.tapAt(emptySpace);
        await tester.pumpAndSettle();
        expect(pause, findsOneWidget);
        expect(timeline, findsOneWidget);
        expect(paused, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await player.dispose();
      },
      variant: TargetPlatformVariant({platform}),
    );
  }
}
