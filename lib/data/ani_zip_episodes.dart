import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'catalog.dart';

typedef AniZipRelease = ({
  int? malId,
  int? kitsuId,
  int? numberedCount,
  int? specialCount,
  List<Episode> episodes,
});

class AniZipEpisodes {
  AniZipEpisodes(this._client);

  static const _headers = {
    'Accept': 'application/json',
    'User-Agent': 'ManuAnime/1.0',
  };
  static final _episodeNumber = RegExp(r'^[1-9][0-9]*$');
  static final _date = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
  static final _timestamp = RegExp(
    r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:'
    r'[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])$',
  );

  final http.Client _client;

  /// Returns numbered episodes with a published air date, including future dates.
  Future<List<Episode>?> find(int kitsuId) async {
    final release = await _find('kitsu_id', kitsuId, requireDate: true);
    final episodes = release?.episodes;
    return episodes == null || episodes.isEmpty ? null : episodes;
  }

  Future<AniZipRelease?> findByAniListId(int anilistId) =>
      _find('anilist_id', anilistId, requireDate: false);

  Future<AniZipRelease?> _find(
    String idType,
    int id, {
    required bool requireDate,
  }) async {
    if (id < 1) return null;
    final uri = Uri.https('api.ani.zip', '/mappings', {idType: '$id'});
    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return null;
      final document = jsonDecode(utf8.decode(response.bodyBytes));
      if (document is! Map<String, dynamic>) return null;
      final mappings = document['mappings'];
      final entries = document['episodes'];
      if (mappings is! Map<String, dynamic> ||
          _positiveInt(mappings[idType]) != id ||
          entries is! Map<String, dynamic>) {
        return null;
      }

      final episodes = <Episode>[];
      for (final entry in entries.entries) {
        if (!_episodeNumber.hasMatch(entry.key)) continue;
        final number = int.tryParse(entry.key);
        final data = entry.value;
        if (number == null || data is! Map<String, dynamic>) continue;
        final airedAt = _airDate(data);
        if (requireDate && airedAt == null) continue;

        final titles = data['title'];
        final title = titles is Map<String, dynamic>
            ? _text(titles['es']) ??
                  _text(titles['en']) ??
                  _text(titles['x-jat']) ??
                  _text(titles['ja'])
            : null;
        episodes.add(
          Episode(
            id:
                _positiveInt(data['anidbEid']) ??
                _positiveInt(data['tvdbId']) ??
                number,
            number: number,
            title: title ?? 'Episodio $number',
            synopsis: _text(data['overview']) ?? _text(data['summary']),
            airedAt: airedAt,
            thumbnailUrl: _imageUrl(data['image']),
            lengthMinutes:
                _positiveInt(data['runtime']) ?? _positiveInt(data['length']),
          ),
        );
      }
      episodes.sort((first, second) => first.number.compareTo(second.number));
      return (
        malId: _positiveInt(mappings['mal_id']),
        kitsuId: _positiveInt(mappings['kitsu_id']),
        numberedCount: _positiveInt(document['episodeCount']),
        specialCount: _positiveInt(document['specialCount']),
        episodes: List<Episode>.unmodifiable(episodes),
      );
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static DateTime? _airDate(Map<String, dynamic> data) {
    final stamp = _text(data['airDateUtc']);
    if (stamp != null &&
        _timestamp.hasMatch(stamp) &&
        _calendarDate(stamp.substring(0, 10)) != null) {
      return DateTime.tryParse(stamp);
    }
    // The date-only field carries no time zone. Leave it in local calendar time.
    return _calendarDate(_text(data['airDate'])) ??
        _calendarDate(_text(data['airdate']));
  }

  static DateTime? _calendarDate(String? value) {
    if (value == null || !_date.hasMatch(value)) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.year < 1) return null;
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8, 10));
    return parsed.month == month && parsed.day == day ? parsed : null;
  }

  static int? _positiveInt(Object? value) {
    final parsed = value is int ? value : int.tryParse(_text(value) ?? '');
    return parsed != null && parsed > 0 ? parsed : null;
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

  static String? _imageUrl(Object? value) {
    final uri = Uri.tryParse(_text(value) ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri.toString();
  }
}
