import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:diacritic/diacritic.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';
import 'catalog.dart';
import 'mp4_audio_language.dart';
import 'public_embed_video.dart';
import 'series_lookup_cache.dart';
import 'series_title_aliases.dart';

class TvAnimeSources {
  TvAnimeSources({required this._client});

  static const _host = 'tvanime.tv';
  static const _timeout = Duration(seconds: 4);
  static final _episodeTitle = RegExp(
    r'^(.+)\s+-\s+episodio\s+(\d+)$',
    caseSensitive: false,
  );
  static final _slugPattern = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

  final http.Client _client;
  late final _publicEmbed = PublicEmbedVideo(client: _client);
  late final _audioLanguage = Mp4AudioLanguage(_client);
  final _matchedSlugs = <int, String>{};
  final _directoryMatches = SeriesLookupCache<(String, String), Set<String>>();

  Future<List<EpisodeVideoSource>> find(
    Anime anime,
    int episode, {
    bool inspectAudio = true,
  }) async {
    if (episode < 1) return const [];
    final titles = providerTitles(
      [anime.subtitle, anime.title],
      anime.alternateTitles,
      isTvSeries: anime.format == AnimeFormat.tv,
    )..removeWhere((title) => title.length > 100);
    final keys = titles.map(_titleKey).toSet()..remove('');
    if (keys.isEmpty) return const [];

    final slug = _matchedSlugs[anime.id] ?? _titleSlug(titles.first);
    if (slug.isNotEmpty) {
      final result = await _findEpisode(
        slug,
        episode,
        keys,
        anime.malId,
        inspectAudio,
      );
      if (result != null) {
        _matchedSlugs[anime.id] = slug;
        return result;
      }
    }

    if (anime.malId case final malId?) {
      final aliasSlugs = titles
          .map(_titleSlug)
          .where((value) => value.isNotEmpty && value != slug)
          .toSet()
          .take(2);
      final verified = (await Future.wait(
        aliasSlugs.map((alias) async {
          try {
            final sources = await _findEpisode(
              alias,
              episode,
              keys,
              malId,
              inspectAudio,
            );
            return sources == null ? null : (slug: alias, sources: sources);
          } on TimeoutException {
            return null;
          } on http.ClientException {
            return null;
          } on IOException {
            return null;
          }
        }),
      )).nonNulls.toList(growable: false);
      if (verified.length == 1) {
        final match = verified.single;
        _matchedSlugs[anime.id] = match.slug;
        return match.sources;
      }
    }

    final matches = (await _directoryMatches.lookup((
      titles.first,
      keys.join('\n'),
    ), () => _search(titles.first, keys))).difference({slug});
    if (matches.length != 1) return const [];

    final matchedSlug = matches.single;
    final result = await _findEpisode(
      matchedSlug,
      episode,
      keys,
      anime.malId,
      inspectAudio,
    );
    if (result == null) return const [];
    _matchedSlugs[anime.id] = matchedSlug;
    return result;
  }

  Future<Set<String>> _search(String title, Set<String> keys) async {
    final directory = Uri.https(_host, '/directorio', {'q': title});
    final document = await _get(directory);
    if (document == null) return const {};
    final matches = <String>{};
    for (final card in document.querySelectorAll('.anime-card-title a[href]')) {
      if (!keys.contains(_titleKey(card.text))) continue;
      final url = _publicUrl(directory, card.attributes['href']);
      if (url == null ||
          url.host != _host ||
          url.pathSegments.length != 2 ||
          url.pathSegments.first != 'anime') {
        continue;
      }
      final match = url.pathSegments.last;
      if (_slugPattern.hasMatch(match)) matches.add(match);
    }
    return matches;
  }

  Future<List<EpisodeVideoSource>?> _findEpisode(
    String slug,
    int episode,
    Set<String> keys,
    int? malId,
    bool inspectAudio,
  ) async {
    final page = Uri.https(_host, '/anime/$slug/episodio/episodio-$episode');
    final document = await _get(page);
    if (document == null) return null;
    final canonical = document
        .querySelector('link[rel="canonical"]')
        ?.attributes['href'];
    final title = document
        .querySelector('meta[property="og:title"]')
        ?.attributes['content'];
    final match = _episodeTitle.firstMatch(title?.trim() ?? '');
    final mappedIds = {
      for (final stat in document.querySelectorAll('.anime-detail-item'))
        if (stat.querySelector('small')?.text.trim().toUpperCase() == 'MAL ID')
          if (int.tryParse(stat.querySelector('strong')?.text.trim() ?? '')
              case final id? when id > 0)
            id,
    };
    final matchesSeries = malId != null && mappedIds.isNotEmpty
        ? mappedIds.length == 1 && mappedIds.contains(malId)
        : match != null && keys.contains(_titleKey(match[1]!));
    if (_publicUrl(page, canonical) != page ||
        match == null ||
        !matchesSeries ||
        int.tryParse(match[2]!) != episode) {
      return null;
    }

    final unique = <(Uri, String?)>{};
    final pending = <Future<EpisodeVideoSource?>>[];
    for (final button in document.querySelectorAll(
      'button[data-server-url][data-server-name]',
    )) {
      final url = _publicUrl(page, button.attributes['data-server-url']);
      final name = button.attributes['data-server-name']!.trim();
      final language = ServerLanguage.providerLabel(
        button.attributes['data-server-language'],
      );
      if (url == null || name.isEmpty || !unique.add((url, language))) continue;
      pending.add(_source(page, url, name, language, inspectAudio));
    }
    return (await Future.wait(pending)).nonNulls.toList(growable: false);
  }

  Future<EpisodeVideoSource?> _source(
    Uri page,
    Uri url,
    String server,
    String? language,
    bool inspectAudio,
  ) async {
    final embed = PublicEmbedVideo.supports(url);
    if (!embed && !isAdvertisedVideoFile(url)) return null;
    ResolvedEpisodeVideo video;
    if (embed) {
      try {
        video = await _publicEmbed
            .resolve(url, referer: page)
            .timeout(_timeout);
      } on TimeoutException {
        return null;
      } on http.ClientException {
        return null;
      } on IOException {
        return null;
      } on FormatException {
        return null;
      }
    } else {
      video = ResolvedEpisodeVideo(
        url: url.toString(),
        headers: {'Referer': page.toString()},
      );
    }
    final age = Stopwatch()..start();
    return EpisodeVideoSource(
      id: 'tvanime:${language ?? ''}:$url',
      server: server,
      url: url.toString(),
      provider: 'TVAnime',
      language: inspectAudio
          ? await _audioLanguage.label(language, video)
          : language,
      headers: embed ? const {} : video.headers,
      resolve: embed
          ? () async {
              if (age.elapsed < const Duration(seconds: 20)) return video;
              return _publicEmbed.resolve(url, referer: page);
            }
          : null,
    );
  }

  Future<Document?> _get(Uri uri) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'text/html'})
        .timeout(_timeout);
    if (response.statusCode == 404 || response.statusCode == 410) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'TVAnime devolvió el estado ${response.statusCode}.',
        uri,
      );
    }
    return html.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  static Uri? _publicUrl(Uri base, String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value.trim());
    if (uri == null) return null;
    final url = base.resolveUri(uri);
    return url.scheme == 'https' && url.host.isNotEmpty && url.userInfo.isEmpty
        ? url
        : null;
  }

  static String _normalizedTitle(String title) =>
      removeDiacritics(title.toLowerCase())
          .trim()
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '');

  static String _titleKey(String title) =>
      _normalizedTitle(title)
          .replaceAll('shippuuden', 'shippuden')
          .replaceAll(RegExp(r'[^\p{L}\p{N}!?#&+]', unicode: true), '');

  static String _titleSlug(String title) =>
      _normalizedTitle(title)
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
}
