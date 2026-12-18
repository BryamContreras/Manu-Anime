import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'saved_anime_identity.dart';

typedef OfflineEpisodeInfo = ({
  int animeId,
  int episodeNumber,
  String episodeLabel,
  String? posterUrl,
  String? episodeTitle,
  String? episodeThumbnailUrl,
  String? language,
  String? provider,
  String? server,
});

class OfflineVideo {
  const OfflineVideo({
    required this.id,
    required this.title,
    required this.extension,
    required this.bytes,
    required this.savedAt,
    this.animeId,
    this.episodeNumber,
    this.episodeLabel,
    this.posterUrl,
    this.episodeTitle,
    this.episodeThumbnailUrl,
    this.language,
    this.provider,
    this.server,
  });

  final String id;
  final String title;
  final String extension;
  final int bytes;
  final DateTime savedAt;
  final int? animeId;
  final int? episodeNumber;
  final String? episodeLabel;
  final String? posterUrl;
  final String? episodeTitle;
  final String? episodeThumbnailUrl;
  final String? language;
  final String? provider;
  final String? server;

  factory OfflineVideo.fromJson(Map<String, Object?> json) => OfflineVideo(
    id: json['id'] as String,
    title: json['title'] as String,
    extension: json['extension'] as String,
    bytes: json['bytes'] as int,
    savedAt: DateTime.fromMillisecondsSinceEpoch(json['savedAt'] as int),
    animeId: json['animeId'] as int?,
    episodeNumber: json['episodeNumber'] as int?,
    episodeLabel: json['episodeLabel'] as String?,
    posterUrl: json['posterUrl'] as String?,
    episodeTitle: json['episodeTitle'] as String?,
    episodeThumbnailUrl: json['episodeThumbnailUrl'] as String?,
    language: json['language'] as String?,
    provider: json['provider'] as String?,
    server: json['server'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'extension': extension,
    'bytes': bytes,
    'savedAt': savedAt.millisecondsSinceEpoch,
    if (animeId != null) 'animeId': animeId,
    if (episodeNumber != null) 'episodeNumber': episodeNumber,
    if (episodeLabel != null) 'episodeLabel': episodeLabel,
    if (posterUrl != null) 'posterUrl': posterUrl,
    if (episodeTitle != null) 'episodeTitle': episodeTitle,
    if (episodeThumbnailUrl != null) 'episodeThumbnailUrl': episodeThumbnailUrl,
    if (language != null) 'language': language,
    if (provider != null) 'provider': provider,
    if (server != null) 'server': server,
  };
}

class OfflineTransferException implements Exception {
  const OfflineTransferException(this.message);

  final String message;
}

class OfflineTransferCancellation {
  bool _canceled = false;
  HttpClient? _client;

  bool get isCanceled => _canceled;

  void cancel() {
    _canceled = true;
    _client?.close(force: true);
  }

  void _check() {
    if (_canceled) {
      throw const OfflineTransferException('Se canceló la transferencia.');
    }
  }
}

typedef TransferProgress = void Function(int downloaded, int? total);

class OfflineMediaStore {
  OfflineMediaStore({
    SharedPreferencesAsync? preferences,
    Future<Directory> Function()? supportDirectory,
    Future<Directory> Function()? documentsDirectory,
  }) : _preferences = preferences ?? SharedPreferencesAsync(),
       _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  static final instance = OfflineMediaStore();
  static const _prefix = 'manu.offline.v1.';
  static const _posterFileName = 'poster.img';
  static const _episodeFileName = 'episode.img';
  static const _artworkLimit = 2 * 1024 * 1024;
  static final _videoId = RegExp(r'^video-[a-zA-Z0-9]+$');
  static const _extensions = {
    'mp4',
    'mkv',
    'webm',
    'mov',
    'm4v',
    'avi',
    'ts',
    'mpeg',
    'mpg',
  };

  final SharedPreferencesAsync _preferences;
  final Future<Directory> Function() _supportDirectory;
  final Future<Directory> Function() _documentsDirectory;
  final _revision = ValueNotifier(0);
  Future<void> _lastWrite = Future<void>.value();
  final _migratedAnimeIds = <int, SavedAnimeIdentity>{};

  Listenable get changes => _revision;

  int currentAnimeId(int id) => _migratedAnimeIds[id]?.id ?? id;

  // Resolve the sandbox on each access. Its absolute path can change after
  // an update or a new signature, even when the files are preserved.
  Future<Directory> _root() async => defaultTargetPlatform == TargetPlatform.iOS
      ? Directory.fromUri(
          (await _documentsDirectory()).uri.resolve('Manu-Anime/'),
        )
      : _supportRoot();

  Future<Directory> _supportRoot() async =>
      Directory.fromUri((await _supportDirectory()).uri.resolve('videos/'));

  Future<List<OfflineVideo>> list() async {
    final result = (await _readVideos()).values.toList();
    result.sort((left, right) => right.savedAt.compareTo(left.savedAt));
    return result;
  }

  Future<Map<String, OfflineVideo>> _readVideos() async {
    await _lastWrite;
    return _readVideoEntries();
  }

  Future<Map<String, OfflineVideo>> _readVideoEntries() async {
    final items = await _preferences.getAll();
    final result = <String, OfflineVideo>{};
    for (final entry in items.entries) {
      if (!entry.key.startsWith(_prefix) || entry.value is! String) continue;
      try {
        final data = jsonDecode(entry.value as String);
        if (data is! Map<String, Object?>) continue;
        final video = OfflineVideo.fromJson(data);
        if (_validVideo(video)) result[entry.key] = video;
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return result;
  }

  Future<Set<int>> storedAnimeIds() async => {
    for (final video in (await _readVideos()).values) ?video.animeId,
  };

  Future<void> migrateAnimeIds(Map<int, SavedAnimeIdentity> identities) {
    if (identities.isEmpty) return Future<void>.value();
    return _write(() async {
      for (final entry in (await _readVideoEntries()).entries) {
        final identity = identities[entry.value.animeId];
        if (identity == null || identity.id == entry.value.animeId) continue;
        await _preferences.setString(
          entry.key,
          jsonEncode(_withIdentity(entry.value, identity).toJson()),
        );
      }
      _migratedAnimeIds.addAll(identities);
    });
  }

  Future<OfflineVideo?> findEpisode(
    int animeId,
    int episodeNumber, {
    int? legacyAnimeId,
  }) async {
    final videos = await list();
    final id = currentAnimeId(animeId);
    for (final video in videos) {
      if (video.episodeNumber != episodeNumber ||
          video.animeId == null ||
          (video.animeId != id && video.animeId != legacyAnimeId)) {
        continue;
      }
      final file = await fileFor(video);
      try {
        if (await file.length() == video.bytes) return video;
      } on PathNotFoundException {
        // A manually removed copy can be downloaded again.
      }
    }
    return null;
  }

  OfflineVideo _withIdentity(OfflineVideo video, SavedAnimeIdentity identity) =>
      OfflineVideo.fromJson({
        ...video.toJson(),
        'animeId': identity.id,
        'title': identity.title,
        'posterUrl': ?identity.posterUrl,
      });

  Future<void> _write(Future<void> Function() mutate) {
    final write = _lastWrite.then((_) async {
      await mutate();
      _revision.value++;
    });
    _lastWrite = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  bool _validVideo(OfflineVideo video) =>
      _videoId.hasMatch(video.id) && _extensions.contains(video.extension);

  Future<File> fileFor(OfflineVideo video) async {
    if (!_validVideo(video)) {
      throw const OfflineTransferException('Ese video no está disponible.');
    }
    final path = '${video.id}/video.${video.extension}';
    final file = File.fromUri((await _root()).uri.resolve(path));
    if (defaultTargetPlatform == TargetPlatform.iOS && !await file.exists()) {
      final legacy = File.fromUri((await _supportRoot()).uri.resolve(path));
      if (await legacy.exists()) return legacy;
    }
    return file;
  }

  Future<String?> pathForId(String id) async {
    if (!_videoId.hasMatch(id)) return null;
    await _lastWrite;
    final raw = await _preferences.getString('$_prefix$id');
    if (raw == null) return null;
    try {
      final video = OfflineVideo.fromJson(
        jsonDecode(raw) as Map<String, Object?>,
      );
      if (video.id != id || !_validVideo(video)) return null;
      final file = await fileFor(video);
      return await file.length() == video.bytes ? file.path : null;
    } on MissingPlatformDirectoryException {
      return null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<File?> artworkFor(OfflineVideo video, {bool episode = false}) async {
    final media = await fileFor(video);
    final artwork = File.fromUri(
      media.parent.uri.resolve(episode ? _episodeFileName : _posterFileName),
    );
    return await artwork.exists() ? artwork : null;
  }

  Future<void> delete(OfflineVideo video) async {
    final file = await fileFor(video);
    try {
      await file.delete();
    } on PathNotFoundException {
      // Remove the saved entry even if the media file is already missing.
    }
    await _write(() => _preferences.remove('$_prefix${video.id}'));
    await _deleteArtwork(file.parent);
    try {
      await file.parent.delete();
    } on FileSystemException {
      // The media file has already been removed.
    }
  }

  Future<OfflineVideo> import(
    XFile file, {
    required OfflineTransferCancellation cancellation,
    required TransferProgress onProgress,
  }) async {
    final extension = _extension(file.name);
    if (extension == null) {
      throw const OfflineTransferException(
        'Selecciona un archivo de video como MP4, MKV o WebM.',
      );
    }
    return _save(
      input: file.openRead(),
      title: file.name,
      extension: extension,
      length: await file.length(),
      cancellation: cancellation,
      onProgress: onProgress,
    );
  }

  Future<OfflineVideo> download(
    Uri url, {
    String? title,
    OfflineEpisodeInfo? episode,
    Map<String, String> headers = const {},
    required OfflineTransferCancellation cancellation,
    required TransferProgress onProgress,
  }) async {
    if (isStreamingPlaylist(url)) {
      throw const OfflineTransferException(
        'Usa un enlace a un archivo de video para guardarlo sin conexión.',
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    cancellation._client = client;
    try {
      cancellation._check();
      final request = await client.getUrl(url);
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw OfflineTransferException(
          'El servidor respondió con el código ${response.statusCode}.',
        );
      }
      final mediaType = response.headers.contentType;
      final redirected = response.redirects.isEmpty
          ? url
          : url.resolveUri(response.redirects.last.location);
      var name = redirected.pathSegments.isEmpty
          ? ''
          : redirected.pathSegments.last;
      final extension = _extension(name) ?? _extensionForMimeType(mediaType);
      final looksLikeVideo =
          mediaType == null ||
          mediaType.primaryType == 'video' ||
          mediaType.mimeType == 'application/octet-stream';
      if (!looksLikeVideo || extension == null) {
        throw const OfflineTransferException(
          'El enlace debe entregar un archivo de video directamente.',
        );
      }
      if (name.isEmpty) name = '${url.host}.$extension';
      final stream = response.timeout(const Duration(seconds: 35));
      return await _save(
        input: episode == null ? stream : _validateMedia(stream, extension),
        title: title ?? name,
        episode: episode,
        extension: extension,
        length:
            response.contentLength < 0 ||
                response.compressionState ==
                    HttpClientResponseCompressionState.decompressed
            ? null
            : response.contentLength,
        cancellation: cancellation,
        onProgress: onProgress,
      );
    } finally {
      client.close(force: true);
      cancellation._client = null;
    }
  }

  Stream<List<int>> _validateMedia(
    Stream<List<int>> source,
    String extension,
  ) async* {
    final prefix = <int>[];
    var validated = false;
    await for (final chunk in source) {
      if (!validated) {
        final needed = 12 - prefix.length;
        prefix.addAll(chunk.take(needed));
        if (prefix.length == 12) {
          if (!_validMediaHeader(prefix, extension)) {
            throw const OfflineTransferException(
              'El servidor no entregó un archivo de video válido.',
            );
          }
          validated = true;
          yield prefix;
          yield chunk.skip(needed).toList();
        }
      } else {
        yield chunk;
      }
    }
    if (!validated) {
      throw const OfflineTransferException(
        'El archivo de video quedó incompleto.',
      );
    }
  }

  bool _validMediaHeader(List<int> prefix, String extension) {
    final tag = ascii.decode(prefix.sublist(4, 8), allowInvalid: true);
    return switch (extension) {
      'mp4' || 'm4v' || 'mov' => const {
        'ftyp',
        'moov',
        'mdat',
        'wide',
        'free',
        'skip',
        'styp',
        'moof',
      }.contains(tag),
      'mkv' ||
      'webm' => listEquals(prefix.take(4).toList(), const [26, 69, 223, 163]),
      'avi' =>
        ascii.decode(prefix.take(4).toList(), allowInvalid: true) == 'RIFF' &&
            ascii.decode(prefix.sublist(8, 12), allowInvalid: true) == 'AVI ',
      'ts' => prefix[0] == 0x47 || prefix[4] == 0x47,
      _ => prefix[0] == 0 && prefix[1] == 0 && prefix[2] == 1,
    };
  }

  String? _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0) return null;
    final extension = name.substring(dot + 1).toLowerCase();
    return _extensions.contains(extension) ? extension : null;
  }

  String? _extensionForMimeType(ContentType? type) => switch (type?.mimeType) {
    'video/mp4' => 'mp4',
    'video/x-matroska' => 'mkv',
    'video/webm' => 'webm',
    'video/quicktime' => 'mov',
    'video/mpeg' => 'mpeg',
    'video/mp2t' => 'ts',
    'video/x-msvideo' => 'avi',
    _ => null,
  };

  Future<void> _cacheArtwork(
    Directory directory,
    String name,
    String? url,
  ) async {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return;
    }
    final client = HttpClient();
    try {
      final bytes = await _readArtwork(
        client,
        uri,
      ).timeout(const Duration(seconds: 4));
      if (bytes != null) {
        await File.fromUri(directory.uri.resolve(name)).writeAsBytes(bytes);
      }
    } on Exception {
      // The video remains available when its artwork cannot be copied.
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List?> _readArtwork(HttpClient client, Uri uri) async {
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.primaryType != 'image' ||
        response.contentLength > _artworkLimit) {
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _artworkLimit) return null;
      bytes.add(chunk);
    }
    return bytes.isEmpty ? null : bytes.takeBytes();
  }

  Future<void> _deleteArtwork(Directory directory) async {
    for (final name in const [_posterFileName, _episodeFileName]) {
      final file = File.fromUri(directory.uri.resolve(name));
      try {
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // Removal of the saved video does not depend on its artwork.
      }
    }
  }

  Future<OfflineVideo> _save({
    required Stream<List<int>> input,
    required String title,
    required String extension,
    required int? length,
    OfflineEpisodeInfo? episode,
    required OfflineTransferCancellation cancellation,
    required TransferProgress onProgress,
  }) async {
    cancellation._check();
    final root = await (await _root()).create(recursive: true);
    final directory = await root.createTemp('video-');
    final id = directory.uri.pathSegments.where((part) => part.isNotEmpty).last;
    final partial = File.fromUri(directory.uri.resolve('video.part'));
    final destination = File.fromUri(directory.uri.resolve('video.$extension'));
    final stopwatch = Stopwatch()..start();
    var received = 0;
    try {
      final output = await partial.open(mode: FileMode.write);
      try {
        await for (final chunk in input) {
          cancellation._check();
          await output.writeFrom(chunk);
          received += chunk.length;
          if (stopwatch.elapsedMilliseconds >= 100) {
            onProgress(received, length);
            stopwatch.reset();
          }
        }
      } finally {
        await output.close();
      }
      cancellation._check();
      if (received == 0 || (length != null && received != length)) {
        throw const OfflineTransferException(
          'El archivo de video quedó incompleto.',
        );
      }
      await partial.rename(destination.path);
      if (episode != null) {
        await Future.wait([
          _cacheArtwork(directory, _posterFileName, episode.posterUrl),
          _cacheArtwork(
            directory,
            _episodeFileName,
            episode.episodeThumbnailUrl,
          ),
        ]);
      }
      var record = OfflineVideo(
        id: id,
        title: title,
        extension: extension,
        bytes: received,
        savedAt: DateTime.now(),
        animeId: episode?.animeId,
        episodeNumber: episode?.episodeNumber,
        episodeLabel: episode?.episodeLabel,
        posterUrl: episode?.posterUrl,
        episodeTitle: episode?.episodeTitle,
        episodeThumbnailUrl: episode?.episodeThumbnailUrl,
        language: episode?.language,
        provider: episode?.provider,
        server: episode?.server,
      );
      onProgress(received, length);
      cancellation._check();
      await _write(() {
        final identity = _migratedAnimeIds[record.animeId];
        if (identity != null) record = _withIdentity(record, identity);
        return _preferences.setString(
          '$_prefix$id',
          jsonEncode(record.toJson()),
        );
      });
      return record;
    } catch (_) {
      await _deleteArtwork(directory);
      try {
        if (await partial.exists()) await partial.delete();
        if (await destination.exists()) await destination.delete();
        await directory.delete();
      } on FileSystemException {
        // Keep the original transfer error.
      }
      rethrow;
    }
  }
}

bool isStreamingPlaylist(Uri uri) {
  final path = uri.path.toLowerCase();
  return path.endsWith('.m3u8') || path.endsWith('.mpd');
}
