import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/monoschinos_sources.dart';

void main() {
  test('keeps the native source and refreshes its temporary media URL', () async {
    const episode = '/ver/one-piece-episodio-1180';
    const mp4Upload = 'https://www.mp4upload.com/embed-one.html';
    final requested = <Uri>[];
    var attempts = 0;
    final client = MockClient((request) async {
      final uri = request.url;
      requested.add(uri);
      return _html(switch (uri.path) {
        episode => _episode(
          episode,
          'One piece Episodio 1180 Sub Español - MonosChinos',
          '${_button('VOE', 'https://voe.sx/e/test')}'
              '${_button('mp4upload', mp4Upload)}'
              '${_button('Duplicado', mp4Upload)}'
              '${_button('Copia eliminada', 'https://www.mp4upload.com/embed-missing.html')}',
        ),
        '/embed-one.html' =>
          '<video src="https://a4.mp4upload.com/d/token${++attempts}/video.mp4"></video>',
        '/embed-missing.html' => '<p>File deleted</p>',
        _ => throw StateError('Unexpected request to $uri'),
      });
    });
    addTearDown(client.close);

    final sources = await MonosChinosSources(client: client)
        .find(const Anime(id: 12, title: 'One Piece'), 1180);

    final source = sources.single;
    expect(source.id, 'monos:$episode:www.mp4upload.com/embed-one.html');
    expect(source.url, mp4Upload);
    expect(source.server, 'mp4upload');
    expect(source.provider, 'MonosChinos');
    expect(source.language, 'Sub-Español');
    expect(requested.map((uri) => uri.path), [
      episode,
      '/embed-one.html',
      '/embed-missing.html',
    ]);

    final first = await source.resolve!();
    expect(first.url, 'https://a4.mp4upload.com/d/token1/video.mp4');
    expect(first.headers['Referer'], mp4Upload);
    expect(attempts, 1);
    final refreshed = await source.resolve!();
    expect(refreshed.url, 'https://a4.mp4upload.com/d/token2/video.mp4');
    expect(refreshed.headers['Referer'], mp4Upload);
  });

  test(
    'uses an exact search result and declines mismatched episodes',
    () async {
      const page = '/ver/serie-oficial-episodio-1';
      const media = 'https://media.example/real.mp4';
      final requested = <Uri>[];
      final client = MockClient((request) async {
        final uri = request.url;
        requested.add(uri);
        return switch (uri.path) {
          '/ver/k-on-episodio-1' => _html(
            _episode(
              uri.path,
              'K-On!! Episodio 1 Sub Español',
              _button('CDN', 'https://media.example/other-season.mp4'),
            ),
          ),
          '/buscar' => _html('''
          <article><a class="card-wrap" href="/anime/serie-2-sub-espanol">
            <img alt="K-On!!"></a></article>
          <article><a class="card-wrap" href="/anime/serie-oficial-sub-espanol">
            <img alt="K-On!"></a></article>
          '''),
          page => _html(
            _episode(
              page,
              'K-On! Episodio 1 Español Latino',
              _button('CDN', media),
            ),
          ),
          '/ver/serie-oficial-episodio-2' => _html(
            _episode(
              uri.path,
              'K-On! Episodio 3 Sub Español',
              _button('CDN', media),
            ),
          ),
          _ => throw StateError('Unexpected request to $uri'),
        };
      });
      addTearDown(client.close);
      final provider = MonosChinosSources(client: client);
      const anime = Anime(id: 1, title: 'K-On!');

      final sources = await provider.find(anime, 1);

      expect(sources.single.language, 'Español Latino');
      expect(sources.single.url, media);
      expect(sources.single.headers['Referer'], 'https://monoschinos.st$page');
      expect(await provider.find(anime, 2), isEmpty);
      expect(requested.map((uri) => uri.path), [
        '/ver/k-on-episodio-1',
        '/buscar',
        page,
        '/ver/serie-oficial-episodio-2',
      ]);
      expect(requested[1].queryParameters['q'], anime.title);
    },
  );
}

http.Response _html(String body) => http.Response(
  body,
  200,
  headers: {'content-type': 'text/html; charset=utf-8'},
);

String _episode(String path, String title, String players) =>
    '''
  <link rel="canonical" href="https://monoschinos.st$path">
  <meta property="og:title" content="$title">
  $players
  ''';

String _button(String name, String url) =>
    '<button data-player="${base64Encode(utf8.encode(url))}">$name</button>';
