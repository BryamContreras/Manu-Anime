import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/offline_media_store.dart';
import 'package:manu_anime/features/player/playback_store.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('iOS reopens progress and artwork after a container change', () async {
    final original = SharedPreferencesAsyncPlatform.instance;
    final sandbox = await Directory.systemTemp.createTemp('manu-container-');
    addTearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      SharedPreferencesAsyncPlatform.instance = original;
      await sandbox.delete(recursive: true);
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = SharedPreferencesAsync();
    var container = Directory.fromUri(sandbox.uri.resolve('old/'));
    final media = OfflineMediaStore(
      documentsDirectory: () async =>
          Directory.fromUri(container.uri.resolve('Documents/')),
      supportDirectory: () async =>
          Directory.fromUri(container.uri.resolve('Support/')),
      preferences: preferences,
    );
    final history = PlaybackStore(
      preferences: preferences,
      offlineMedia: media,
    );
    final source = await File.fromUri(sandbox.uri.resolve('film.mp4'))
        .writeAsBytes([1, 2, 3]);
    final video = await media.import(
      XFile(source.path),
      cancellation: OfflineTransferCancellation(),
      onProgress: (_, _) {},
    );
    final previous = await media.fileFor(video);
    expect(previous.uri.path, contains('/old/Documents/Manu-Anime/'));
    await File.fromUri(previous.parent.uri.resolve('episode.img'))
        .writeAsBytes([4]);
    final key = 'offline:${video.id}';
    final record = PlaybackRecord(
      key: key,
      title: 'Film',
      source: previous.path,
      position: const Duration(seconds: 50),
      duration: const Duration(minutes: 20),
      updatedAt: DateTime.now(),
    );
    await history.save(record);
    final entry = 'manu.playback.v1.$key';
    expect(jsonDecode((await preferences.getString(entry))!)['source'], key);
    await preferences.setString(
      entry,
      jsonEncode({...record.toJson(), 'source': previous.path}),
    );
    container = await container.rename(
      Directory.fromUri(sandbox.uri.resolve('new/')).path,
    );
    final current = await history.read(key);
    expect(current?.position, const Duration(seconds: 50));
    expect(
      File(current!.source).uri.path,
      contains('/new/Documents/Manu-Anime/'),
    );
    expect(await File(current.source).readAsBytes(), [1, 2, 3]);
    expect(
      await (await media.artworkFor(video, episode: true))!.readAsBytes(),
      [4],
    );
    expect(jsonDecode((await preferences.getString(entry))!)['source'], key);
    final legacy = Directory.fromUri(
      container.uri.resolve('Support/videos/${video.id}/'),
    );
    await legacy.parent.create(recursive: true);
    await File(current.source).parent.rename(legacy.path);
    expect(
      (await history.read(key))!.source,
      (await media.fileFor(video)).path,
    );
    await media.delete(video);
    expect(await history.read(key), isNull);
    expect(await source.exists(), isTrue);
    expect(await media.pathForId('../film.mp4'), isNull);
  });

  test(
    'missing iOS private directory does not prevent reading settings',
    () async {
      final original = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        SharedPreferencesAsyncPlatform.instance = original;
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'manu.offline.v1.video-A1': jsonEncode({
              'id': 'video-A1',
              'title': 'Film',
              'extension': 'mp4',
              'bytes': 1,
              'savedAt': 1,
            }),
          });
      var directoryCalls = 0;
      final media = OfflineMediaStore(
        documentsDirectory: () async {
          directoryCalls++;
          throw MissingPlatformDirectoryException('No private container');
        },
      );
      final playback = PlaybackStore(offlineMedia: media);
      expect(await playback.autoNextEpisodeEnabled(), isTrue);
      expect((await media.list()).single.id, 'video-A1');
      expect(directoryCalls, 0);
      expect(await media.pathForId('video-A1'), isNull);
      expect(directoryCalls, 1);
    },
  );
}
