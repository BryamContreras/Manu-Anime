import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class AniListCatalog {
  AniListCatalog(this._client);

  final http.Client _client;
  DateTime? _retryAt;

  static const listFields = r'''
    id idMal
    title { romaji english native }
    synonyms
    coverImage { large extraLarge }
    bannerImage
    startDate { year month day }
    episodes averageScore format status genres
    tags { name }
    siteUrl
  ''';

  static const detailFields = r'''
    id idMal
    title { romaji english native }
    synonyms description
    coverImage { large extraLarge }
    bannerImage
    startDate { year month day }
    episodes duration averageScore format status genres
    tags { name }
    siteUrl
    externalLinks { url }
    nextAiringEpisode { episode airingAt }
    airingSchedule(notYetAired: false, perPage: 25, page: 1) {
      nodes { episode airingAt }
    }
  ''';

  Future<({List<Map<String, dynamic>> items, bool hasNextPage})> page({
    required int page,
    String? search,
    String? season,
    int? seasonYear,
    String? genre,
    String? tag,
    String? format,
  }) async {
    final sort = search == null || search.isEmpty
        ? 'POPULARITY_DESC'
        : 'SEARCH_MATCH';
    final result = await _query(
      r'''
      query ($page: Int!, $search: String, $season: MediaSeason,
        $seasonYear: Int, $genre: String, $tag: String,
        $formats: [MediaFormat]) {
        Page(page: $page, perPage: 20) {
          pageInfo { hasNextPage }
          media(type: ANIME, isAdult: false, search: $search, season: $season,
            seasonYear: $seasonYear, genre: $genre, tag: $tag,
            format_in: $formats, sort: SORT_PLACEHOLDER) {
            FIELDS_PLACEHOLDER
          }
        }
      }
      '''
          .replaceFirst('SORT_PLACEHOLDER', sort)
          .replaceFirst('FIELDS_PLACEHOLDER', listFields),
      {
        'page': page,
        if (search case final value? when value.isNotEmpty) 'search': value,
        'season': ?season?.toUpperCase(),
        'seasonYear': ?seasonYear,
        'genre': ?genre,
        'tag': ?tag,
        if (format != null)
          'formats': format == 'TV' ? ['TV', 'TV_SHORT'] : [format],
      },
    );
    final pageData = _object(_object(result?['data'])?['Page']);
    if (pageData == null) {
      throw const AniListCatalogException(
        'AniList devolvió una página inválida.',
      );
    }
    return (
      items: _objects(pageData['media']),
      hasNextPage: _object(pageData['pageInfo'])?['hasNextPage'] == true,
    );
  }

  Future<Map<String, dynamic>?> byId(int id) async {
    final result = await _query(
      'query (\$id: Int!) { Media(id: \$id, type: ANIME) { $detailFields } }',
      {'id': id},
      allowMissingMedia: true,
    );
    final media = _object(_object(result?['data'])?['Media']);
    if (media != null && _int(media['id']) != id) {
      throw const AniListCatalogException(
        'AniList devolvió una ficha distinta.',
      );
    }
    return media;
  }

  Future<Map<String, dynamic>?> byMalId(int id) async {
    final result = await _query(
      'query (\$id: Int!) { Media(idMal: \$id, type: ANIME) { $detailFields } }',
      {'id': id},
      allowMissingMedia: true,
    );
    final media = _object(_object(result?['data'])?['Media']);
    return _int(media?['idMal']) == id ? media : null;
  }

  Future<Map<String, dynamic>?> _query(
    String query,
    Map<String, Object> variables, {
    bool allowMissingMedia = false,
  }) async {
    final now = DateTime.now();
    if (_retryAt case final retryAt? when now.isBefore(retryAt)) {
      throw const AniListCatalogException(
        'AniList está ocupado. Inténtalo en unos segundos.',
      );
    }
    try {
      final response = await _client
          .post(
            Uri.https('graphql.anilist.co'),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'User-Agent': 'ManuAnime/1.0',
            },
            body: jsonEncode({'query': query, 'variables': variables}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 404 && allowMissingMedia) return null;
      if (response.statusCode == 429) {
        final seconds = int.tryParse(response.headers['retry-after'] ?? '');
        _retryAt = DateTime.now().add(
          Duration(seconds: (seconds ?? 60).clamp(1, 600)),
        );
      }
      if (response.statusCode != 200) {
        throw AniListCatalogException(
          'AniList respondió HTTP ${response.statusCode}.',
        );
      }
      final document = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (document == null ||
          (_objects(document['errors']).isNotEmpty) ||
          _object(document['data']) == null) {
        throw const AniListCatalogException(
          'AniList devolvió una respuesta inválida.',
        );
      }
      return document;
    } on TimeoutException {
      throw const AniListCatalogException(
        'AniList tardó demasiado en responder.',
      );
    } on http.ClientException {
      throw const AniListCatalogException('No hay conexión con AniList.');
    } on FormatException {
      throw const AniListCatalogException(
        'AniList devolvió una respuesta inválida.',
      );
    }
  }
}

class AniListCatalogException implements Exception {
  const AniListCatalogException(this.message);
  final String message;
  @override
  String toString() => message;
}

Map<String, dynamic>? _object(Object? value) =>
    value is Map<String, dynamic> ? value : null;

List<Map<String, dynamic>> _objects(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];

int? _int(Object? value) => value is int ? value : int.tryParse('$value');
