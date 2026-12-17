import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:diacritic/diacritic.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';
import 'catalog.dart';
import 'public_embed_video.dart';
import 'series_lookup_cache.dart';
import 'series_title_aliases.dart';

class MonosChinosSources {
  MonosChinosSources({required this._client});

  static const _host = 'monoschinos.st';
  static final _slugPattern = RegExp(r'^([a-z0-9-]+)-sub-espanol$');
  static final _episodeTitle = RegExp(r'^(.+?)\s+episodio\s+(\d+)\b(.*)$');
  final http.Client _client;
  late final _publicEmbed = PublicEmbedVideo(client: _client);
  final Map<int, String> _matchedSlugs = {};
  final _directoryMatches = SeriesLookupCache<(String, String), String?>();

  Future<List<EpisodeVideoSource>> find(Anime anime, int episode) async {
    if (episode < 1) return const [];
    final titles = providerTitles(
      [anime.subtitle, anime.title],
      anime.alternateTitles,
      isTvSeries: anime.format == AnimeFormat.tv,
    )..removeWhere((title) => title.length > 100);
    final names = titles.map(_matchName).toSet()..remove('');
    if (names.isEmpty) return const [];

    final attempted = <String>{};
    final slug = _matchedSlugs[anime.id] ?? _titleSlug(titles.first);
    if (slug.isNotEmpty) {
      attempted.add(slug);
      final result = await _findEpisode(slug, episode, names);
      if (result != null) {
        _matchedSlugs[anime.id] = slug;
        return result;
      }
    }

    for (final title in titles.take(2)) {
      final match = await _directoryMatches.lookup((
        title,
        names.join('\n'),
      ), () => _search(title, names));
      if (match == null || !attempted.add(match)) continue;
      final result = await _findEpisode(match, episode, names);
      if (result == null) continue;
      _matchedSlugs[anime.id] = match;
      return result;
    }
    return const [];
  }

  Future<String?> _search(String title, Set<String> names) async {
    final page = Uri.https(_host, '/buscar', {'q': title});
    final document = await _get(page);
    if (document == null) return null;

    final matches = <String>{};
    for (final card in document.querySelectorAll('article a.card-wrap[href]')) {
      final name = card.querySelector('img[alt]')?.attributes['alt'];
      if (name == null || !names.contains(_matchName(name))) continue;
      final href = Uri.tryParse(card.attributes['href']!);
      if (href == null) continue;
      final url = page.resolveUri(href);
      if (!_isPublicUrl(url) ||
          url.host != _host ||
          url.pathSegments.length != 2 ||
          url.pathSegments.first != 'anime') {
        continue;
      }
      final match = _slugPattern.firstMatch(url.pathSegments.last)?.group(1);
      if (match != null) matches.add(match);
    }
    return matches.length == 1 ? matches.single : null;
  }

  Future<List<EpisodeVideoSource>?> _findEpisode(
    String slug,
    int episode,
    Set<String> names,
  ) async {
    final page = Uri.https(_host, '/ver/$slug-episodio-$episode');
    final document = await _get(page);
    if (document == null) return null;
    final canonical = document
        .querySelector('link[rel="canonical"]')
        ?.attributes['href'];
    if (canonical == null || Uri.tryParse(canonical) != page) return null;
    final title = document
        .querySelector('meta[property="og:title"]')
        ?.attributes['content'];
    final titleMatch = _episodeTitle.firstMatch(
      removeDiacritics(title ?? '').trim().toLowerCase(),
    );
    if (titleMatch == null ||
        !names.contains(_matchName(titleMatch.group(1)!)) ||
        int.tryParse(titleMatch.group(2)!) != episode) {
      return null;
    }

    final language = _language(titleMatch.group(3)!);
    final pending = <Future<EpisodeVideoSource?>>[];
    final seen = <Uri>{};
    for (final button in document.querySelectorAll('button[data-player]')) {
      final server = button.text.trim();
      final url = _playerUrl(page, button.attributes['data-player']!);
      if (server.isEmpty || url == null || !seen.add(url)) continue;
      if (!PublicEmbedVideo.supports(url) && !isAdvertisedVideoFile(url)) {
        continue;
      }
      pending.add(_source(page, url, server, language));
    }

    return (await Future.wait(pending)).nonNulls.toList(growable: false);
  }

  Future<EpisodeVideoSource?> _source(
    Uri page,
    Uri url,
    String server,
    String? language,
  ) async {
    final id = 'monos:${page.path}:${url.host}${url.path}';
    if (!PublicEmbedVideo.supports(url)) {
      return EpisodeVideoSource(
        id: id,
        server: server,
        url: url.toString(),
        provider: 'MonosChinos',
        language: language,
        headers: {'Referer': page.toString()},
      );
    }

    final ResolvedEpisodeVideo video;
    try {
      video = await _publicEmbed
          .resolve(url, referer: page)
          .timeout(const Duration(seconds: 5));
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
    ResolvedEpisodeVideo? cached = video;
    return EpisodeVideoSource(
      id: id,
      server: server,
      url: url.toString(),
      provider: 'MonosChinos',
      language: language,
      resolve: () async {
        final saved = cached;
        cached = null;
        if (saved != null && age.elapsed < const Duration(seconds: 20)) {
          return saved;
        }
        return _publicEmbed.resolve(url, referer: page);
      },
    );
  }

  Future<Document?> _get(Uri uri) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'text/html'})
        .timeout(const Duration(seconds: 5));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'MonosChinos devolvió el estado ${response.statusCode}.',
        uri,
      );
    }
    return html.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  static Uri? _playerUrl(Uri page, String value) {
    try {
      final url = page.resolve(utf8.decode(base64Decode(value.trim())).trim());
      return _isPublicUrl(url) && url != page ? url : null;
    } on FormatException {
      return null;
    }
  }

  static bool _isPublicUrl(Uri url) =>
      url.scheme == 'https' && url.host.isNotEmpty && url.userInfo.isEmpty;

  static String? _language(String suffix) {
    if (RegExp(r'\b(espanol latino|doblaje latino)\b').hasMatch(suffix)) {
      return 'Español Latino';
    }
    if (RegExp(r'\bsub[.\s-]*(espanol|castellano)\b').hasMatch(suffix)) {
      return 'Sub-Español';
    }
    if (RegExp(r'\bcastellano\b').hasMatch(suffix)) return 'Castellano';
    return null;
  }

  static String _matchName(String title) =>
      removeDiacritics(title.toLowerCase())
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '')
          .replaceAll('shippuuden', 'shippuden')
          .replaceAll(RegExp(r'[^\p{L}\p{N}!?#&+]', unicode: true), '');

  static String _titleSlug(String title) =>
      removeDiacritics(title.toLowerCase())
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '')
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
}
