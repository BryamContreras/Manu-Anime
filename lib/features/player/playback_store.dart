import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'offline_media_store.dart';
import 'saved_anime_identity.dart';

class PlaybackRecord {
  const PlaybackRecord({
    required this.key,
    required this.title,
    required this.source,
    required this.position,
    required this.duration,
    required this.updatedAt,
    this.episodeLabel,
    this.posterUrl,
    this.serverId,
    this.completed = false,
  });

  final String key;
  final String title;
  final String source;
  final String? episodeLabel;
  final String? posterUrl;
  final String? serverId;
  final Duration position;
  final Duration duration;
  final DateTime updatedAt;
  final bool completed;

  static final _episodeKey = RegExp(r'^anime:([1-9][0-9]*):([1-9][0-9]*)$');

  ({int animeId, int number})? get episode {
    final match = _episodeKey.firstMatch(key);
    if (match == null) return null;
    final animeId = int.tryParse(match[1]!);
    final number = int.tryParse(match[2]!);
    return animeId == null || number == null
        ? null
        : (animeId: animeId, number: number);
  }

  double get watchedFraction => duration.inMilliseconds == 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);

  factory PlaybackRecord.fromJson(Map<String, Object?> json) => PlaybackRecord(
    key: json['key'] as String,
    title: json['title'] as String,
    source: json['source'] as String,
    episodeLabel: json['episodeLabel'] as String?,
    posterUrl: json['posterUrl'] as String?,
    serverId: json['serverId'] as String?,
    position: Duration(milliseconds: json['positionMs'] as int),
    duration: Duration(milliseconds: json['durationMs'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(json['updatedAt'] as int),
    completed: json['completed'] == true,
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'title': title,
    'source': key.startsWith('offline:') ? key : source,
    'episodeLabel': episodeLabel,
    'posterUrl': posterUrl,
    'serverId': serverId,
    'positionMs': position.inMilliseconds,
    'durationMs': duration.inMilliseconds,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'completed': completed,
  };
}

class PlaybackStore {
  PlaybackStore({
    SharedPreferencesAsync? preferences,
    OfflineMediaStore? offlineMedia,
  }) : _preferences = preferences ?? SharedPreferencesAsync(),
       _offlineMedia =
           offlineMedia ?? OfflineMediaStore(preferences: preferences);

  static final instance = PlaybackStore(
    offlineMedia: OfflineMediaStore.instance,
  );
  static const _prefix = 'manu.playback.v1.';
  static const _resumePreference = 'manu.settings.autoResume';
  static const _nextEpisodePreference = 'manu.settings.autoNextEpisode';
  final SharedPreferencesAsync _preferences;
  final OfflineMediaStore _offlineMedia;
  final _migratedAnimeIds = <int, SavedAnimeIdentity>{};
  Future<void> _lastWrite = Future<void>.value();

  Future<bool> autoResumeEnabled() async =>
      await _preferences.getBool(_resumePreference) ?? true;

  Future<void> setAutoResumeEnabled(bool enabled) =>
      _preferences.setBool(_resumePreference, enabled);

  Future<bool> autoNextEpisodeEnabled() async =>
      await _preferences.getBool(_nextEpisodePreference) ?? true;

  Future<void> setAutoNextEpisodeEnabled(bool enabled) =>
      _preferences.setBool(_nextEpisodePreference, enabled);

  Future<PlaybackRecord?> read(String key, {int? legacyAnimeId}) async {
    await _lastWrite;
    final newKey = _currentKey(key);
    final match = PlaybackRecord._episodeKey.firstMatch(key);
    final oldKey = newKey != key
        ? key
        : legacyAnimeId != null && match != null
        ? 'anime:$legacyAnimeId:${match[2]}'
        : key;
    if (newKey == oldKey || _currentKey(oldKey) == newKey && newKey == key) {
      final raw = await _preferences.getString('$_prefix$newKey');
      final record = _decode(raw);
      if (record == null || !key.startsWith('offline:')) return record;
      if (record.key != key) return null;
      final path = await _offlineMedia.pathForId(
        key.substring('offline:'.length),
      );
      if (path == null) return null;
      if (record.source != key) {
        // Migrate the old absolute path without overwriting newer progress.
        final write = _lastWrite.then((_) async {
          if (await _preferences.getString('$_prefix$key') == raw) {
            await _preferences.setString(
              '$_prefix$key',
              jsonEncode(record.toJson()),
            );
          }
        });
        _lastWrite = write.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        );
        await write;
      }
      return PlaybackRecord.fromJson({...record.toJson(), 'source': path});
    }
    final values = await _preferences.getAll(
      allowList: {'$_prefix$newKey', '$_prefix$oldKey'},
    );
    final current = _decode(values['$_prefix$newKey']);
    final legacy = _decode(values['$_prefix$oldKey']);
    return current == null ||
            (legacy != null && legacy.updatedAt.isAfter(current.updatedAt))
        ? legacy
        : current;
  }

  Future<List<PlaybackRecord>> recent() async {
    await _lastWrite;
    final values = await _preferences.getAll();
    final records = <PlaybackRecord>[];
    for (final entry in values.entries) {
      if (!entry.key.startsWith(_prefix)) continue;
      final record = _decode(entry.value);
      if (record != null && record.position > Duration.zero) {
        records.add(record);
      }
    }
    records.sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    return records;
  }

  Future<Set<int>> storedAnimeIds() async {
    await _lastWrite;
    final keys = await _preferences.getKeys();
    return {
      for (final key in keys)
        if (key.startsWith('${_prefix}anime:'))
          if (_animeIdFromKey(key.substring(_prefix.length)) case final int id)
            id,
    };
  }

  Future<void> migrateAnimeIds(Map<int, SavedAnimeIdentity> identities) {
    if (identities.isEmpty) return Future<void>.value();
    final write = _lastWrite.then((_) async {
      if (identities.entries.every((entry) {
        return _migratedAnimeIds[entry.key]?.id == entry.value.id;
      })) {
        return;
      }
      final values = await _preferences.getAll();
      final written = <String, PlaybackRecord>{};
      for (final entry in values.entries) {
        if (!entry.key.startsWith('${_prefix}anime:')) continue;
        final record = _decode(entry.value);
        final episode = record?.episode;
        if (record == null || episode == null) continue;
        final identity = identities[episode.animeId];
        if (identity == null || identity.id == episode.animeId) continue;
        final replacement = _rekey(record, identity, episode.number);
        final destination = '$_prefix${replacement.key}';
        if (destination == entry.key) continue;
        final existing = written[destination] ?? _decode(values[destination]);
        if (existing == null || record.updatedAt.isAfter(existing.updatedAt)) {
          final encoded = jsonEncode(replacement.toJson());
          await _preferences.setString(destination, encoded);
          written[destination] = replacement;
        }
        await _preferences.remove(entry.key);
      }
      _migratedAnimeIds.addAll(identities);
    });
    _lastWrite = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<PlaybackRecord?> latestEpisode(
    int animeId, {
    int? legacyAnimeId,
  }) async {
    await _lastWrite;
    final id = _migratedAnimeIds[animeId]?.id ?? animeId;
    final prefix = '${_prefix}anime:$id:';
    final legacyPrefix = legacyAnimeId != null
        ? '${_prefix}anime:$legacyAnimeId:'
        : null;
    PlaybackRecord? latest;
    for (final entry in (await _preferences.getAll()).entries) {
      if (!entry.key.startsWith(prefix) &&
          (legacyPrefix == null || !entry.key.startsWith(legacyPrefix))) {
        continue;
      }
      final record = _decode(entry.value);
      if (record != null &&
          record.position > Duration.zero &&
          (latest == null || record.updatedAt.isAfter(latest.updatedAt))) {
        latest = record;
      }
    }
    return latest;
  }

  Future<void> save(PlaybackRecord record) {
    final write = _lastWrite.then((_) {
      final episode = record.episode;
      final identity = _migratedAnimeIds[episode?.animeId];
      final current = episode != null && identity != null
          ? _rekey(record, identity, episode.number)
          : record;
      return _preferences.setString(
        '$_prefix${current.key}',
        jsonEncode(current.toJson()),
      );
    });
    _lastWrite = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<void> remove(String key) {
    final write = _lastWrite.then((_) {
      return _preferences.remove('$_prefix${_currentKey(key)}');
    });
    _lastWrite = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<void> removeFromContinueWatching(PlaybackRecord record) {
    final write = _lastWrite.then((_) async {
      final keys = (await _preferences.getKeys())
          .where((key) => key.startsWith(_prefix))
          .map((key) => key.substring(_prefix.length))
          .toList();
      final hasOfflineHistory =
          record.key.startsWith('offline:') ||
          keys.any((key) => key.startsWith('offline:'));
      final offlineAnimeIds = <String, int>{
        if (hasOfflineHistory)
          for (final video in await _offlineMedia.list())
            'offline:${video.id}': ?video.animeId,
      };

      int? seriesId(String key) {
        final id = _animeIdFromKey(key) ?? offlineAnimeIds[key];
        return _migratedAnimeIds[id]?.id ?? id;
      }

      final target = seriesId(record.key);
      final toRemove = {
        '$_prefix${_currentKey(record.key)}',
        if (target != null)
          for (final key in keys)
            if (seriesId(key) == target) '$_prefix$key',
      };
      await _preferences.clear(allowList: toRemove);
    });
    _lastWrite = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  String _currentKey(String key) {
    final match = PlaybackRecord._episodeKey.firstMatch(key);
    if (match == null) return key;
    final identity = _migratedAnimeIds[int.tryParse(match[1]!)];
    return identity == null ? key : 'anime:${identity.id}:${match[2]}';
  }

  int? _animeIdFromKey(String key) {
    final match = PlaybackRecord._episodeKey.firstMatch(key);
    return match == null ? null : int.tryParse(match[1]!);
  }

  PlaybackRecord _rekey(
    PlaybackRecord record,
    SavedAnimeIdentity identity,
    int episode,
  ) => PlaybackRecord(
    key: 'anime:${identity.id}:$episode',
    title: identity.title,
    source: record.source,
    episodeLabel: record.episodeLabel,
    posterUrl: identity.posterUrl ?? record.posterUrl,
    serverId: record.serverId,
    position: record.position,
    duration: record.duration,
    updatedAt: record.updatedAt,
    completed: record.completed,
  );

  PlaybackRecord? _decode(Object? value) {
    if (value is! String) return null;
    try {
      final json = jsonDecode(value);
      if (json is Map<String, Object?>) return PlaybackRecord.fromJson(json);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
    return null;
  }
}
