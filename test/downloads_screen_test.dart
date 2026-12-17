import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/features/player/downloads_screen.dart';
import 'package:manu_anime/features/player/offline_media_store.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('groups downloads by anime and orders their episodes', (
    tester,
  ) async {
    final originalPreferences = SharedPreferencesAsyncPlatform.instance;
    final originalPaths = PathProviderPlatform.instance;
    final directory = Directory.systemTemp.createTempSync('manu-downloads-ui-');
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance = originalPreferences;
      PathProviderPlatform.instance = originalPaths;
      final videos = Directory.fromUri(directory.uri.resolve('videos/'));
      if (videos.existsSync()) videos.deleteSync();
      directory.deleteSync();
    });

    OfflineVideo record(
      String id,
      String title, {
      int? animeId,
      int? episodeNumber,
    }) => OfflineVideo(
      id: id,
      title: title,
      extension: 'mp4',
      bytes: 1024,
      savedAt: DateTime(2026, 1, episodeNumber ?? 1),
      animeId: animeId,
      episodeNumber: episodeNumber,
      language: animeId == null ? null : 'Español Latino',
    );

    final records = [
      record('video-a', 'Serie A', animeId: 23, episodeNumber: 8),
      record('video-b', 'Serie A', animeId: 23, episodeNumber: 2),
      record('video-c', 'Serie B', animeId: 456, episodeNumber: 1),
      record('video-d', 'archivo.mp4'),
    ];
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          for (final record in records)
            'manu.offline.v1.${record.id}': jsonEncode(record.toJson()),
        });
    PathProviderPlatform.instance = _TemporaryPaths(directory.path);

    final requests = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadsScreen(
          loadEpisode: (id, number) async {
            requests.add((id, number));
            return Episode(id: number, number: number, title: 'Título $number');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Serie A'), findsOneWidget);
    expect(find.text('Serie B'), findsOneWidget);
    expect(find.text('2 descargas'), findsOneWidget);
    expect(find.text('archivo.mp4'), findsOneWidget);
    expect(find.text('Episodio 8'), findsNothing);
    expect(requests, isEmpty);

    await tester.tap(find.text('Serie A'));
    await tester.pumpAndSettle();

    expect(find.text('Serie B'), findsNothing);
    expect(find.text('archivo.mp4'), findsNothing);
    final second = find.text('Episodio 2');
    final eighth = find.text('Episodio 8');
    expect(
      tester.getTopLeft(second).dy,
      lessThan(tester.getTopLeft(eighth).dy),
    );
    expect(find.textContaining('Título 2 · Doblado'), findsOneWidget);
    expect(find.textContaining('Español Latino'), findsNothing);
    expect(requests, [(23, 2), (23, 8)]);

    const anilistId = 0x40000000 + 81;
    await OfflineMediaStore.instance.migrateAnimeIds({
      23: (id: anilistId, title: 'Serie A', posterUrl: null),
    });
    await tester.pumpAndSettle();
    expect(second, findsOneWidget);
    expect(eighth, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}
