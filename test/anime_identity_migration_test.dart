import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/offline_media_store.dart';
import 'package:manu_anime/features/player/playback_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test(
    'migrates history and download metadata without touching video files',
    () async {
      final original = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'manu.playback.v1.anime:45950:3': jsonEncode({
              'key': 'anime:45950:3',
              'title': 'Serie de prueba',
              'source': 'JKAnime',
              'episodeLabel': 'Episodio 3',
              'positionMs': 120000,
              'durationMs': 1400000,
              'updatedAt': 1000,
              'completed': false,
            }),
            'manu.offline.v1.video-AbC123': jsonEncode({
              'id': 'video-AbC123',
              'title': 'Serie de prueba episodio 3',
              'extension': 'mp4',
              'bytes': 1200,
              'savedAt': 1000,
              'animeId': 45950,
              'episodeNumber': 3,
              'episodeLabel': 'Episodio 3',
            }),
          });
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);

      final playback = PlaybackStore();
      final offline = OfflineMediaStore();
      const anilistAppId = 0x40000000 + 51179;
      const identities = {
        45950: (
          id: anilistAppId,
          title: 'AniList title',
          posterUrl: 'https://img.example/poster.jpg',
        ),
      };

      expect(await playback.storedAnimeIds(), {45950});
      expect(await offline.storedAnimeIds(), {45950});
      await playback.migrateAnimeIds(identities);
      await offline.migrateAnimeIds(identities);

      final history = await playback.read('anime:$anilistAppId:3');
      expect(history?.episode?.animeId, anilistAppId);
      expect(history?.position, const Duration(minutes: 2));
      expect(history?.title, 'AniList title');
      expect((await playback.read('anime:45950:3'))?.key, history?.key);
      expect(
        await SharedPreferencesAsync().getString(
          'manu.playback.v1.anime:45950:3',
        ),
        isNull,
      );

      final downloads = await offline.list();
      expect(downloads, hasLength(1));
      expect(downloads.single.id, 'video-AbC123');
      expect(downloads.single.animeId, anilistAppId);
      expect(downloads.single.title, 'AniList title');
      expect(downloads.single.posterUrl, 'https://img.example/poster.jpg');
      expect(offline.currentAnimeId(45950), anilistAppId);
    },
  );

  test(
    'newest progress wins and later legacy writes use the migrated key',
    () async {
      final original = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({});
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);

      const legacy = 'anime:45950:3';
      const anilistAppId = 0x40000000 + 51179;
      const canonical = 'anime:$anilistAppId:3';
      final playback = PlaybackStore();
      PlaybackRecord record(String key, int seconds) => PlaybackRecord(
        key: key,
        title: 'Serie',
        source: 'Test',
        position: Duration(seconds: seconds),
        duration: const Duration(minutes: 20),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
      );
      await playback.save(record(legacy, 10));
      expect(
        (await playback.latestEpisode(anilistAppId, legacyAnimeId: 45950))?.key,
        legacy,
      );
      await playback.save(record(canonical, 20));
      await playback.migrateAnimeIds({
        45950: (id: anilistAppId, title: 'AniList title', posterUrl: null),
      });
      expect((await playback.read(canonical))?.position.inSeconds, 20);
      await playback.save(record(legacy, 30));
      final recent = await playback.recent();
      expect(recent, hasLength(1));
      expect(recent.single.key, canonical);
      expect(recent.single.position.inSeconds, 30);
    },
  );
}
