import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';

class PublicEmbedVideo {
  PublicEmbedVideo({required this._client});

  static final _mp4Embed = RegExp(r'^/embed-[a-zA-Z0-9]+\.html$');
  static final _jwFile = RegExp(
    r'''(?:^|[\s,{])(?:file|"file"|'file')\s*:\s*(["'])([^"'\r\n]+)\1''',
  );

  final http.Client _client;

  static bool supports(Uri uri) =>
      _isHttps(uri) &&
      ((_isHost(uri, 'mp4upload.com') && _mp4Embed.hasMatch(uri.path)) ||
          (_isHost(uri, 'yourupload.com') && uri.path.startsWith('/embed/')));

  Future<ResolvedEpisodeVideo> resolve(Uri embed, {Uri? referer}) async {
    if (!supports(embed)) {
      throw const FormatException('La página de video no es compatible.');
    }

    final mp4Upload = _isHost(embed, 'mp4upload.com');
    final provider = mp4Upload ? 'mp4upload.com' : 'yourupload.com';
    final (page, body) = await _getEmbed(embed, provider, referer);
    final document = html.parse(body);
    final candidates = [
      for (final tag in document.querySelectorAll(
        'video[src], video source[src]',
      ))
        ?tag.attributes['src'],
      if (!mp4Upload) ...[
        for (final tag in document.querySelectorAll(
          'meta[property="og:video:secure_url"], '
          'meta[property="og:video:url"], meta[property="og:video"]',
        ))
          ?tag.attributes['content'],
        for (final script in document.querySelectorAll('script:not([src])'))
          for (final match in _jwFile.allMatches(script.text)) match.group(2)!,
      ],
    ];
    for (final candidate in candidates) {
      final link = Uri.tryParse(candidate.trim().replaceAll(r'\/', '/'));
      if (link == null) continue;
      final url = page.resolveUri(link);
      final allowedHost =
          _isHost(url, provider) ||
          (!mp4Upload && _isHost(url, 'vidcache.net'));
      final path = url.path.toLowerCase();
      if (_isHttps(url) &&
          allowedHost &&
          const ['.mp4', '.m3u8', '.webm'].any(path.endsWith)) {
        return ResolvedEpisodeVideo(
          url: url.toString(),
          headers: {'Referer': page.toString()},
        );
      }
    }
    throw const FormatException('La página no publicó un video directo.');
  }

  Future<(Uri, String)> _getEmbed(
    Uri embed,
    String provider,
    Uri? referer,
  ) async {
    var page = embed;
    for (var redirects = 0; redirects <= 2; redirects++) {
      final request = http.Request('GET', page)
        ..followRedirects = false
        ..headers['Accept'] = 'text/html';
      if (referer != null) request.headers['Referer'] = referer.toString();
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final bytes = await response.stream.toBytes().timeout(
          const Duration(seconds: 8),
        );
        return (page, utf8.decode(bytes, allowMalformed: true));
      }
      await response.stream.listen(null).cancel();
      final location = response.headers['location'];
      if (response.statusCode < 300 ||
          response.statusCode >= 400 ||
          location == null) {
        break;
      }
      final redirected = page.resolve(location);
      if (!supports(redirected) || !_isHost(redirected, provider)) break;
      page = redirected;
    }
    throw const FormatException('La página de video no está disponible.');
  }

  static bool _isHttps(Uri uri) =>
      uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty;

  static bool _isHost(Uri uri, String domain) =>
      uri.host == domain || uri.host.endsWith('.$domain');
}
