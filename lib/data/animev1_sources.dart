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

class AnimeV1Sources {
  AnimeV1Sources({required this._client});

  static const _host = 'animeav1.com';
  static const _candidateLimit = 5;
  static final _slugPattern = RegExp(r'^[a-z0-9-]+$');
  static RegExp _mediaMappingFor(String slug) => RegExp(
    r'\bslug\s*:\s*"' +
        RegExp.escape(slug) +
        r'"\s*,\s*malId\s*:\s*(\d+|null)\b',
  );
  // The episode page renders server data as literal objects for its player.
  static final _embeds = RegExp(
    r'\bembeds\s*:\s*\{(.*?)\}\s*,\s*downloads\s*:',
    dotAll: true,
  );
  static final _variant = RegExp(
    r'"?([A-Za-z0-9_-]+)"?\s*:\s*\[((?:"(?:[^"\\]|\\.)*"|[^\]"])*)\]',
  );
  static final _mirror = RegExp(
    r'\{\s*"?server"?\s*:\s*("(?:[^"\\]|\\.)*")\s*,\s*'
    r'"?url"?\s*:\s*("(?:[^"\\]|\\.)*")\s*\}',
  );

  final http.Client _client;
  late final _publicEmbed = PublicEmbedVideo(client: _client);
  late final _audioLanguage = Mp4AudioLanguage(_client);
  final _matchedSlugs = <int, String>{};
  final _directoryMatches =
      SeriesLookupCache<
        (String, String, bool),
        ({Set<String> exact, Set<String> other})
      >();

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
      final result = await _episode(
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

    final allowMappedCandidates = anime.malId != null;
    final titleKeys = keys.join('\n');
    final matches = await Future.wait([
      for (final title in titles.take(2))
        _directoryMatches.lookup((
          title,
          titleKeys,
          allowMappedCandidates,
        ), () => _search(title, keys, allowMappedCandidates)),
    ]);
    final exact = {for (final match in matches) ...match.exact}..remove(slug);
    final candidates = {
      ...exact,
      if (anime.malId != null)
        for (final match in matches) ...match.other,
    }..remove(slug);
    if (candidates.isEmpty || (anime.malId == null && exact.length != 1)) {
      return const [];
    }

    if (candidates.length == 1) {
      final match = candidates.single;
      final result = await _episode(
        match,
        episode,
        keys,
        anime.malId,
        inspectAudio,
      );
      if (result == null) return const [];
      _matchedSlugs[anime.id] = match;
      return result;
    }

    final verified = (await Future.wait(
      candidates.take(_candidateLimit).map((match) async {
        try {
          final result = await _episode(
            match,
            episode,
            keys,
            anime.malId,
            inspectAudio,
          );
          return result == null ? null : (slug: match, sources: result);
        } on TimeoutException {
          return null;
        } on http.ClientException {
          return null;
        } on IOException {
          return null;
        }
      }),
    )).nonNulls.toList(growable: false);
    if (verified.length != 1) return const [];
    final match = verified.single;
    _matchedSlugs[anime.id] = match.slug;
    return match.sources;
  }

  Future<({Set<String> exact, Set<String> other})> _search(
    String title,
    Set<String> keys,
    bool allowMappedCandidates,
  ) async {
    final page = Uri.https(_host, '/catalogo', {'search': title});
    final document = await _get(page);
    final exact = <String>{};
    final other = <String>{};
    for (final card in document?.querySelectorAll('article') ?? const []) {
      final name = card.querySelector('h3')?.text ?? '';
      final href = card.querySelector('a[href]')?.attributes['href'];
      final slug = _seriesSlug(page, href);
      if (slug == null || name.isEmpty) continue;
      if (keys.contains(_titleKey(name))) {
        exact.add(slug);
      } else if (allowMappedCandidates) {
        other.add(slug);
      }
    }
    return (exact: exact, other: other);
  }

  Future<List<EpisodeVideoSource>?> _episode(
    String slug,
    int episode,
    Set<String> keys,
    int? malId,
    bool inspectAudio,
  ) async {
    final page = Uri.https(_host, '/media/$slug/$episode');
    final document = await _get(page);
    if (document == null) return null;
    final heading = document.querySelector('h1');
    if (heading?.text.trim() != 'Episodio $episode') return null;
    final link = heading?.parent?.querySelector('a[href]');
    if (link == null || _seriesSlug(page, link.attributes['href']) != slug) {
      return null;
    }

    final scripts = [
      for (final tag in document.querySelectorAll('script:not([src])'))
        if (tag.text.contains('__sveltekit_')) tag.text,
    ];
    final mappedIds = {
      if (malId != null)
        for (final script in scripts)
          for (final match in _mediaMappingFor(slug).allMatches(script))
            ?int.tryParse(match.group(1)!),
    };
    final matchesSeries = mappedIds.isNotEmpty
        ? mappedIds.length == 1 && mappedIds.contains(malId)
        : keys.contains(_titleKey(link.text));
    if (!matchesSeries) return null;

    final seen = <(Uri, String?)>{};
    final pending = <Future<EpisodeVideoSource?>>[];
    for (final script in scripts) {
      final embeds = _embeds.firstMatch(script)?.group(1);
      if (embeds == null) continue;
      for (final variant in _variant.allMatches(embeds)) {
        final language = ServerLanguage.providerLabel(variant.group(1));
        for (final mirror in _mirror.allMatches(variant.group(2)!)) {
          try {
            final server = (jsonDecode(mirror.group(1)!) as String).trim();
            final value = (jsonDecode(mirror.group(2)!) as String).trim();
            final url = Uri.tryParse(value);
            if (server.isEmpty ||
                url == null ||
                url.host.isEmpty ||
                url.userInfo.isNotEmpty ||
                (!PublicEmbedVideo.supports(url) &&
                    !isAdvertisedVideoFile(url)) ||
                !seen.add((url, language))) {
              continue;
            }
            pending.add(_source(page, url, server, language, inspectAudio));
          } on FormatException {
            continue;
          }
        }
      }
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
    final id = 'av1:${page.path}:${language ?? ''}:$url';
    if (!PublicEmbedVideo.supports(url)) {
      final video = ResolvedEpisodeVideo(
        url: url.toString(),
        headers: {'Referer': page.toString()},
      );
      return EpisodeVideoSource(
        id: id,
        server: server,
        url: video.url,
        provider: 'AnimeAV1',
        language: inspectAudio
            ? await _audioLanguage.label(language, video)
            : language,
        headers: video.headers,
      );
    }

    final ResolvedEpisodeVideo video;
    try {
      video = await _publicEmbed
          .resolve(url, referer: page)
          .timeout(const Duration(seconds: 4));
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }

    final age = Stopwatch()..start();
    return EpisodeVideoSource(
      id: id,
      server: server,
      provider: 'AnimeAV1',
      url: url.toString(),
      language: inspectAudio
          ? await _audioLanguage.label(language, video)
          : language,
      resolve: () async {
        if (age.elapsed < const Duration(seconds: 20)) return video;
        return _publicEmbed.resolve(url, referer: page);
      },
    );
  }

  Future<Document?> _get(Uri page) async {
    final request = http.Request('GET', page)
      ..followRedirects = false
      ..headers['Accept'] = 'text/html';
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 3));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'AnimeAV1 devolvió el estado ${response.statusCode}.',
        page,
      );
    }
    return html.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  static String? _seriesSlug(Uri page, String? href) {
    final path = href == null ? null : Uri.tryParse(href);
    if (path == null) return null;
    final url = page.resolveUri(path);
    if (url.scheme != 'https' ||
        url.host != _host ||
        url.userInfo.isNotEmpty ||
        url.hasPort && url.port != 443 ||
        url.pathSegments.length != 2 ||
        url.pathSegments.first != 'media') {
      return null;
    }
    final slug = url.pathSegments.last;
    return _slugPattern.hasMatch(slug) ? slug : null;
  }

  static String _titleKey(String title) =>
      _trimmedTitle(title)
          .replaceAll(RegExp(r'[^\p{L}\p{N}!?#&+]', unicode: true), '');

  static String _titleSlug(String title) =>
      _trimmedTitle(title)
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');

  static String _trimmedTitle(String title) =>
      removeDiacritics(title.toLowerCase())
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '')
          .replaceAll('shippuuden', 'shippuden');
}
