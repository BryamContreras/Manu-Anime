import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/episode_sources.dart';
import 'package:manu_anime/data/jk_anime_sources.dart';
import 'package:manu_anime/data/tio_anime_sources.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';

void main() {
  test(
    'uses a JKAnime alternate title to verify a decorated listing',
    () async {
      var alias = 'Serie';
      final client = MockClient((request) async {
        return switch (request.url.path) {
          '/buscar/Serie/' => http.Response('''
          <div class="anime__item">
            <div class="anime__item__text">
              <h5><a href="/serie/">Serie (Original)</a></h5>
            </div>
          </div>
          <div class="anime__item">
            <div class="anime__item__text">
              <h5><a href="/serie-2/">Serie 2</a></h5>
            </div>
          </div>
        ''', 200),
          '/serie/' => http.Response(
            '''
          <meta property="og:url" content="https://jkanime.net/serie/">
          <div class="alternativost"><div class="related_div">
            <b class="t">Ingles</b> $alias
            <b class="t">Japones</b> シリーズ
          </div></div>
        ''',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ),
          '/serie/1/' => http.Response(
            '''
          <meta property="og:url" content="https://jkanime.net/serie/1/">
          <select id="deflang">
            <option value="3">Español latino</option>
          </select>
          <div class="bg-servers">
            <a data-id="0" class="lg_3">Desu</a>
          </div>
          <script>video[0] = '<iframe src="https://jkanime.net/jkplayer/um?token=abc"></iframe>';</script>
        ''',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ),
          _ => throw StateError('Unexpected request to ${request.url}'),
        };
      });
      addTearDown(client.close);
      final found = await JkAnimeSources(client: client)
          .find(const Anime(id: 91, title: 'Serie'), 1);
      expect(found.single.server, 'Desu');
      expect(
        ServerLanguage.from(found.single.language),
        ServerLanguage.latinAmerican,
      );

      alias = 'Serie 2';
      final mismatch = await JkAnimeSources(client: client)
          .find(const Anime(id: 91, title: 'Serie'), 1);
      expect(mismatch, isEmpty);
    },
  );

  test(
    'keeps available sources if one provider fails and merges duplicates',
    () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        final uri = request.url;
        if (uri.host == 'monoschinos.st') {
          throw const HandshakeException('Provider unavailable');
        }
        if (uri.host == 'animeav1.com' || uri.host == 'tvanime.tv') {
          return http.Response('', 404);
        }
        return http.Response(
          switch ((uri.host, uri.path)) {
            ('jkanime.net', '/buscar/Serie/') => '<div class="anime__item"><h5><a href="/serie/">Serie</a></h5></div>',
            ('jkanime.net', '/serie/1/') =>
              '''
          <h1>Episodio 1 - Serie</h1>
          <select id="deflang"><option value="1">Sub. español</option></select>
          <div class="bg-servers"><a class="lg_1" data-id="0">MP4</a></div>
          <script>video[0] = '<iframe src="https://cdn.example/serie1.mp4"></iframe>';</script>
        ''',
            ('tioanime.com', '/directorio') =>
              '''
          <article class="anime"><a href="/anime/serie"><h3 class="title">Serie</h3></a></article>
        ''',
            ('tioanime.com', '/ver/serie-1') =>
              '''
          <meta name="title" content="Serie 1 Sub Español">
          <script>var videos = [["MP4", "https://cdn.example/serie1.mp4", 0, 0]];</script>
        ''',
            _ => throw StateError('Unexpected request to $uri'),
          },
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      final service = EpisodeSources(client: client);
      const anime = Anime(id: 10, title: 'Serie');
      final first = service.check(anime, 1);
      final second = service.check(anime, 1);
      final result = await first;
      expect(await second, same(result));
      expect(result.sources.single.url, 'https://cdn.example/serie1.mp4');
      expect(result.providers, {'JKAnime', 'TioAnime'});
      expect(result.unresponsiveProviders, {'MonosChinos'});

      final catalog = await service.checkCatalog(anime, 1);
      expect(catalog.hasCompatibleSource, isTrue);
      expect(catalog.providers, result.providers);
      expect(catalog.sources, isEmpty);
      final requestsAfterCatalogCheck = requests;
      expect(await service.checkCatalog(anime, 1), same(catalog));
      expect(requests, requestsAfterCatalogCheck);
      expect(await service.find(anime, 1), hasLength(1));
      expect(requests, greaterThan(requestsAfterCatalogCheck));
    },
  );

  test('rechecks catalog availability after an unconfirmed miss', () async {
    var providerAvailable = false;
    final client = MockClient((request) async {
      if (request.url.host == 'jkanime.net' && !providerAvailable) {
        throw http.ClientException('Temporary failure');
      }
      return http.Response('', 404);
    });
    addTearDown(client.close);
    final service = EpisodeSources(client: client);
    const anime = Anime(id: 10, title: 'Serie');

    final failed = await service.checkCatalog(anime, 1);
    expect(failed.hasCompatibleSource, isFalse);
    expect(failed.isConfirmed, isFalse);

    providerAvailable = true;
    final retried = await service.checkCatalog(anime, 1);
    expect(retried.hasCompatibleSource, isFalse);
    expect(retried.isConfirmed, isTrue);
    expect(await service.checkCatalog(anime, 1), same(retried));
  });

  test(
    'lists only internal candidates and resolves HLS and MP4Upload on demand',
    () async {
      final requested = <Uri>[];
      final backup = base64Encode(utf8.encode('https://embed.example/video'));
      final browserPath = base64Encode(
        utf8.encode('https://streamtape.com/e/stream/fake.mp4'),
      );
      final mp4Upload = base64Encode(
        utf8.encode('https://www.mp4upload.com/embed-video1.html'),
      );
      final client = MockClient((request) async {
        final uri = request.url;
        requested.add(uri);
        return http.Response(
          switch (uri.path) {
            '/buscar/Naruto/' =>
              '''
            <div class="anime__item"><h5><a href="/naruto-shippuden/">Naruto Shippuden</a></h5></div>
            <div class="anime__item"><h5><a href="/naruto/">Naruto</a></h5></div>
          ''',
            '/naruto/1/' =>
              '''
            <meta property="og:url" content="https://jkanime.net/naruto/1/">
            <select id="deflang"><option value="1">Sub. español</option></select>
            <div class="bg-servers"><a class="lg_1" data-id="0">Servidor HLS</a></div>
            <script>
              video[0] = '<iframe src="https://jkanime.net/jkplayer/um?e=public&amp;t=token"></iframe>';
              var servers = [
                {"server":"Respaldo","remote":"$backup","lang":1},
                {"server":"Streamtape","remote":"$browserPath","lang":1},
                {"server":"Mp4upload","remote":"$mp4Upload","lang":1}
              ];
            </script>
          ''',
            '/jkplayer/um' =>
              '''
            <script>const settings = {video:{url: 'https://cdn.example/test.m3u8?expires=42'}};</script>
          ''',
            '/embed-video1.html' => '<video src="https://a6.mp4upload.com:183/d/test/video.mp4"></video>',
            _ => throw StateError('Unexpected request to ${uri.path}'),
          },
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final sources = await JkAnimeSources(client: client)
          .find(const Anime(id: 11, title: 'Naruto'), 1);

      expect(requested.map((uri) => uri.path), [
        '/buscar/Naruto/',
        '/naruto/1/',
      ]);
      expect(sources.map((source) => source.server), [
        'Servidor HLS',
        'Mp4upload',
      ]);
      expect(sources.first.language, 'Sub. español');

      final video = await sources.first.resolve!();
      expect(video.url, 'https://cdn.example/test.m3u8?expires=42');
      expect(video.headers['Referer'], 'https://jkanime.net/');
      expect(requested.last.queryParameters['t'], 'token');
      final mp4 = await sources.last.resolve!();
      expect(mp4.url, 'https://a6.mp4upload.com:183/d/test/video.mp4');
      expect(
        mp4.headers['Referer'],
        'https://www.mp4upload.com/embed-video1.html',
      );
    },
  );

  test('declines a result for another season or episode', () async {
    final requested = <String>[];
    final client = MockClient((request) async {
      final path = Uri.decodeComponent(request.url.path);
      requested.add(path);
      return http.Response(switch (path) {
        '/buscar/Series/' =>
          '''
            <div class="anime__item"><h5><a href="/series-2/">Series 2</a></h5></div>
          ''',
        '/buscar/Series 2/' =>
          '''
            <div class="anime__item"><h5><a href="/series-2/">Series 2</a></h5></div>
          ''',
        '/series-2/2/' =>
          '''
            <meta property="og:url" content="https://jkanime.net/series-2/1/">
            <div class="bg-servers"><a class="lg_1" data-id="0">Otro episodio</a></div>
            <script>video[0] = '<iframe src="https://jkanime.net/jkplayer/test"></iframe>';</script>
          ''',
        _ => throw StateError('Unexpected request to $path'),
      }, 200);
    });
    addTearDown(client.close);
    final resolver = JkAnimeSources(client: client);

    expect(
      await resolver.find(const Anime(id: 1, title: 'Series'), 1),
      isEmpty,
    );
    expect(
      await resolver.find(const Anime(id: 2, title: 'Series 2'), 2),
      isEmpty,
    );
    expect(requested, ['/buscar/Series/', '/buscar/Series 2/', '/series-2/2/']);
  });

  test(
    'finds the exact season through a shorter JKAnime search query',
    () async {
      final paths = <String>[];
      final client = MockClient((request) async {
        final path = Uri.decodeComponent(request.url.path);
        paths.add(path);
        return http.Response(switch (path) {
          '/buscar/Example  Saga 3rd Season/' => '<div class="anime__item"><h5><a href="/example-ii/">Example II: Saga</a></h5></div>',
          '/buscar/Example III/' =>
            '''
          <div class="anime__item"><h5><a href="/example-ii/">Example II: Saga</a></h5></div>
          <div class="anime__item"><h5><a href="/example-iii/">Example III: Saga</a></h5></div>
          ''',
          '/example-iii/1/' =>
            '''
          <meta property="og:url" content="https://jkanime.net/example-iii/1/">
          <div class="bg-servers"><a data-id="0">HLS</a></div>
          <script>video[0] = '<iframe src="https://jkanime.net/jkplayer/tengu"></iframe>';</script>
          ''',
          _ => throw StateError('Unexpected request to $path'),
        }, 200);
      });
      addTearDown(client.close);

      final sources = await JkAnimeSources(client: client).find(
        const Anime(
          id: 17,
          title: 'Example: Saga 3rd Season',
          alternateTitles: ['Example III: Saga'],
        ),
        1,
      );

      expect(sources.single.server, 'HLS');
      expect(paths, [
        '/buscar/Example  Saga 3rd Season/',
        '/buscar/Example III/',
        '/example-iii/1/',
      ]);
    },
  );

  test(
    'TioAnime filters pages and retains direct or supported embeds',
    () async {
      final client = MockClient((request) async {
        return http.Response(
          switch (request.url.path) {
            '/directorio' =>
              '''
            <article class="anime"><a href="/anime/serie">
              <h3 class="title">Serie</h3>
            </a></article>
          ''',
            '/ver/serie-1' =>
              '''
            <meta name="title" content="Serie 1 Sub Español">
            <script>
              var videos = [
                ["Mega", "https://mega.nz/embed/opaque", 0, 0],
                ["YourUpload", "https://www.yourupload.com/embed/abc12", 0, 0],
                ["MP4", "https://cdn.example/video.mp4", 0, 0],
                ["Confirmación requerida", "https://cdn.example/confirm.mp4", 0, 1]
              ];
            </script>
          ''',
            _ => throw StateError('Unexpected request to ${request.url.path}'),
          },
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final sources = await TioAnimeSources(client: client)
          .find(const Anime(id: 10, title: 'Serie'), 1);

      expect(sources.map((source) => source.server), ['YourUpload', 'MP4']);
      expect(
        sources.map((source) => source.language),
        everyElement('Sub-Español'),
      );
      expect(sources.first.resolve, isNotNull);
      expect(sources.last.resolve, isNull);
      expect(
        sources.last.headers['Referer'],
        'https://tioanime.com/ver/serie-1',
      );
    },
  );

  test(
    'reuses a verified TioAnime season and rejects a mismatched episode',
    () async {
      var searches = 0;
      final client = MockClient((request) async {
        return http.Response(switch (request.url.path) {
          '/directorio' => (() {
            searches++;
            return '''
            <article class="anime"><a href="/anime/eiyuu">
              <h3 class="title">Eiyuu</h3>
            </a></article>
            <article class="anime"><a href="/anime/eiyuu-2nd-season">
              <h3 class="title">Eiyuu 2nd Season</h3>
            </a></article>
          ''';
          })(),
          '/ver/eiyuu-2nd-season-1' || '/ver/eiyuu-2nd-season-2' =>
            '''
          <h1 class="anime-title">Eiyuu 2nd Season 1</h1>
          <script>var videos = [["MP4", "https://cdn.example/video.mp4"]];</script>
        ''',
          _ => throw StateError('Unexpected request to ${request.url}'),
        }, 200);
      });
      addTearDown(client.close);
      final provider = TioAnimeSources(client: client);
      const anime = Anime(
        id: 5,
        title: 'Hero Season 2',
        subtitle: 'Eiyuu 2',
        format: AnimeFormat.tv,
      );
      expect(await provider.find(anime, 1), hasLength(1));
      expect(await provider.find(anime, 2), isEmpty);
      expect(searches, 1);
    },
  );
}
