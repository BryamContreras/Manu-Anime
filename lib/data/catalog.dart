import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'airing_schedule.dart';
import 'anilist_catalog.dart';
import 'ani_zip_episodes.dart';
import 'series_title_aliases.dart';

enum AnimeFormat {
  tv('Serie'),
  movie('Película'),
  ova('OVA'),
  ona('ONA'),
  special('Especial'),
  music('Música'),
  unknown('Otro');

  const AnimeFormat(this.label);

  final String label;
}

enum AnimeStatus {
  airing('Serie activa'),
  paused('En pausa'),
  upcoming('Próximamente'),
  completed('Finalizado'),
  unknown('Sin confirmar');

  const AnimeStatus(this.label);

  final String label;
}

class AnimeGenre {
  const AnimeGenre(this.id, this.name, {this.slug = ''});

  final int id;
  final String name;
  final String slug;

  Map<String, Object> toJson() => {'id': id, 'name': name, 'slug': slug};
}

typedef AnimeWatchLink = ({String provider, String url});

class Anime {
  const Anime({
    required this.id,
    required this.title,
    this.malId,
    this.anilistId,
    this.kitsuId,
    this.subtitle = '',
    this.alternateTitles = const [],
    this.watchLinks = const [],
    this.synopsis = '',
    this.posterUrl,
    this.bannerUrl,
    this.externalUrl,
    this.year,
    this.episodeCount,
    this.score,
    this.format = AnimeFormat.unknown,
    this.status = AnimeStatus.unknown,
    this.genres = const [],
    this.startDate,
    this.hasAniListAliases = false,
  });

  final int id;
  final String title;
  final int? malId;
  final int? anilistId;
  final int? kitsuId;
  final String subtitle;
  final List<String> alternateTitles;
  final List<AnimeWatchLink> watchLinks;
  final String synopsis;
  final String? posterUrl;
  final String? bannerUrl;
  final String? externalUrl;
  final int? year;
  final int? episodeCount;
  final double? score;
  final AnimeFormat format;
  final AnimeStatus status;
  final List<AnimeGenre> genres;
  final DateTime? startDate;
  final bool hasAniListAliases;

  Anime withAlternateTitles(
    Iterable<String> titles, {
    int? malIdOverride,
    bool fromAniList = false,
  }) => Anime(
    id: id,
    title: title,
    malId: malIdOverride ?? malId,
    anilistId: anilistId,
    kitsuId: kitsuId,
    subtitle: subtitle,
    alternateTitles: {
      ...alternateTitles,
      for (final value in titles)
        if (value.trim().isNotEmpty && value.trim() != title) value.trim(),
    }.toList(growable: false),
    watchLinks: watchLinks,
    synopsis: synopsis,
    posterUrl: posterUrl,
    bannerUrl: bannerUrl,
    externalUrl: externalUrl,
    year: year,
    episodeCount: episodeCount,
    score: score,
    format: format,
    status: status,
    genres: genres,
    startDate: startDate,
    hasAniListAliases: hasAniListAliases || fromAniList,
  );

  Anime withKitsuSupplement(Anime kitsu) => Anime(
    id: id,
    title: title,
    malId: malId ?? kitsu.malId,
    anilistId: anilistId,
    kitsuId: kitsu.kitsuId ?? kitsu.id,
    subtitle: subtitle.isNotEmpty ? subtitle : kitsu.subtitle,
    alternateTitles: {
      ...alternateTitles,
      ...kitsu.alternateTitles,
    }.where((value) => value != title).toList(growable: false),
    watchLinks: {
      for (final link in [...kitsu.watchLinks, ...watchLinks])
        link.provider: link,
    }.values.toList(growable: false),
    synopsis: synopsis.isNotEmpty ? synopsis : kitsu.synopsis,
    posterUrl: posterUrl ?? kitsu.posterUrl,
    bannerUrl: bannerUrl ?? kitsu.bannerUrl,
    externalUrl: externalUrl,
    year: year ?? kitsu.year,
    episodeCount: episodeCount ?? kitsu.episodeCount,
    score: score ?? kitsu.score,
    format: format == AnimeFormat.unknown ? kitsu.format : format,
    status: status == AnimeStatus.unknown ? kitsu.status : status,
    genres: genres.isNotEmpty ? genres : kitsu.genres,
    startDate: startDate ?? kitsu.startDate,
    hasAniListAliases: true,
  );

  factory Anime.fromJson(Map<String, dynamic> json) => Anime(
    id: json['id'] as int,
    title: json['title'] as String,
    malId: _int(json['malId']),
    anilistId: _int(json['anilistId']),
    kitsuId: _int(json['kitsuId']),
    subtitle: _string(json['subtitle']),
    alternateTitles: switch (json['alternateTitles']) {
      final List<dynamic> titles => titles.whereType<String>().toList(),
      _ => const [],
    },
    watchLinks: _officialWatchLinks(json['watchLinks']),
    synopsis: _string(json['synopsis']),
    posterUrl: _webUrl(json['posterUrl']),
    bannerUrl: _webUrl(json['bannerUrl']),
    externalUrl: _webUrl(json['externalUrl']),
    year: _int(json['year']),
    episodeCount: _int(json['episodeCount']),
    score: _double(json['score']),
    format: _enumValue(AnimeFormat.values, json['format'], AnimeFormat.unknown),
    status: _enumValue(AnimeStatus.values, json['status'], AnimeStatus.unknown),
    genres: [
      for (final genre in _objects(json['genres']))
        if (genre['id'] is int && genre['name'] is String)
          AnimeGenre(
            genre['id'] as int,
            genre['name'] as String,
            slug: _string(genre['slug']),
          ),
    ],
    startDate: _date(json['startDate']),
    hasAniListAliases: json['hasAniListAliases'] == true,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'malId': malId,
    'anilistId': anilistId,
    'kitsuId': kitsuId,
    'subtitle': subtitle,
    'alternateTitles': alternateTitles,
    'watchLinks': [for (final link in watchLinks) link.url],
    'synopsis': synopsis,
    'posterUrl': posterUrl,
    'bannerUrl': bannerUrl,
    'externalUrl': externalUrl,
    'year': year,
    'episodeCount': episodeCount,
    'score': score,
    'format': format.name,
    'status': status.name,
    'genres': genres.map((genre) => genre.toJson()).toList(),
    'startDate': startDate?.toIso8601String(),
    'hasAniListAliases': hasAniListAliases,
  };
}

class Episode {
  const Episode({
    required this.id,
    required this.number,
    required this.title,
    this.synopsis,
    this.airedAt,
    this.thumbnailUrl,
    this.lengthMinutes,
  });

  final int id;
  final int number;
  final String title;
  final String? synopsis;
  final DateTime? airedAt;
  final String? thumbnailUrl;
  final int? lengthMinutes;

  String? get namedTitle {
    final name = title.trim();
    return switch (name.toLowerCase()) {
      '' => null,
      final value
          when value == 'episodio $number' || value == 'episode $number' =>
        null,
      _ => name,
    };
  }

  bool get _needsDetails => thumbnailUrl == null || namedTitle == null;

  Episode _withSupplement(Episode? supplement) {
    if (supplement == null) return this;
    return Episode(
      id: id,
      number: number,
      title: namedTitle ?? supplement.namedTitle ?? title,
      synopsis: synopsis ?? supplement.synopsis,
      airedAt: airedAt ?? supplement.airedAt,
      thumbnailUrl: thumbnailUrl ?? supplement.thumbnailUrl,
      lengthMinutes: lengthMinutes ?? supplement.lengthMinutes,
    );
  }
}

class CatalogPage<T> {
  const CatalogPage({
    required this.items,
    required this.page,
    required this.hasNextPage,
    this.isOffline = false,
  });

  final List<T> items;
  final int page;
  final bool hasNextPage;
  final bool isOffline;
}

class EpisodePage extends CatalogPage<Episode> {
  const EpisodePage({
    required super.items,
    required super.page,
    required super.hasNextPage,
    required this.source,
    this.latest,
  });

  final String source;
  final Episode? latest;
}

typedef ScheduleItem = ({AiringEntry airing, Anime? anime});
typedef _CatalogRequest<T> = ({DateTime at, Future<T> future});

class _AniListEpisodes {
  _AniListEpisodes({
    required this.publishedCount,
    required this.dates,
    required this.metadata,
    required this._findKitsuId,
    required this.lastNumber,
    required this.latest,
  });

  final int publishedCount;
  final Map<int, DateTime> dates;
  final Map<int, Episode> metadata;
  final Future<int?> Function() _findKitsuId;
  late final Future<int?> kitsuId = _findKitsuId();
  final int? lastNumber;
  final Episode? latest;

  bool includes(int number) =>
      number > 0 && (lastNumber == null || number <= lastNumber!);

  Episode? entry(int number) {
    if (!includes(number)) return null;
    final episode = metadata[number];
    if (episode != null && (episode.airedAt != null || dates[number] == null)) {
      return episode;
    }
    if (episode == null && number > publishedCount) return null;
    return Episode(
      id: episode?.id ?? number,
      number: number,
      title: episode?.title ?? 'Episodio $number',
      synopsis: episode?.synopsis,
      airedAt: dates[number],
      thumbnailUrl: episode?.thumbnailUrl,
      lengthMinutes: episode?.lengthMinutes,
    );
  }
}

class SchedulePage extends CatalogPage<ScheduleItem> {
  const SchedulePage({
    required super.items,
    required super.page,
    required super.hasNextPage,
    required this.total,
  });

  final int total;
}

class CatalogException implements Exception {
  const CatalogException(this.message, [this.statusCode]);

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class CatalogRepository {
  CatalogRepository({
    http.Client? client,
    SharedPreferencesAsync? preferences,
    this._now = DateTime.now,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _preferences = preferences ?? SharedPreferencesAsync();

  static const _pageSize = 20;

  /// Keep AniList identities distinct from legacy Kitsu IDs in local storage.
  static const _anilistAppIdPrefix = 0x40000000;
  static const _refreshInterval = Duration(minutes: 10);
  static const _episodeCacheSize = 12;
  static const _headers = {
    'Accept': 'application/vnd.api+json',
    'User-Agent': 'ManuAnime/1.0',
  };
  static const _genres = [
    AnimeGenre(150, 'Acción', slug: 'action'),
    AnimeGenre(157, 'Aventura', slug: 'adventure'),
    AnimeGenre(155, 'Ciencia ficción', slug: 'science-fiction'),
    AnimeGenre(160, 'Comedia', slug: 'comedy'),
    AnimeGenre(180, 'Deportes', slug: 'sports'),
    AnimeGenre(184, 'Drama', slug: 'drama'),
    AnimeGenre(156, 'Fantasía', slug: 'fantasy'),
    AnimeGenre(246, 'Isekai', slug: 'isekai'),
    AnimeGenre(59, 'Mecha', slug: 'mecha'),
    AnimeGenre(234, 'Misterio', slug: 'mystery'),
    AnimeGenre(132, 'Música', slug: 'music'),
    AnimeGenre(232, 'Psicológico', slug: 'psychological'),
    AnimeGenre(169, 'Recuentos de la vida', slug: 'slice-of-life'),
    AnimeGenre(164, 'Romance', slug: 'romance'),
    AnimeGenre(233, 'Sobrenatural', slug: 'supernatural'),
    AnimeGenre(158, 'Terror', slug: 'horror'),
  ];

  final http.Client _client;
  final bool _ownsClient;
  final SharedPreferencesAsync _preferences;
  final DateTime Function() _now;
  late final _anilist = AniListCatalog(_client);
  late final _aniZip = AniZipEpisodes(_client);
  late final _airingSchedule = AiringSchedule(_client);
  final _episodeLists = <int, _CatalogRequest<List<Episode>?>>{};
  final _kitsuIdsByAppId = <int, int>{};
  final _aniListDetails = <int, _CatalogRequest<Map<String, dynamic>?>>{};
  final _legacyDetails = <int, _CatalogRequest<Anime>>{};
  final _aniListEpisodeLists = <int, _CatalogRequest<_AniListEpisodes>>{};
  final _kitsuEpisodePages = <(int, int), _CatalogRequest<EpisodePage>>{};
  final _kitsuEpisodesByNumber = <(int, int), _CatalogRequest<Episode?>>{};
  ({
    DateTime at,
    DateTime start,
    DateTime end,
    Future<List<AiringEntry>> pending,
  })?
  _schedule;

  Future<List<AnimeGenre>> genres() async => _genres;

  bool isAniListAnimeId(int id) => _isAniListAppId(id);

  Future<CatalogPage<Anime>> popular({int page = 1}) async {
    try {
      return await _anilistPage(
        page,
        cacheKey: page == 1 ? 'manu.catalog.popular.v2' : null,
      );
    } on AniListCatalogException {
      return _animePage(page, {'sort': '-userCount'});
    }
  }

  Future<CatalogPage<Anime>> seasonal({int page = 1}) {
    final now = _now();
    final season = const [
      'winter',
      'spring',
      'summer',
      'fall',
    ][(now.month - 1) ~/ 3];
    return _seasonalPage(page, season, now.year);
  }

  Future<CatalogPage<Anime>> _seasonalPage(
    int page,
    String season,
    int year,
  ) async {
    try {
      return await _anilistPage(
        page,
        season: season,
        seasonYear: year,
        cacheKey: page == 1 ? 'manu.catalog.seasonal.v3.$year.$season' : null,
      );
    } on AniListCatalogException {
      return _animePage(page, {
        'filter[season]': season,
        'filter[seasonYear]': year.toString(),
        'sort': '-userCount',
      });
    }
  }

  Future<CatalogPage<Anime>> search({
    String query = '',
    int? genreId,
    AnimeFormat? format,
    int page = 1,
  }) async {
    final genre = _genres.where((genre) => genre.id == genreId).firstOrNull;
    try {
      return await _anilistPage(
        page,
        search: query.trim().isEmpty ? null : query.trim(),
        genre: genre == null || genre.slug == 'isekai'
            ? null
            : _anilistGenre(genre.slug),
        tag: genre?.slug == 'isekai' ? 'Isekai' : null,
        format: format == null || format == AnimeFormat.unknown
            ? null
            : _anilistFormat(format),
      );
    } on AniListCatalogException {
      // Keep the catalog useful if AniList is temporarily unavailable.
      return _animePage(page, {
        if (query.trim().isNotEmpty) 'filter[text]': query.trim(),
        if (query.trim().isEmpty) 'sort': '-userCount',
        if (genre != null) 'filter[categories]': genre.slug,
        if (format != null && format != AnimeFormat.unknown)
          'filter[subtype]': format.name,
      });
    }
  }

  String? _anilistGenre(String slug) => switch (slug) {
    'action' => 'Action',
    'adventure' => 'Adventure',
    'science-fiction' => 'Sci-Fi',
    'comedy' => 'Comedy',
    'sports' => 'Sports',
    'drama' => 'Drama',
    'fantasy' => 'Fantasy',
    'mecha' => 'Mecha',
    'mystery' => 'Mystery',
    'music' => 'Music',
    'psychological' => 'Psychological',
    'slice-of-life' => 'Slice of Life',
    'romance' => 'Romance',
    'supernatural' => 'Supernatural',
    'horror' => 'Horror',
    _ => null,
  };

  String? _anilistFormat(AnimeFormat format) => switch (format) {
    AnimeFormat.tv => 'TV',
    AnimeFormat.movie => 'MOVIE',
    AnimeFormat.ova => 'OVA',
    AnimeFormat.ona => 'ONA',
    AnimeFormat.special => 'SPECIAL',
    AnimeFormat.music => 'MUSIC',
    AnimeFormat.unknown => null,
  };

  Future<CatalogPage<Anime>> _anilistPage(
    int page, {
    String? search,
    String? season,
    int? seasonYear,
    String? genre,
    String? tag,
    String? format,
    String? cacheKey,
  }) async {
    try {
      final result = await _anilist.page(
        page: page,
        search: search,
        season: season,
        seasonYear: seasonYear,
        genre: genre,
        tag: tag,
        format: format,
      );
      final items = [
        for (final row in result.items)
          if (_int(row['id']) case final id?
              when id > 0 && id < _anilistAppIdPrefix - 1)
            _animeFromAniList(row),
      ];
      if (cacheKey != null && items.isNotEmpty) {
        unawaited(_savePage(cacheKey, items));
      }
      return CatalogPage(
        items: items,
        page: page,
        hasNextPage: result.hasNextPage,
      );
    } on AniListCatalogException {
      final cached = cacheKey == null ? null : await _cachedPage(cacheKey);
      if (cached != null) {
        return CatalogPage(
          items: cached,
          page: page,
          hasNextPage: false,
          isOffline: true,
        );
      }
      rethrow;
    }
  }

  Future<int?> _kitsuIdForMalId(int malId) async {
    final doc = await _get('/mappings', {
      'filter[externalSite]': 'myanimelist/anime',
      'filter[externalId]': malId.toString(),
      'include': 'item',
      'page[limit]': '2',
    });
    if (_hasNext(doc)) return null;
    final animeIds = <int>{};
    for (final mapping in _objects(doc['data'])) {
      final attributes = _object(mapping['attributes']);
      final item = _object(_object(mapping['relationships'])?['item']);
      final resource = _object(item?['data']);
      if (_string(attributes?['externalSite']) != 'myanimelist/anime' ||
          _int(attributes?['externalId']) != malId ||
          _string(resource?['type']) != 'anime') {
        continue;
      }
      final id = _int(resource?['id']);
      if (id != null && id > 0 && id < _anilistAppIdPrefix) animeIds.add(id);
    }
    if (animeIds.length != 1) return null;
    return animeIds.single;
  }

  Future<Anime> detail(int animeId) async {
    if (_isAniListAppId(animeId)) {
      final media = await _aniListMedia(animeId);
      if (media == null) {
        throw const CatalogException('No se encontró la ficha en AniList.');
      }
      return _animeFromAniList(media, kitsuId: _kitsuIdsByAppId[animeId]);
    }
    return _cachedRequest(
      _legacyDetails,
      animeId,
      () => _legacyDetail(animeId),
    );
  }

  Future<Anime> _legacyDetail(int animeId) async {
    final doc = await _get('/anime/$animeId', {
      'include': 'categories,mappings,streamingLinks',
    });
    final resource = _object(doc['data']);
    if (resource == null || _int(resource['id']) != animeId) {
      throw const CatalogException('No se encontró la ficha del anime.');
    }
    final kitsuAnime = _anime(resource, _objects(doc['included']));
    if (kitsuAnime.malId == null) return kitsuAnime;
    final media = await _anilist.byMalId(kitsuAnime.malId!);
    if (media != null) {
      final aniId = _int(media['id']);
      if (aniId == null || aniId < 1 || aniId >= _anilistAppIdPrefix - 1) {
        return kitsuAnime;
      }
      final appId = _anilistAppIdPrefix + aniId;
      _rememberKitsuId(appId, animeId);
      _cachedRequest(_aniListDetails, appId, () async => media);
      return _animeFromAniList(
        media,
        kitsuId: animeId,
      ).withKitsuSupplement(kitsuAnime);
    }
    return kitsuAnime;
  }

  Future<EpisodePage> episodes(
    int animeId, {
    int page = 1,
    bool refresh = false,
  }) async {
    if (_isAniListAppId(animeId)) {
      final release = await _aniListEpisodes(animeId, refresh: refresh);
      return _aniListEpisodePage(release, page, refresh: refresh);
    }
    return _legacyEpisodes(animeId, page: page, refresh: refresh);
  }

  Future<EpisodePage> _legacyEpisodes(
    int kitsuId, {
    required int page,
    bool refresh = false,
  }) async {
    final now = _now();
    final dated = await _datedEpisodes(kitsuId, refresh: refresh);
    if (dated != null) {
      return _datedEpisodePage(
        dated.where((episode) => _hasAired(episode, now)).toList(),
        page,
      );
    }
    return _kitsuEditionPage(kitsuId, page: page, refresh: refresh);
  }

  Future<EpisodePage> _kitsuEditionPage(
    int kitsuId, {
    required int page,
    bool refresh = false,
  }) => _cachedRequest(_kitsuEpisodePages, (kitsuId, page), () async {
    final doc = await _get('/anime/$kitsuId/episodes', {
      ..._pageQuery(page),
      'sort': 'number',
    });
    return EpisodePage(
      items: _objects(doc['data'])
          .map(_episode)
          .where((episode) => _hasAired(episode, _now()))
          .toList(growable: false),
      page: page,
      hasNextPage: _hasNext(doc),
      source: 'Kitsu',
    );
  }, refresh: refresh);

  Future<bool> hasPublishedEpisode(int animeId, int number) async =>
      await _episodeByNumber(animeId, number, includeDetails: false) != null;

  /// Reject a number only when the edition or its airing schedule provides a
  /// known upper bound. An unlisted episode can still be searched manually.
  Future<bool> isOutsideEdition(int animeId, int number) async {
    if (number < 1) return true;
    if (!_isAniListAppId(animeId)) return false;
    final release = await _aniListEpisodes(animeId);
    return !release.includes(number);
  }

  Future<Episode?> episode(int animeId, int number) =>
      _episodeByNumber(animeId, number);

  Future<Episode?> _episodeByNumber(
    int animeId,
    int number, {
    bool includeDetails = true,
  }) async {
    if (number < 1) return null;
    if (_isAniListAppId(animeId)) {
      final release = await _aniListEpisodes(animeId);
      if (!release.includes(number)) return null;
      final primary = release.entry(number);
      if (primary != null && (!includeDetails || !primary._needsDetails)) {
        return primary;
      }
      if (await release.kitsuId case final kitsuId?) {
        try {
          final match = await _kitsuEpisode(kitsuId, number);
          if (match != null) return primary?._withSupplement(match) ?? match;
        } on CatalogException {
          if (primary == null && release.publishedCount == 0) rethrow;
        }
      }
      return primary;
    }
    final now = _now();
    final dated = await _datedEpisodes(animeId);
    if (dated != null) {
      return dated
          .where((entry) => entry.number == number && _hasAired(entry, now))
          .firstOrNull;
    }
    return _kitsuEpisode(animeId, number);
  }

  Future<Episode?> _kitsuEpisode(int kitsuId, int number) =>
      _cachedRequest(_kitsuEpisodesByNumber, (kitsuId, number), () async {
        final cached =
            _kitsuEpisodePages[(kitsuId, (number - 1) ~/ _pageSize + 1)];
        if (cached != null && _now().difference(cached.at) < _refreshInterval) {
          final match = (await cached.future).items
              .where((episode) => episode.number == number)
              .firstOrNull;
          if (match != null) return match;
        }
        final doc = await _get('/anime/$kitsuId/episodes', {
          'filter[number]': '$number',
          'page[limit]': '2',
        });
        return _objects(doc['data'])
            .map(_episode)
            .where(
              (episode) =>
                  episode.number == number && _hasAired(episode, _now()),
            )
            .firstOrNull;
      });

  Future<_AniListEpisodes> _aniListEpisodes(
    int appId, {
    bool refresh = false,
  }) => _cachedRequest(_aniListEpisodeLists, appId, () async {
    final media = await _aniListMedia(appId, refresh: refresh);
    if (media == null) {
      throw const CatalogException('No se encontraron episodios en AniList.');
    }
    final now = _now();
    final schedule = _objects(_object(media['airingSchedule'])?['nodes']);
    final airingDates = {
      for (final airing in schedule)
        if (_int(airing['episode']) case final number? when number > 0)
          number: ?_airingDate(airing),
    };
    final total = _int(media['episodes']) ?? 0;
    final status = _string(media['status']);
    final next = _object(media['nextAiringEpisode']);
    final nextNumber = _int(next?['episode']);
    final nextDate = _airingDate(next);
    if (nextNumber != null && nextNumber > 0 && nextDate != null) {
      airingDates[nextNumber] = nextDate;
    }
    final airedByNumber = {
      for (final airing in airingDates.entries)
        if (!airing.value.isAfter(now)) airing.key: airing.value,
    };
    final futureNumber = airingDates.entries
        .where((airing) => airing.value.isAfter(now))
        .map((airing) => airing.key)
        .fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    var published = airedByNumber.keys.fold(0, (a, b) => a > b ? a : b);
    if (status == 'FINISHED' && total > 0) published = total;
    if (futureNumber != null) {
      // A known future episode never counts as published. AniList's own
      // next episode can also confirm earlier numbers on a releasing title.
      if (published >= futureNumber ||
          (status == 'RELEASING' && nextNumber == futureNumber)) {
        published = futureNumber - 1;
      }
    }
    if (total > 0 && total < published) published = total;

    final metadata = <int, Episode>{};
    int? mappedKitsuId;
    final malId = _int(media['idMal']);
    var limit = total > 0 ? total : null;
    final noEpisodes = status == 'NOT_YET_RELEASED' || futureNumber == 1;
    if (!noEpisodes) {
      final zip = await _aniZip.findByAniListId(appId - _anilistAppIdPrefix);
      if (zip != null &&
          (malId == null || zip.malId == null || malId == zip.malId)) {
        mappedKitsuId = zip.kitsuId;
        // AniList can include specials in the total (e.g. a prologue). Keep
        // numbered episodes aligned with a complete exact AniZip release.
        if (zip.numberedCount case final count?
            when status == 'FINISHED' &&
                total > count &&
                total - count <= (zip.specialCount ?? 0) &&
                zip.episodes.length == count &&
                zip.episodes.first.number == 1 &&
                zip.episodes.last.number == count) {
          limit = count;
          if (published > count) published = count;
          // AniList dates may use a shifted numbering when it counts the special.
          airedByNumber.clear();
        }
        for (final entry in zip.episodes) {
          if ((limit != null && entry.number > limit) ||
              (futureNumber != null && entry.number >= futureNumber)) {
            continue;
          }
          if (_hasAired(entry, now) ||
              (entry.airedAt == null && entry.number <= published)) {
            metadata[entry.number] = entry;
          }
        }
      }
    }
    if (futureNumber != null && (limit == null || futureNumber - 1 < limit)) {
      limit = futureNumber - 1;
    }
    if (noEpisodes) airedByNumber.clear();
    final latest = _latestDated([
      ...metadata.values,
      for (final entry in airedByNumber.entries)
        if ((limit == null || entry.key <= limit) &&
            !metadata.containsKey(entry.key))
          Episode(
            id: entry.key,
            number: entry.key,
            title: 'Episodio ${entry.key}',
            airedAt: entry.value,
          ),
    ]);
    return _AniListEpisodes(
      publishedCount: noEpisodes ? 0 : published,
      dates: airedByNumber,
      metadata: metadata,
      findKitsuId: () async {
        if (noEpisodes) return null;
        try {
          final kitsuId =
              _kitsuIdsByAppId[appId] ??
              mappedKitsuId ??
              (malId != null && malId > 0
                  ? await _kitsuIdForMalId(malId)
                  : null);
          if (kitsuId != null) _rememberKitsuId(appId, kitsuId);
          return kitsuId;
        } on CatalogException {
          return null;
        }
      },
      lastNumber: limit,
      latest: latest,
    );
  }, refresh: refresh);

  Future<EpisodePage> _aniListEpisodePage(
    _AniListEpisodes release,
    int page, {
    required bool refresh,
  }) async {
    final offset = (page - 1) * _pageSize;
    final additional = release.metadata.keys.where(
      (number) => number > release.publishedCount,
    );
    final numbers = [
      for (
        var number = offset + 1;
        number <= release.publishedCount && number <= offset + _pageSize;
        number++
      )
        number,
    ];
    numbers.addAll(
      additional
          .skip((offset - release.publishedCount).clamp(0, additional.length))
          .take(_pageSize - numbers.length),
    );
    final primary = [for (final number in numbers) ?release.entry(number)];
    final needsFallback =
        release.publishedCount == 0 && release.metadata.isEmpty;
    EpisodePage? kitsuPage;
    if (needsFallback || primary.any((episode) => episode._needsDetails)) {
      if (await release.kitsuId case final kitsuId?) {
        try {
          kitsuPage = await _kitsuEditionPage(
            kitsuId,
            page: page,
            refresh: refresh,
          );
        } on CatalogException {
          if (needsFallback) rethrow;
        }
      }
    }
    final supplements = {
      for (final item in kitsuPage?.items ?? const <Episode>[])
        if (release.includes(item.number)) item.number: item,
    };
    final items = needsFallback
        ? supplements.values.toList()
        : [
            for (final episode in primary)
              episode._withSupplement(supplements[episode.number]),
          ];
    return EpisodePage(
      items: items,
      page: page,
      hasNextPage:
          release.publishedCount + additional.length > offset + _pageSize ||
          (needsFallback && kitsuPage?.hasNextPage == true),
      source: release.metadata.isNotEmpty
          ? 'AniZip'
          : supplements.isNotEmpty
          ? 'Kitsu'
          : 'AniList',
      latest: release.latest,
    );
  }

  Future<Map<String, dynamic>?> _aniListMedia(
    int appId, {
    bool refresh = false,
  }) => _cachedRequest(
    _aniListDetails,
    appId,
    () => _anilist.byId(appId - _anilistAppIdPrefix),
    refresh: refresh,
  );

  Future<T> _cachedRequest<K, T>(
    Map<K, _CatalogRequest<T>> cache,
    K key,
    Future<T> Function() load, {
    bool refresh = false,
  }) {
    final now = _now();
    final previous = cache.remove(key);
    if (!refresh &&
        previous != null &&
        now.difference(previous.at) < _refreshInterval) {
      cache[key] = previous;
      return previous.future;
    }
    late final Future<T> future;
    future = load().then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(cache[key]?.future, future)) cache.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    cache[key] = (at: now, future: future);
    if (cache.length > _episodeCacheSize) cache.remove(cache.keys.first);
    return future;
  }

  void _rememberKitsuId(int appId, int kitsuId) {
    _kitsuIdsByAppId.remove(appId);
    _kitsuIdsByAppId[appId] = kitsuId;
    if (_kitsuIdsByAppId.length > _episodeCacheSize) {
      _kitsuIdsByAppId.remove(_kitsuIdsByAppId.keys.first);
    }
  }

  DateTime? _airingDate(Map<String, dynamic>? airing) {
    final timestamp = _int(airing?['airingAt']);
    return timestamp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            timestamp * Duration.millisecondsPerSecond,
            isUtc: true,
          );
  }

  Episode? _latestDated(Iterable<Episode> episodes) {
    Episode? latest;
    for (final episode in episodes) {
      final date = episode.airedAt;
      if (date != null && (latest == null || !date.isBefore(latest.airedAt!))) {
        latest = episode;
      }
    }
    return latest;
  }

  EpisodePage _datedEpisodePage(
    List<Episode> episodes,
    int page, {
    String source = 'AniZip',
  }) {
    final offset = (page - 1) * _pageSize;
    return EpisodePage(
      items: episodes.skip(offset).take(_pageSize).toList(growable: false),
      page: page,
      hasNextPage: episodes.length > offset + _pageSize,
      source: source,
      latest: _latestDated(episodes),
    );
  }

  Future<List<Episode>?> _datedEpisodes(int animeId, {bool refresh = false}) =>
      _cachedRequest(
        _episodeLists,
        animeId,
        () => _aniZip.find(animeId),
        refresh: refresh,
      );

  bool _hasAired(Episode episode, DateTime now) =>
      episode.number > 0 &&
      episode.airedAt != null &&
      !episode.airedAt!.isAfter(now);

  bool _isAniListAppId(int id) => id > _anilistAppIdPrefix && id < 0x7fffffff;

  Anime _animeFromAniList(Map<String, dynamic> row, {int? kitsuId}) {
    final aniId = _int(row['id']) ?? 0;
    if (aniId < 1) {
      throw const CatalogException('AniList devolvió una ficha inválida.');
    }
    final titles = _object(row['title']) ?? const {};
    final title = _text([
      titles['english'],
      titles['romaji'],
      titles['native'],
    ], 'Anime');
    final aliases = <String>{
      for (final value in [
        titles['english'],
        titles['romaji'],
        titles['native'],
      ])
        if (value is String && value.trim().isNotEmpty) value.trim(),
      for (final value
          in row['synonyms'] is List
              ? (row['synonyms'] as List).whereType<String>()
              : const <String>[])
        if (value.trim().isNotEmpty) value.trim(),
    }..remove(title);
    final format = switch (_string(row['format'])) {
      'TV' || 'TV_SHORT' => AnimeFormat.tv,
      'MOVIE' => AnimeFormat.movie,
      'OVA' => AnimeFormat.ova,
      'ONA' => AnimeFormat.ona,
      'SPECIAL' => AnimeFormat.special,
      'MUSIC' => AnimeFormat.music,
      _ => AnimeFormat.unknown,
    };
    final status = switch (_string(row['status'])) {
      'RELEASING' => AnimeStatus.airing,
      'NOT_YET_RELEASED' => AnimeStatus.upcoming,
      'FINISHED' => AnimeStatus.completed,
      'HIATUS' => AnimeStatus.paused,
      _ => AnimeStatus.unknown,
    };
    final start = _object(row['startDate']) ?? const {};
    final year = _int(start['year']);
    final month = _int(start['month']);
    final day = _int(start['day']);
    DateTime? startDate;
    if (year != null) {
      startDate = DateTime(year, month ?? 1, day ?? 1);
    }
    final genreNames = <String>{};
    if (row['genres'] is List) {
      genreNames.addAll((row['genres'] as List).whereType<String>());
    }
    for (final tag in _objects(row['tags'])) {
      if (_string(tag['name']).toLowerCase() == 'isekai') {
        genreNames.add('Isekai');
      }
    }
    final animeGenres = <AnimeGenre>[];
    for (final name in genreNames) {
      final slug = _slug(name);
      final known = _genres.where((entry) => entry.slug == slug).firstOrNull;
      animeGenres.add(
        known ?? AnimeGenre(1500000 + animeGenres.length, name, slug: slug),
      );
    }
    final cover = _object(row['coverImage']);
    final url = _webUrl(row['siteUrl']);
    return Anime(
      id: _anilistAppIdPrefix + aniId,
      title: title,
      malId: _int(row['idMal']),
      anilistId: aniId,
      kitsuId: kitsuId,
      subtitle: _text([titles['romaji'], titles['native']]) == title
          ? ''
          : _text([titles['romaji'], titles['native']]),
      alternateTitles: aliases.toList(growable: false),
      watchLinks: _officialWatchLinks([
        for (final link in _objects(row['externalLinks'])) link['url'],
      ]),
      synopsis: _text([row['description']]),
      posterUrl: _webUrl(cover?['extraLarge']) ?? _webUrl(cover?['large']),
      bannerUrl: _webUrl(row['bannerImage']),
      externalUrl: url,
      year: year,
      episodeCount: _int(row['episodes']),
      score: _double(row['averageScore']) == null
          ? null
          : _double(row['averageScore'])! / 10,
      format: format,
      status: status,
      genres: animeGenres,
      startDate: startDate,
      hasAniListAliases: true,
    );
  }

  Future<SchedulePage> schedule({
    required DateTime day,
    int page = 1,
    bool refresh = false,
  }) async {
    final now = _now().toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final weekEnd = DateTime(now.year, now.month, now.day + 7);
    final local = day.toLocal();
    final dayStart = DateTime(local.year, local.month, local.day);
    final dayEnd = DateTime(local.year, local.month, local.day + 1);
    final inWeek = !dayStart.isBefore(today) && dayStart.isBefore(weekEnd);
    final start = inWeek ? today : dayStart;
    final end = inWeek ? weekEnd : dayEnd;

    final cached = _schedule;
    final request =
        !refresh &&
            cached != null &&
            cached.start == start &&
            cached.end == end &&
            now.difference(cached.at) < _refreshInterval
        ? cached
        : (
            at: now,
            start: start,
            end: end,
            pending: _airingSchedule.upcoming(start, end),
          );
    _schedule = request;
    final List<AiringEntry> dates;
    try {
      dates = await request.pending;
    } catch (_) {
      if (identical(_schedule?.pending, request.pending)) _schedule = null;
      rethrow;
    }

    final entries = dates
        .where(
          (entry) =>
              !entry.date.isBefore(dayStart) && entry.date.isBefore(dayEnd),
        )
        .toList(growable: false);
    final offset = (page - 1) * _pageSize;
    final airings = entries
        .skip(offset)
        .take(_pageSize)
        .toList(growable: false);
    final ids = {for (final airing in airings) ?airing.kitsuId};
    final animeById = <int, Anime>{};
    if (ids.isNotEmpty) {
      try {
        final catalog = await _animePage(1, {
          'filter[id]': ids.join(','),
        }, includeGenres: false);
        for (final anime in catalog.items) {
          animeById[anime.id] = anime;
        }
      } on CatalogException {
        // Taizen's schedule can still be shown when Kitsu is unavailable.
      }
    }
    return SchedulePage(
      items: [
        for (final airing in airings)
          (airing: airing, anime: animeById[airing.kitsuId]),
      ],
      page: page,
      hasNextPage: entries.length > offset + _pageSize,
      total: entries.length,
    );
  }

  Future<CatalogPage<Anime>> _animePage(
    int page,
    Map<String, String> filters, {
    String? cacheKey,
    bool includeGenres = true,
  }) async {
    try {
      final query = {
        ..._pageQuery(page),
        ...filters,
        if (includeGenres) 'include': 'categories,mappings',
      };
      final doc = await _get('/anime', query);
      final included = _objects(doc['included']);
      final items = [
        for (final row in _objects(doc['data']))
          if (_object(row['attributes'])?['nsfw'] != true)
            _anime(row, included),
      ];
      if (cacheKey != null && items.isNotEmpty) {
        unawaited(_savePage(cacheKey, items));
      }
      return CatalogPage(items: items, page: page, hasNextPage: _hasNext(doc));
    } on CatalogException {
      final cached = cacheKey == null ? null : await _cachedPage(cacheKey);
      if (cached == null) rethrow;
      return CatalogPage(
        items: cached,
        page: page,
        hasNextPage: false,
        isOffline: true,
      );
    }
  }

  Future<void> _savePage(String key, List<Anime> anime) async {
    try {
      await _preferences.setString(
        key,
        jsonEncode(anime.map((item) => item.toJson()).toList()),
      );
    } on Exception {
      // Catalog browsing remains available if the cache cannot be written.
    }
  }

  Future<List<Anime>?> _cachedPage(String key) async {
    try {
      final raw = await _preferences.getString(key);
      if (raw == null) return null;
      final items = _objects(jsonDecode(raw))
          .map(Anime.fromJson)
          .toList(growable: false);
      return items.isEmpty ? null : items;
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> query,
  ) async {
    final uri = Uri.https('kitsu.app', '/api/edge$path', query);
    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 12));
      final status = response.statusCode;
      if (status == 429) {
        throw const CatalogException(
          'El catálogo está ocupado. Inténtalo en unos segundos.',
          429,
        );
      }
      if (status == 404) {
        throw const CatalogException(
          'El catálogo no encontró ese contenido.',
          404,
        );
      }
      if (status != 200) {
        throw CatalogException(
          'No se pudo consultar Kitsu (HTTP $status).',
          status,
        );
      }
      final doc = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (doc == null || !doc.containsKey('data')) {
        throw const CatalogException(
          'Kitsu devolvió una respuesta inesperada.',
        );
      }
      return doc;
    } on TimeoutException {
      throw const CatalogException('Kitsu tardó demasiado en responder.');
    } on http.ClientException {
      throw const CatalogException('No hay conexión con el catálogo de Kitsu.');
    } on FormatException {
      throw const CatalogException('Kitsu devolvió una respuesta inesperada.');
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  Map<String, String> _pageQuery(int page) => {
    'page[limit]': '$_pageSize',
    'page[offset]': '${(page - 1) * _pageSize}',
  };

  bool _hasNext(Map<String, dynamic> doc) =>
      _string(_object(doc['links'])?['next']).isNotEmpty;

  Anime _anime(Map<String, dynamic> row, List<Map<String, dynamic>> included) {
    final a = _object(row['attributes']) ?? const {};
    final titles = _object(a['titles']) ?? const {};
    final title = _text([
      titles['es_es'],
      titles['es'],
      titles['en'],
      a['canonicalTitle'],
    ], 'Anime');
    final subtitle = _text([titles['en_jp'], titles['ja_jp']]);
    final startDate = _date(a['startDate']);
    final slug = _string(a['slug']);
    final rating = _double(a['averageRating']);
    final categories = _related(row, 'categories', included);
    final originalTitles = [
      for (final value in [
        a['canonicalTitle'],
        titles['en_jp'],
        titles['en'],
        titles['es_es'],
        titles['ja_jp'],
      ])
        if (value is String && value.trim().isNotEmpty) value.trim(),
    ];
    final mappings = _related(row, 'mappings', included);
    final malIds = {
      for (final mapping in mappings)
        if (_object(mapping['attributes']) case {
          'externalSite': 'myanimelist/anime',
          'externalId': final id,
        })
          if (_int(id) case final malId? when malId > 0) malId,
    };
    final streamingLinks = _related(row, 'streamingLinks', included);
    return Anime(
      id: _int(row['id'])!,
      title: title,
      malId: malIds.length == 1 ? malIds.single : null,
      kitsuId: _int(row['id']),
      subtitle: subtitle == title ? '' : subtitle,
      alternateTitles: {
        ...fullTitleAliases(originalTitles, a['abbreviatedTitles']),
        ...originalTitles,
      }.where((name) => name != title).toList(growable: false),
      watchLinks: _officialWatchLinks([
        for (final item in streamingLinks) _object(item['attributes'])?['url'],
      ]),
      synopsis: _text([a['synopsis'], a['description']]),
      posterUrl: _image(a['posterImage'], const [
        'medium',
        'large',
        'original',
      ]),
      bannerUrl: _image(a['coverImage'], const ['large', 'original', 'small']),
      externalUrl: slug.isEmpty
          ? null
          : Uri.https('kitsu.app', '/anime/$slug').toString(),
      year: startDate?.year,
      episodeCount: _int(a['episodeCount']),
      score: rating == null ? null : rating / 10,
      format: _enumValue(
        AnimeFormat.values,
        _string(a['subtype']).toLowerCase(),
        AnimeFormat.unknown,
      ),
      status: switch (a['status']) {
        'current' => AnimeStatus.airing,
        'upcoming' || 'unreleased' || 'tba' => AnimeStatus.upcoming,
        'finished' => AnimeStatus.completed,
        _ => AnimeStatus.unknown,
      },
      genres: categories.map(_genre).toList(growable: false),
      startDate: startDate,
    );
  }

  AnimeGenre _genre(Map<String, dynamic> row) {
    final id = _int(row['id'])!;
    final known = _genres.where((genre) => genre.id == id).firstOrNull;
    if (known != null) return known;
    final a = _object(row['attributes']) ?? const {};
    return AnimeGenre(
      id,
      _text([a['title'], a['name']]),
      slug: _string(a['slug']),
    );
  }

  Episode _episode(Map<String, dynamic> row) {
    final a = _object(row['attributes']) ?? const {};
    final titles = _object(a['titles']) ?? const {};
    final number = _int(a['number']) ?? 0;
    final synopsis = _text([a['synopsis'], a['description']]);
    final thumbnail = _object(a['thumbnail']);
    return Episode(
      id: _int(row['id'])!,
      number: number,
      title: _text([
        titles['es_es'],
        titles['es'],
        titles['en'],
        a['canonicalTitle'],
      ], 'Episodio $number'),
      synopsis: synopsis.isEmpty ? null : synopsis,
      airedAt: _date(a['airdate']),
      thumbnailUrl:
          _webUrl(thumbnail?['original']) ??
          _webUrl(thumbnail?['large']) ??
          _webUrl(thumbnail?['medium']) ??
          _webUrl(thumbnail?['small']),
      lengthMinutes: _int(a['length']),
    );
  }

  List<Map<String, dynamic>> _related(
    Map<String, dynamic> row,
    String relationship,
    List<Map<String, dynamic>> included,
  ) {
    final references = _object(
      _object(row['relationships'])?[relationship],
    )?['data'];
    final keys = [
      if (references is Map<String, dynamic>)
        references
      else
        ..._objects(references),
    ];
    return keys
        .map(
          (key) => included
              .where(
                (item) =>
                    item['id'] == key['id'] && item['type'] == key['type'],
              )
              .firstOrNull,
        )
        .nonNulls
        .toList(growable: false);
  }
}

Map<String, dynamic>? _object(Object? value) =>
    value is Map<String, dynamic> ? value : null;

List<Map<String, dynamic>> _objects(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];

String _string(Object? value) => value is String ? value.trim() : '';

String _slug(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

String _text(List<Object?> choices, [String fallback = '']) =>
    choices.map(_string).where((text) => text.isNotEmpty).firstOrNull ??
    fallback;

int? _int(Object? value) => value is int ? value : int.tryParse(_string(value));

double? _double(Object? value) =>
    value is num ? value.toDouble() : double.tryParse(_string(value));

DateTime? _date(Object? value) => DateTime.tryParse(_string(value));

String? _webUrl(Object? value) {
  final uri = Uri.tryParse(_string(value));
  if (uri == null ||
      !const {'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

List<AnimeWatchLink> _officialWatchLinks(Object? urls) {
  if (urls is! List) return const [];
  final links = <String, AnimeWatchLink>{};
  for (final url in urls.whereType<String>()) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.path.isEmpty ||
        uri.path == '/') {
      continue;
    }
    final provider = switch (uri.host) {
      'www.crunchyroll.com' || 'crunchyroll.com' => 'Crunchyroll',
      'www.netflix.com' || 'netflix.com' => 'Netflix',
      'www.primevideo.com' || 'primevideo.com' => 'Prime Video',
      'www.disneyplus.com' || 'disneyplus.com' => 'Disney+',
      'www.hidive.com' || 'hidive.com' => 'HIDIVE',
      'www.hulu.com' || 'hulu.com' => 'Hulu',
      _ => null,
    };
    if (provider != null) {
      links.putIfAbsent(
        provider,
        () => (provider: provider, url: uri.toString()),
      );
    }
  }
  return links.values.toList(growable: false);
}

String? _image(Object? value, List<String> sizes) {
  final images = _object(value);
  return sizes.map((size) => _webUrl(images?[size])).nonNulls.firstOrNull;
}

T _enumValue<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((value) => value.name == name).firstOrNull ?? fallback;
