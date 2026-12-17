import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/features/player/episode_download_manager.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';
import 'package:manu_anime/features/player/offline_media_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory directory;
  late EpisodeDownloadManager manager;
  late OfflineMediaStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('manu-download-test-');
    store = OfflineMediaStore(
      preferences: _MemoryPreferences(),
      supportDirectory: () async => directory,
    );
    manager = EpisodeDownloadManager(store: store);
  });

  tearDown(() async {
    manager.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'uses a compatible fallback, keeps episode data and avoids duplicates',
    () async {
      final served = <String>[];
      final media = <int>[0, 0, 0, 16, ...'ftypisom'.codeUnits, 0, 0, 0, 0];
      final image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6jv8AAAAASUVORK5CYII=',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final response = request.response;
        if (request.method == 'HEAD') {
          await response.close();
          return;
        }
        final path = request.uri.path;
        served.add(path);
        final isImage = path.endsWith('.png');
        final body = switch (path) {
          '/cover.png' || '/episode.png' => image,
          '/wrong.mp4' => '<html>Servidor caído</html>'.codeUnits,
          _ => media,
        };
        if (path == '/latino.mp4') {
          expect(request.headers.value('referer'), 'https://player.example/');
        }
        response.headers.contentType = isImage
            ? ContentType('image', 'png')
            : ContentType('video', 'mp4');
        response.contentLength = body.length;
        response.add(body);
        await response.close();
      });

      EpisodeVideoSource source(
        String id,
        String extension,
        String language, {
        Future<ResolvedEpisodeVideo> Function()? resolve,
      }) => EpisodeVideoSource(
        id: id,
        server: id,
        provider: 'Proveedor',
        url: 'http://127.0.0.1:${server.port}/$id.$extension',
        language: language,
        resolve: resolve,
      );
      final selected = source('wrong', 'mp4', 'Español Latino');
      final sources = [
        source('subtitulado', 'mp4', 'Sub-Español'),
        source('playlist', 'm3u8', 'Español Latino'),
        selected,
        source(
          'latino',
          'mp4',
          'es-419',
          resolve: () async => ResolvedEpisodeVideo(
            url: 'http://127.0.0.1:${server.port}/latino.mp4',
            headers: const {'Referer': 'https://player.example/'},
          ),
        ),
      ];
      final address = 'http://127.0.0.1:${server.port}';
      final posterUrl = '$address/cover.png';
      final episodeThumbnailUrl = '$address/episode.png';
      final changes = <String?>[];
      manager.addListener(() => changes.add(manager.taskFor(31, 4)?.server));
      final download = manager.download(
        animeId: 31,
        episodeNumber: 4,
        title: 'Serie',
        episodeLabel: 'Episodio 4',
        posterUrl: posterUrl,
        loadSources: () async => sources,
        loadEpisode: () async => Episode(
          id: 109,
          number: 4,
          title: 'El cuarto capítulo',
          thumbnailUrl: episodeThumbnailUrl,
        ),
        preferredSource: selected,
      );

      final overlapping = manager.download(
        animeId: 31,
        episodeNumber: 4,
        title: 'Serie',
        episodeLabel: 'Episodio 4',
        loadSources: () async => throw StateError('Reutiliza la descarga'),
      );
      expect(overlapping, same(download));
      final saved = await download;

      expect(served.take(2), ['/wrong.mp4', '/latino.mp4']);
      expect(served.skip(2), unorderedEquals(['/cover.png', '/episode.png']));
      expect(changes, containsAllInOrder(['wrong', 'latino']));
      expect(saved.animeId, 31);
      expect(saved.episodeNumber, 4);
      expect(saved.episodeLabel, 'Episodio 4');
      expect(saved.posterUrl, posterUrl);
      expect(saved.language, 'es-419');
      expect(saved.server, 'latino');
      expect(await (await store.fileFor(saved)).readAsBytes(), media);
      expect(await (await store.fileFor(saved)).parent.parent.list().length, 1);
      final stored = (await store.list()).single;
      expect(stored.id, saved.id);
      expect(stored.episodeTitle, 'El cuarto capítulo');
      expect(stored.episodeThumbnailUrl, episodeThumbnailUrl);
      expect(await (await store.artworkFor(stored))?.readAsBytes(), image);
      expect(
        await (await store.artworkFor(stored, episode: true))?.readAsBytes(),
        image,
      );

      final reused = await manager.download(
        animeId: 31,
        episodeNumber: 4,
        title: 'Serie',
        episodeLabel: 'Episodio 4',
        loadSources: () async => throw StateError('Reutiliza el archivo'),
      );
      expect(reused.id, saved.id);
      final reusedLegacy = await manager.download(
        animeId: 0x40000000 + 91,
        legacyAnimeId: 31,
        episodeNumber: 4,
        title: 'Serie',
        episodeLabel: 'Episodio 4',
        loadSources: () async => throw StateError('Reutiliza el archivo Kitsu'),
      );
      expect(reusedLegacy.id, saved.id);
      expect(manager.active, isEmpty);
    },
  );

  test('cancels an episode during source lookup', () async {
    final sources = Completer<List<EpisodeVideoSource>>();
    final download = manager.download(
      animeId: 22,
      episodeNumber: 1,
      title: 'Serie',
      episodeLabel: 'Episodio 1',
      loadSources: () => sources.future,
    );
    final error = expectLater(
      download,
      throwsA(
        isA<OfflineTransferException>().having(
          (value) => value.message,
          'message',
          contains('canceló'),
        ),
      ),
    );

    manager.taskFor(22, 1)!.cancel();
    sources.complete([]);
    await error;
    expect(await store.list(), isEmpty);
    expect(manager.active, isEmpty);
  });
}

class _MemoryPreferences extends Fake implements SharedPreferencesAsync {
  final _values = <String, Object?>{};

  @override
  Future<Map<String, Object?>> getAll({Set<String>? allowList}) async =>
      Map.of(_values);

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }
}
