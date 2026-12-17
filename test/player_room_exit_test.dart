// ignore_for_file: depend_on_referenced_packages

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/player_room_options.dart';
import 'package:manu_anime/features/player/player_screen.dart';
import 'package:manu_anime/features/rooms/room_client.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final remote in [true, false]) {
    testWidgets(
      remote
          ? 'a closed room returns home while the player waits for video'
          : 'mobile back leaves a waiting room and returns home',
      (tester) async {
        final room = _WaitingRoom();
        final navigatorKey = GlobalKey<NavigatorState>();
        var returnedHome = 0;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: Text('Inicio')),
          ),
        );
        navigatorKey.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => PlayerScreen(
              onRoomEnded: () {
                returnedHome++;
                navigatorKey.currentState!.popUntil((route) => route.isFirst);
              },
              roomOptions: PlayerRoomOptions(
                animeId: 12,
                episode: 1,
                movie: false,
                endpoint: (_) async => null,
                loadSources: (_) async => [],
                hasEpisode: (_) async => true,
                session: room,
              ),
            ),
          ),
        );
        // The waiting screen continuously animates its loading indicator.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(PlayerScreen), findsOneWidget);

        if (remote) {
          room.end();
        } else {
          await tester.tap(find.byType(BackButton));
        }
        await tester.pumpAndSettle();

        expect(find.text('Inicio'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(returnedHome, 1);
        expect(room.leaves, 1);
        expect(room.disposals, 1);
      },
    );
  }
}

class _WaitingRoom extends ChangeNotifier implements RoomSession {
  int leaves = 0;
  int disposals = 0;

  @override
  RoomConnectionStatus status = RoomConnectionStatus.reconnecting;

  @override
  bool get connected => false;

  @override
  bool get hostConnected => true;

  @override
  bool get isHost => false;

  @override
  final state = const RoomPlaybackState(
    media: RoomMedia(
      animeId: 12,
      episode: 1,
      sourceId: 'source',
      language: 'subtitled',
    ),
    position: Duration.zero,
    playing: false,
    revision: 1,
    updatedAtMs: 0,
  );

  @override
  String? get errorMessage => null;

  void end() {
    status = RoomConnectionStatus.ended;
    notifyListeners();
  }

  @override
  Future<void> leave() async => leaves++;

  @override
  void dispose() {
    disposals++;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
