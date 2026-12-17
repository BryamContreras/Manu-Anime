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

class JkAnimeSources {
  JkAnimeSources({required this._client});

  static const _host = 'jkanime.net';
  static const _origin = 'https://$_host';
  static const _userAgent = 'ManuAnime/0.2';
  static final _videoAssignment = RegExp(
    r'''\bvideo\[(\d+)\]\s*=\s*'<iframe\b[^>]*\bsrc="([^"]+)"''',
    caseSensitive: false,
  );
  static final _externalArray = RegExp(
    r'\bvar\s+servers\s*=\s*(\[[^;]*\])\s*;',
  );
  static final _scriptSource = RegExp(
    r'''(?:\b(?:file|src|url)\s*:\s*|\bloadSource\(\s*)["']([^"'\s<>]+)["']''',
    caseSensitive: false,
  );
  static final _episodeHeading = RegExp(
    r'^episodio\s+(\d+)\b',
    caseSensitive: false,
  );

  final http.Client _client;
  late final _publicEmbed = PublicEmbedVideo(client: _client);
  final _seriesMatches = SeriesLookupCache<(int, AnimeFormat, String), Uri?>();

  Future<List<EpisodeVideoSource>> find(Anime anime, int episode) async {
    if (episode < 1) return const [];
    final series = await _series(anime);
    if (series == null) return const [];
    final page = series.resolve('./$episode/');
    final body = await _page(page);
    if (body == null) return const [];
    final document = html.parse(body);
    final canonical = document
        .querySelector('meta[property="og:url"]')
        ?.attributes['content'];
    final heading = document.querySelector('h1')?.text.trim();
    final episodeText = heading == null
        ? null
        : _episodeHeading.firstMatch(heading)?[1];
    final visibleEpisode = episodeText == null
        ? null
        : int.tryParse(episodeText);
    if ((canonical == null && visibleEpisode == null) ||
        (canonical != null && !_sameEpisode(page, canonical)) ||
        (visibleEpisode != null && visibleEpisode != episode)) {
      return const [];
    }
    final languages = {
      for (final option in document.querySelectorAll('#deflang option[value]'))
        option.attributes['value']!: option.text.trim(),
    };
    final players = {
      for (final match in _videoAssignment.allMatches(body))
        match[1]!: _webUri(page, match[2]!),
    };
    final sources = <EpisodeVideoSource>[];
    for (final button in document.querySelectorAll('.bg-servers a[data-id]')) {
      final embed = players[button.attributes['data-id']];
      final name = button.text.trim();
      if (embed == null || name.isEmpty) continue;
      final languageCode = button.classes
          .where((value) => value.startsWith('lg_'))
          .firstOrNull
          ?.substring(3);
      final language = languages[languageCode];
      final sitePlayer =
          embed.host == _host &&
          const {
            '/jkplayer/tengu',
            '/jkplayer/um',
            '/jkplayer/umv',
          }.contains(embed.path);
      final publicEmbed = PublicEmbedVideo.supports(embed);
      if (!sitePlayer && !publicEmbed && !isAdvertisedVideoFile(embed)) {
        continue;
      }
      sources.add(
        EpisodeVideoSource(
          id: 'jk:${_titleKey(name)}:${languageCode ?? ''}',
          server: name,
          provider: 'JKAnime',
          language: language,
          url: embed.toString(),
          headers: !sitePlayer && !publicEmbed
              ? {'Referer': page.toString()}
              : const {},
          resolve: sitePlayer
              ? () => _resolvePlayer(embed, page)
              : publicEmbed
              ? () => _publicEmbed.resolve(embed, referer: page)
              : null,
        ),
      );
    }
    sources.addAll(_providerSources(body, page, languages));
    return sources;
  }

  Future<Uri?> _series(Anime anime) async {
    final titles = providerTitles(
      [anime.subtitle, anime.title],
      anime.alternateTitles,
      isTvSeries: anime.format == AnimeFormat.tv,
    );
    return _seriesMatches.lookup((
      anime.id,
      anime.format,
      titles.join('\n'),
    ), () => _searchSeries(titles, anime.format));
  }

  Future<Uri?> _searchSeries(Set<String> titles, AnimeFormat format) async {
    final keys = titles.map(_titleKey).where((key) => key.isNotEmpty).toSet();
    final fullQueries = titles.where((title) => title.length <= 100).take(3);
    final prefixes =
        {
              for (final title in titles)
                if (title.indexOf(':') case final index when index > 0)
                  title.substring(0, index).trim(),
            }
            .where((prefix) => prefix.isNotEmpty && prefix.length <= 100)
            .toList()
          ..sort((left, right) => right.length.compareTo(left.length));
    final queries = {
      ...fullQueries.take(1),
      ...prefixes.take(2),
      ...fullQueries,
    };
    for (final title in queries) {
      final searchTitle = title.replaceAll(RegExp(r'[:!?,]+'), ' ').trim();
      final search = Uri(
        scheme: 'https',
        host: _host,
        pathSegments: ['buscar', searchTitle, ''],
      );
      final body = await _page(search);
      if (body == null) continue;
      final matches = <Uri>{};
      final aliases = <Uri>{};
      for (final card in html.parse(body).querySelectorAll('.anime__item')) {
        final link = card.querySelector('h5 a[href]');
        if (link == null) continue;
        final type = card.querySelector('.anime__item__text li.peli')?.text;
        if (type != null &&
            _titleKey(type) == 'pelicula' &&
            format == AnimeFormat.tv) {
          continue;
        }
        final uri = _webUri(search, link.attributes['href']!);
        if (uri != null && uri.host == _host && uri.pathSegments.length <= 2) {
          final slug = uri.pathSegments.firstOrNull;
          if (slug != null && slug.isNotEmpty) {
            final series = Uri.https(_host, '/$slug/');
            if (keys.contains(_titleKey(link.text))) {
              matches.add(series);
            } else if (keys.contains(_titleKey(slug))) {
              aliases.add(series);
            }
          }
        }
      }
      if (matches.length == 1) {
        return matches.single;
      }
      if (matches.isEmpty &&
          aliases.length == 1 &&
          await _hasMatchingAlias(aliases.single, keys)) {
        return aliases.single;
      }
    }
    return null;
  }

  Future<bool> _hasMatchingAlias(Uri series, Set<String> keys) async {
    final body = await _page(series);
    if (body == null) return false;
    final document = html.parse(body);
    final canonical = document
        .querySelector('meta[property="og:url"]')
        ?.attributes['content'];
    if (canonical == null || !_sameEpisode(series, canonical)) return false;
    final entries = document
        .querySelector('.alternativost .related_div')
        ?.nodes;
    if (entries == null) return false;
    for (var index = 0; index + 1 < entries.length; index++) {
      if (entries[index] case final Element label
          when label.localName == 'b' && label.classes.contains('t')) {
        if (entries[index + 1] case Text(:final data)
            when keys.contains(_titleKey(data))) {
          return true;
        }
      }
    }
    return false;
  }

  Iterable<EpisodeVideoSource> _providerSources(
    String body,
    Uri page,
    Map<String, String> languages,
  ) sync* {
    final json = _externalArray.firstMatch(body)?[1];
    if (json == null) return;
    final List<dynamic> rows;
    try {
      final parsed = jsonDecode(json);
      if (parsed is! List<dynamic>) return;
      rows = parsed;
    } on FormatException {
      return;
    }
    for (final row in rows.whereType<Map<String, dynamic>>()) {
      final name = row['server'];
      final encoded = row['remote'];
      if (name is! String || encoded is! String) continue;
      if (const {'mediafire', '1fichier'}.contains(name.toLowerCase())) {
        continue;
      }
      final String link;
      try {
        link = utf8.decode(base64.decode(encoded)).trim();
      } on FormatException {
        continue;
      }
      final uri = _webUri(page, link);
      if (uri == null) continue;
      final publicEmbed = PublicEmbedVideo.supports(uri);
      if (!publicEmbed && !isAdvertisedVideoFile(uri)) continue;
      final lang = row['lang']?.toString();
      yield EpisodeVideoSource(
        id: 'jk-hoster:${_titleKey(name)}:${lang ?? ''}',
        server: name,
        provider: 'JKAnime',
        language: languages[lang],
        url: uri.toString(),
        headers: publicEmbed ? const {} : {'Referer': page.toString()},
        resolve: publicEmbed
            ? () => _publicEmbed.resolve(uri, referer: page)
            : null,
      );
    }
  }

  Future<ResolvedEpisodeVideo> _resolvePlayer(
    Uri embed,
    Uri episodePage,
  ) async {
    final body = await _page(embed, referer: episodePage);
    if (body == null) {
      throw const FormatException('El servidor no entregó el reproductor.');
    }
    final document = html.parse(body);
    final candidates = [
      for (final element in document.querySelectorAll(
        'video[src], source[src]',
      ))
        element.attributes['src']!,
      for (final script in document.querySelectorAll('script'))
        for (final match in _scriptSource.allMatches(script.text)) match[1]!,
    ];
    for (final value in candidates) {
      final uri = _webUri(embed, value.replaceAll(r'\/', '/'));
      if (uri == null || !isVideoFile(uri)) continue;
      return ResolvedEpisodeVideo(
        url: uri.toString(),
        headers: const {
          'Referer': '$_origin/',
          'Origin': _origin,
          'User-Agent': _userAgent,
        },
      );
    }
    throw const FormatException('El servidor no publicó un video compatible.');
  }

  Future<String?> _page(Uri uri, {Uri? referer}) async {
    final response = await _client
        .get(
          uri,
          headers: {
            'User-Agent': _userAgent,
            'Accept': 'text/html, application/xhtml+xml',
            if (referer != null) 'Referer': referer.toString(),
          },
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 404 || response.statusCode == 410) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'JKAnime respondió con el código ${response.statusCode}.',
        uri,
      );
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  bool _sameEpisode(Uri request, String canonical) {
    final uri = _webUri(request, canonical);
    if (uri == null || uri.host != request.host) return false;
    return uri.path.replaceAll(RegExp(r'/+$'), '') ==
        request.path.replaceAll(RegExp(r'/+$'), '');
  }

  static String _titleKey(String title) =>
      removeDiacritics(title.toLowerCase())
          .replaceFirst(RegExp(r'\s*\(\s*tv\s*\)\s*$'), '')
          .replaceAll('shippuuden', 'shippuden')
          .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  static Uri? _webUri(Uri base, String value) {
    final uri = Uri.tryParse(value.replaceAll('&amp;', '&').trim());
    if (uri == null) return null;
    final resolved = base.resolveUri(uri);
    if (resolved.scheme != 'https' ||
        resolved.host.isEmpty ||
        resolved.userInfo.isNotEmpty) {
      return null;
    }
    return resolved;
  }
}
