import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Fetches title spellings from the AniList record linked by the exact MAL ID.
/// The cache is process-local; no fuzzy or sequel-number matching is used.
class AniListTitleAliases {
  AniListTitleAliases(this._client);

  final http.Client _client;
  final _cache = <int, List<String>>{};
  final _pending = <int, Future<List<String>>>{};

  Future<List<String>> forMalId(int malId) async {
    final saved = _cache[malId];
    if (saved != null) return saved;
    return _pending.putIfAbsent(malId, () async {
      try {
        final titles = await _fetch(malId);
        if (titles.isNotEmpty) {
          _cache[malId] = titles;
          if (_cache.length > 64) _cache.remove(_cache.keys.first);
        }
        return titles;
      } finally {
        _pending.remove(malId);
      }
    });
  }

  Future<List<String>> _fetch(int malId) async {
    final response = await _client
        .post(
          Uri.https('graphql.anilist.co'),
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'User-Agent': 'ManuAnime/1.0',
          },
          body: jsonEncode({
            'query': r'''
              query ($malId: Int!) {
                Media(idMal: $malId, type: ANIME) {
                  idMal
                  title { romaji english native }
                  synonyms
                }
              }
            ''',
            'variables': {'malId': malId},
          }),
        )
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return const [];

    final document = jsonDecode(utf8.decode(response.bodyBytes));
    if (document is! Map<String, dynamic>) return const [];
    final data = document['data'];
    if (data is! Map<String, dynamic>) return const [];
    final media = data['Media'];
    if (media is! Map<String, dynamic> || media['idMal'] != malId) {
      return const [];
    }

    final titles = <String>{};
    final title = media['title'];
    if (title is Map<String, dynamic>) {
      for (final key in const ['romaji', 'english', 'native']) {
        final value = title[key];
        if (value is String && value.trim().isNotEmpty) {
          titles.add(value.trim());
        }
      }
    }
    final synonyms = media['synonyms'];
    if (synonyms is List) {
      for (final value in synonyms.whereType<String>()) {
        if (value.trim().isNotEmpty) titles.add(value.trim());
      }
    }
    return titles.toList(growable: false);
  }
}
