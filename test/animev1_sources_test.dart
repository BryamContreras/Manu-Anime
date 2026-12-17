import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/animev1_sources.dart';
import 'package:manu_anime/data/catalog.dart';

void main() {
  test(
    'keeps only native playable AnimeAV1 sources and preserves language',
    () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        final uri = request.url;
        requests.add('$uri');
        if (uri.host == 'www.mp4upload.com') {
          expect(
            request.headers['Referer'],
            'https://animeav1.com/media/serie/2',
          );
        }
        return switch (uri.path) {
          '/media/serie/2' => http.Response(
            _episodeHtml('Serie', 'serie', 2, '''
            {DUB:[{server:"Directo",url:"https://cdn.example/dub.m3u8"}],
            SUB:[{server:"HLS",url:"https://player.example/play/opaque"},
              {server:"MP4Upload",url:"https://www.mp4upload.com/embed-active.html"},
              {server:"Repetido",url:"https://www.mp4upload.com/embed-active.html"},
              {server:"Caducado",url:"https://www.mp4upload.com/embed-deleted.html"},
              {server:"Engaño",url:"https://cdn.example/embed/fake.mp4"}]}
          '''),
            200,
          ),
          '/embed-active.html' => http.Response(
            '<video src="https://a4.mp4upload.com:183/d/active/video.mp4"></video>',
            200,
          ),
          '/embed-deleted.html' => http.Response('Archivo borrado', 200),
          _ => throw StateError('Unexpected request to $uri'),
        };
      });
      addTearDown(client.close);

      final sources = await AnimeV1Sources(client: client)
          .find(const Anime(id: 8, title: 'Serie'), 2);

      expect(sources.map((source) => source.server), ['Directo', 'MP4Upload']);
      expect(
        sources.map((source) => source.provider),
        everyElement('AnimeAV1'),
      );
      expect(sources.first.language, 'Doblaje (variante sin confirmar)');
      expect(
        sources.first.headers['Referer'],
        'https://animeav1.com/media/serie/2',
      );
      expect(sources.last.language, 'Sub-Español');
      final video = await sources.last.resolve!();
      expect(video.url, 'https://a4.mp4upload.com:183/d/active/video.mp4');
      expect(
        video.headers['Referer'],
        'https://www.mp4upload.com/embed-active.html',
      );
      expect(requests, [
        'https://animeav1.com/media/serie/2',
        'https://www.mp4upload.com/embed-active.html',
        'https://www.mp4upload.com/embed-deleted.html',
      ]);
    },
  );

  test('matches an alternate title and reuses the verified slug', () async {
    final requestedPaths = <String>[];
    final client = MockClient((request) async {
      final uri = request.url;
      requestedPaths.add(uri.path);
      return switch (uri.path) {
        '/media/serie/2' => http.Response('', 404),
        '/catalogo' => http.Response('''
          <article><h3>Serie 2</h3><a href="/media/otra-temporada">Abrir</a></article>
          <article><h3>Series</h3><a href="https://animeav1.com.example/media/serie">Abrir</a></article>
          <article><h3>Serie</h3><a href="/media/slug-distinto">Abrir</a></article>
        ''', 200),
        '/media/slug-distinto/2' => http.Response(
          _episodeHtml('Serie', 'slug-distinto', 2, _directSources),
          200,
        ),
        '/media/slug-distinto/3' => http.Response(
          _episodeHtml('Serie', 'slug-distinto', 3, _directSources),
          200,
        ),
        _ => throw StateError('Unexpected request to $uri'),
      };
    });
    addTearDown(client.close);
    final provider = AnimeV1Sources(client: client);
    const anime = Anime(id: 8, title: 'Series', subtitle: 'Serie');

    expect(await provider.find(anime, 2), hasLength(1));
    expect(await provider.find(anime, 3), hasLength(1));
    expect(requestedPaths, [
      '/media/serie/2',
      '/catalogo',
      '/catalogo',
      '/media/slug-distinto/2',
      '/media/slug-distinto/3',
    ]);
  });

  test(
    'ignores the wrong episode or a different title with a similar slug',
    () async {
      final client = MockClient((request) async {
        return http.Response(switch (request.url.path) {
          '/media/serie/2' => _episodeHtml('Serie', 'serie', 1, _directSources),
          '/media/serie/3' => _episodeHtml(
            'Serie 2',
            'serie',
            3,
            _directSources,
          ),
          '/catalogo' => '',
          _ => throw StateError('Unexpected request to ${request.url}'),
        }, 200);
      });
      addTearDown(client.close);
      final provider = AnimeV1Sources(client: client);
      const anime = Anime(id: 8, title: 'Serie');

      expect(await provider.find(anime, 2), isEmpty);
      expect(await provider.find(anime, 3), isEmpty);
    },
  );

  test('uses the exact MyAnimeList ID to match another season title', () async {
    final requestedPaths = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      requestedPaths.add(path);
      return switch (path) {
        '/media/series-season-3/2' => http.Response('', 404),
        '/catalogo' => http.Response('''
          <article><h3>Series</h3><a href="/media/series">Abrir</a></article>
          <article><h3>Series III</h3><a href="/media/series-iii">Abrir</a></article>
          <article><h3>Series III Part 2</h3><a href="/media/series-iii-part-2">Abrir</a></article>
        ''', 200),
        '/media/series/2' => http.Response(
          _episodeHtml('Series', 'series', 2, _directSources, malId: 10),
          200,
        ),
        '/media/series-iii/2' => http.Response(
          _episodeHtml(
            'Series III',
            'series-iii',
            2,
            _directSources,
            malId: 30,
          ),
          200,
        ),
        '/media/series-iii-part-2/2' => http.Response(
          _episodeHtml(
            'Series III Part 2',
            'series-iii-part-2',
            2,
            _directSources,
            malId: 31,
          ),
          200,
        ),
        _ => throw StateError('Unexpected request to ${request.url}'),
      };
    });
    addTearDown(client.close);

    final sources = await AnimeV1Sources(client: client)
        .find(const Anime(id: 8, title: 'Series Season 3', malId: 30), 2);

    expect(sources.single.id, startsWith('av1:/media/series-iii/2:'));
    expect(requestedPaths, contains('/media/series/2'));
    expect(requestedPaths, contains('/media/series-iii-part-2/2'));
  });

  test('rejects a conflicting mapping even when the title matches', () async {
    final client = MockClient((request) async {
      return http.Response(switch (request.url.path) {
        '/media/series-season-3/2' => _episodeHtml(
          'Series Season 3',
          'series-season-3',
          2,
          _directSources,
          malId: 31,
        ),
        '/catalogo' => '',
        _ => throw StateError('Unexpected request to ${request.url}'),
      }, 200);
    });
    addTearDown(client.close);

    final sources = await AnimeV1Sources(client: client)
        .find(const Anime(id: 8, title: 'Series Season 3', malId: 30), 2);

    expect(sources, isEmpty);
  });
}

const _directSources =
    '{SUB:[{server:"MP4",url:"https://cdn.example/serie.mp4"}]}';

String _episodeHtml(
  String title,
  String slug,
  int number,
  String embeds, {
  int? malId,
}) =>
    '''
  <div><div><a href="/media/$slug">$title</a></div><h1>Episodio $number</h1></div>
  <script>
    __sveltekit_app = {base: ""};
    const node = {data:{media:{id:1,genres:[{malId:7}],slug:"$slug",malId:$malId},
      embeds:$embeds, downloads:{}}};
  </script>
''';
