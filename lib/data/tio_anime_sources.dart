import 'dart:convert';

import 'package:diacritic/diacritic.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';
import 'catalog.dart';
import 'public_embed_video.dart';
import 'series_lookup_cache.dart';
import 'series_title_aliases.dart';

class TioAnimeSources {
  TioAnimeSources({required this._client});

  static const _host = 'tioanime.com';
  static final _slugPattern = RegExp(r'^[a-z0-9-]+$');
  static final _videoAssignment = RegExp(
    r'(?:^|[;\n])\s*(?:var|let|const)\s+videos\s*=\s*(\[[\s\S]*?\])\s*;',
  );
  static final _episodeHeading = RegExp(
    r'^(.+?)\s+(\d+)(?:\s+(?:sub\.?\s+espa[nñ]ol|espa[nñ]ol latino|subtitulado|doblaje latino))?$',
    caseSensitive: false,
  );
  final http.Client _client;
  late final _publicEmbed = PublicEmbedVideo(client: _client);
  final _seriesMatches = SeriesLookupCache<(int, String), String?>();

  Future<List<EpisodeVideoSource>> find(Anime anime, int episode) async {
    if (episode < 1) return [];
    final slug = await _findSlug(anime);
    if (slug == null) return [];

    final page = Uri.https(_host, '/ver/$slug-$episode');
    final document = await _get(page);
    if (document == null) return [];
    final pageTitle =
        document.querySelector('meta[name="title"]')?.attributes['content'] ??
        document.querySelector('title')?.text ??
        '';
    final language = _episodeLanguage(pageTitle);
    final canonicalHref = document
        .querySelector('link[rel="canonical"]')
        ?.attributes['href'];
    final canonical = canonicalHref == null
        ? null
        : Uri.tryParse(canonicalHref);
    final heading =
        document.querySelector('h1.anime-title')?.text.trim() ?? pageTitle;
    final match = _episodeHeading.firstMatch(heading.trim());
    if (match == null ||
        int.tryParse(match[2]!) != episode ||
        (canonicalHref == null
            ? !_titles(anime)
                  .any((title) => _matchName(title) == _matchName(match[1]!))
            : canonical == null || page.resolveUri(canonical) != page)) {
      return [];
    }
    final sources = <EpisodeVideoSource>[];
    final seen = <String>{};
    final variants = <String, int>{};

    for (final entry in _rows(document)) {
      if (entry is! List || entry.length < 2) continue;
      if (entry[0] is! String || entry[1] is! String) continue;
      final server = (entry[0] as String).trim();
      final rawUrl = Uri.tryParse((entry[1] as String).trim());
      if (rawUrl == null) continue;
      final url = page.resolveUri(rawUrl);
      final direct = isAdvertisedVideoFile(url);
      final publicEmbed = PublicEmbedVideo.supports(url);
      if (server.isEmpty ||
          !_isWebUrl(url) ||
          url == page ||
          (!direct && !publicEmbed) ||
          (entry.length > 3 && (entry[3] == 1 || entry[3] == true)) ||
          !seen.add(url.toString())) {
        continue;
      }
      final serverKey = _matchName(server);
      final variant = variants.update(
        serverKey,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      sources.add(
        EpisodeVideoSource(
          id: 'tio:$slug:$episode:$serverKey:$variant',
          server: server,
          url: url.toString(),
          provider: 'TioAnime',
          language: language,
          headers: direct ? {'Referer': page.toString()} : const {},
          resolve: publicEmbed
              ? () => _publicEmbed.resolve(url, referer: page)
              : null,
        ),
      );
    }
    return sources;
  }

  Set<String> _titles(Anime anime) => providerTitles(
    [anime.subtitle, anime.title],
    anime.alternateTitles,
    isTvSeries: anime.format == AnimeFormat.tv,
  )..removeWhere((title) => title.length < 2 || title.length > 100);

  Future<String?> _findSlug(Anime anime) {
    final titles = _titles(anime);
    return _seriesMatches.lookup((
      anime.id,
      titles.join('\n'),
    ), () => _searchSeries(titles));
  }

  Future<String?> _searchSeries(Set<String> titles) async {
    final names = titles.map(_matchName).toSet()..remove('');
    for (final title in titles.take(3)) {
      final query = _searchTitle(title);
      final doc = await _get(Uri.https(_host, '/directorio', {'q': query}));
      if (doc == null) continue;

      final matches = <String>{};
      for (final card in doc.querySelectorAll('article.anime a[href]')) {
        final name = card.querySelector('.title')?.text ?? '';
        if (!names.contains(_matchName(name))) continue;
        final href = Uri.tryParse(card.attributes['href']!);
        if (href == null) continue;
        final link = Uri.https(_host).resolveUri(href);
        if (link.host != _host ||
            link.pathSegments.length != 2 ||
            link.pathSegments.first != 'anime') {
          continue;
        }
        final slug = link.pathSegments.last;
        if (_slugPattern.hasMatch(slug)) matches.add(slug);
      }
      if (matches.length == 1) return matches.single;
    }
    return null;
  }

  Future<Document?> _get(Uri uri) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'text/html'})
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'TioAnime devolvió el estado ${response.statusCode}.',
        uri,
      );
    }
    return html.parse(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  Iterable<Object?> _rows(Document document) {
    for (final script in document.querySelectorAll('script:not([src])')) {
      final json = _videoAssignment.firstMatch(script.text)?.group(1);
      if (json == null) continue;
      try {
        final rows = jsonDecode(json);
        if (rows is List) return rows;
      } on FormatException {
        continue;
      }
    }
    return const [];
  }

  static bool _isWebUrl(Uri url) =>
      const {'http', 'https'}.contains(url.scheme) &&
      url.host.isNotEmpty &&
      url.userInfo.isEmpty;

  static String? _episodeLanguage(String title) {
    final label = removeDiacritics(title.toLowerCase());
    if (RegExp(r'\b(espanol latino|doblaje latino)\b').hasMatch(label)) {
      return 'Español Latino';
    }
    if (RegExp(r'\b(sub\.?\s+espanol|subtitulado)\b').hasMatch(label)) {
      return 'Sub-Español';
    }
    return null;
  }

  static String _searchTitle(String value) => value
      .replaceAll(RegExp(r'[:!?,]+'), ' ')
      .replaceAll(RegExp('shippuuden', caseSensitive: false), 'shippuden')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _matchName(String value) =>
      removeDiacritics(value.toLowerCase())
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '')
          .replaceAll('shippuuden', 'shippuden')
          .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
}
