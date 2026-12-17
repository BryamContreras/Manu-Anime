import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';
import 'anilist_title_aliases.dart';
import 'animev1_sources.dart';
import 'catalog.dart';
import 'jk_anime_sources.dart';
import 'monoschinos_sources.dart';
import 'tio_anime_sources.dart';
import 'tv_anime_sources.dart';

class EpisodeSourceAvailability {
  const EpisodeSourceAvailability({
    required this.sources,
    required this.unresponsiveProviders,
    this.matchedProviders,
  });

  final List<EpisodeVideoSource> sources;
  final Set<String> unresponsiveProviders;
  final Set<String>? matchedProviders;

  Set<String> get providers =>
      matchedProviders ??
      sources.map((source) => source.provider).whereType<String>().toSet();
  bool get hasCompatibleSource =>
      sources.isNotEmpty || (matchedProviders?.isNotEmpty ?? false);
  bool get isConfirmed => unresponsiveProviders.isEmpty;
}

typedef _EpisodeSourceKey = ({
  int animeId,
  int episode,
  int? malId,
  AnimeFormat format,
  bool hasAniListAliases,
  bool inspectAudio,
  String titles,
});

class EpisodeSources {
  EpisodeSources({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  late final _anilistAliases = AniListTitleAliases(_client);
  late final _jkAnime = JkAnimeSources(client: _client);
  late final _tioAnime = TioAnimeSources(client: _client);
  late final _monosChinos = MonosChinosSources(client: _client);
  late final _animeV1 = AnimeV1Sources(client: _client);
  late final _tvAnime = TvAnimeSources(client: _client);
  final _pending = <_EpisodeSourceKey, Future<EpisodeSourceAvailability>>{};
  final _catalogAvailability =
      <
        _EpisodeSourceKey,
        ({EpisodeSourceAvailability availability, DateTime expiresAt})
      >{};

  Future<List<EpisodeVideoSource>> find(Anime anime, int episode) async {
    final availability = await check(anime, episode, inspectAudio: true);
    if (!availability.hasCompatibleSource && !availability.isConfirmed) {
      throw const CatalogException(
        'Una de las fuentes no respondió. Reintenta para volver a buscar servidores.',
      );
    }
    return availability.sources;
  }

  Future<EpisodeSourceAvailability> check(
    Anime anime,
    int episode, {
    bool inspectAudio = false,
  }) => _checkPending(anime, _sourceKey(anime, episode, inspectAudio));

  Future<EpisodeSourceAvailability> checkCatalog(
    Anime anime,
    int episode,
  ) async {
    final key = _sourceKey(anime, episode, false);
    final cached = _catalogAvailability.remove(key);
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      _catalogAvailability[key] = cached;
      return cached.availability;
    }

    final result = await _checkPending(anime, key);
    final availability = EpisodeSourceAvailability(
      sources: const [],
      matchedProviders: result.providers,
      unresponsiveProviders: result.unresponsiveProviders,
    );
    if (availability.hasCompatibleSource || availability.isConfirmed) {
      final ttl = availability.hasCompatibleSource
          ? const Duration(minutes: 5)
          : const Duration(minutes: 2);
      _catalogAvailability[key] = (
        availability: availability,
        expiresAt: DateTime.now().add(ttl),
      );
      if (_catalogAvailability.length > 128) {
        _catalogAvailability.remove(_catalogAvailability.keys.first);
      }
    }
    return availability;
  }

  _EpisodeSourceKey _sourceKey(Anime anime, int episode, bool inspectAudio) => (
    animeId: anime.id,
    episode: episode,
    malId: anime.malId,
    format: anime.format,
    hasAniListAliases: anime.hasAniListAliases,
    inspectAudio: inspectAudio,
    titles: [anime.title, anime.subtitle, ...anime.alternateTitles].join('\n'),
  );

  Future<EpisodeSourceAvailability> _checkPending(
    Anime anime,
    _EpisodeSourceKey key,
  ) async {
    if (key.episode < 1) {
      return const EpisodeSourceAvailability(
        sources: [],
        unresponsiveProviders: {},
      );
    }
    return _pending.putIfAbsent(
      key,
      () => _check(anime, key.episode, key.inspectAudio).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  Future<EpisodeSourceAvailability> _check(
    Anime anime,
    int episode,
    bool inspectAudio,
  ) async {
    var results = await _findProviders(anime, episode, const {
      'JKAnime',
      'TioAnime',
      'MonosChinos',
      'AnimeAV1',
      'TVAnime',
    }, inspectAudio);
    var availability = _availability(results);
    // Retry providers whose exact Kitsu-title lookup returned no sources.
    // AniList aliases are accepted only from the entry linked to this MAL ID.
    final emptyProviders = {
      for (final result in results)
        if (result.sources case final sources? when sources.isEmpty)
          result.provider,
    };
    if (emptyProviders.isNotEmpty &&
        anime.malId != null &&
        !anime.hasAniListAliases) {
      try {
        final aliases = await _anilistAliases.forMalId(anime.malId!);
        final expanded = anime.withAlternateTitles(aliases, fromAniList: true);
        if (expanded.alternateTitles.length > anime.alternateTitles.length) {
          final retryResults = await _findProviders(
            expanded,
            episode,
            emptyProviders,
            inspectAudio,
          );
          final retriesByProvider = {
            for (final result in retryResults) result.provider: result,
          };
          results = [
            for (final original in results)
              if (original.sources?.isEmpty == true &&
                  retriesByProvider[original.provider]?.sources?.isNotEmpty ==
                      true)
                retriesByProvider[original.provider]!
              else
                original,
          ];
          availability = _availability(results);
        }
      } on TimeoutException {
        // Keep the exact-title result when AniList is unavailable.
      } on http.ClientException {
        // Keep the exact-title result when AniList is unavailable.
      } on IOException {
        // Keep the exact-title result when AniList is unavailable.
      } on FormatException {
        // Keep the exact-title result when AniList is unavailable.
      }
    }
    return availability;
  }

  Future<List<({String provider, List<EpisodeVideoSource>? sources})>>
  _findProviders(
    Anime anime,
    int episode,
    Set<String> providers,
    bool inspectAudio,
  ) => Future.wait([
    if (providers.contains('JKAnime'))
      _lookup('JKAnime', _jkAnime.find(anime, episode)),
    if (providers.contains('TioAnime'))
      _lookup('TioAnime', _tioAnime.find(anime, episode)),
    if (providers.contains('MonosChinos'))
      _lookup('MonosChinos', _monosChinos.find(anime, episode)),
    if (providers.contains('AnimeAV1'))
      _lookup(
        'AnimeAV1',
        _animeV1.find(anime, episode, inspectAudio: inspectAudio),
      ),
    if (providers.contains('TVAnime'))
      _lookup(
        'TVAnime',
        _tvAnime.find(anime, episode, inspectAudio: inspectAudio),
      ),
  ]);

  EpisodeSourceAvailability _availability(
    List<({String provider, List<EpisodeVideoSource>? sources})> results,
  ) {
    final unique = <(String, String?), EpisodeVideoSource>{};
    final unresponsive = <String>{};
    final matched = <String>{};
    for (final result in results) {
      final sources = result.sources;
      if (sources == null) {
        unresponsive.add(result.provider);
        continue;
      }
      if (sources.isNotEmpty) matched.add(result.provider);
      for (final source in sources) {
        final language = ServerLanguage.from(source.language);
        final languageKey = language == ServerLanguage.other
            ? source.language
            : language.label;
        unique.putIfAbsent((source.url, languageKey), () => source);
      }
    }
    return EpisodeSourceAvailability(
      sources: unique.values.toList(growable: false),
      unresponsiveProviders: Set.unmodifiable(unresponsive),
      matchedProviders: Set.unmodifiable(matched),
    );
  }

  Future<({String provider, List<EpisodeVideoSource>? sources})> _lookup(
    String provider,
    Future<List<EpisodeVideoSource>> pending,
  ) async {
    try {
      return (
        provider: provider,
        sources: await pending.timeout(const Duration(seconds: 14)),
      );
    } on TimeoutException {
      return (provider: provider, sources: null);
    } on http.ClientException {
      return (provider: provider, sources: null);
    } on IOException {
      return (provider: provider, sources: null);
    } on FormatException {
      return (provider: provider, sources: null);
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
