import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/tv_anime_sources.dart';

void main() {
  test(
    'matches a series and validates the embeds before listing them',
    () async {
      final visited = <Uri>[];
      const episode = 'https://tvanime.tv/anime/serie-tv/episodio/episodio-1';
      final client = MockClient((request) async {
        visited.add(request.url);
        return switch (request.url.path) {
          '/anime/serie/episodio/episodio-1' => http.Response('', 404),
          '/directorio' => http.Response('''
          <h2 class="anime-card-title"><a href="/anime/serie-2">Serie 2</a></h2>
          <h2 class="anime-card-title"><a href="/anime/serie-tv">Serie</a></h2>
        ''', 200),
          '/anime/serie-tv/episodio/episodio-1' => http.Response('''
          <link rel="canonical" href="$episode">
          <meta property="og:title" content="Serie - Episodio 1">
          <button data-server-url="https://www.yourupload.com/embed/video1"
                  data-server-name="YourUpload" data-server-language="DUB"></button>
          <button data-server-url="https://www.yourupload.com/embed/video1"
                  data-server-name="YourUpload" data-server-language="DUB"></button>
          <button data-server-url="https://www.mp4upload.com/embed-dead.html"
                  data-server-name="MP4Upload" data-server-language="SUB"></button>
          <button data-server-url="https://files.example/video.m3u8?token=abc"
                  data-server-name="Video" data-server-language="SUB"></button>
          <button data-server-url="https://files.example/audio-latam.m3u8"
                  data-server-name="Video latino" data-server-language="es-419"></button>
          <button data-server-url="https://player.example/play/token"
                  data-server-name="HLS" data-server-language="SUB"></button>
        ''', 200),
          '/embed/video1' => http.Response('''
          <meta property="og:video" content="https://vidcache.net/video.mp4">
        ''', 200),
          '/video.mp4' => http.Response('', 416),
          '/embed-dead.html' => http.Response(
            '<title>Video removed</title>',
            200,
          ),
          _ => throw StateError('Unexpected request to ${request.url}'),
        };
      });
      addTearDown(client.close);
      final sources = await TvAnimeSources(client: client)
          .find(const Anime(id: 18, title: 'Serie'), 1);
      expect(sources.map((source) => source.provider), everyElement('TVAnime'));
      expect(sources.map((source) => source.server), [
        'YourUpload',
        'Video',
        'Video latino',
      ]);
      expect(sources.first.language, 'Doblaje (variante sin confirmar)');
      expect(sources[1].language, 'Sub-Español');
      expect(sources.last.language, 'Español Latino');
      expect(sources.last.headers['Referer'], episode);
      expect(visited.where((uri) => uri.path == '/embed/video1'), hasLength(1));
      final video = await sources.first.resolve!();
      expect(video.url, 'https://vidcache.net/video.mp4');
    },
  );

  test(
    'ignores servers from the wrong episode despite a matching URL',
    () async {
      final client = MockClient((request) async {
        if (request.url.path == '/directorio') return http.Response('', 200);
        expect(request.url.path, '/anime/serie/episodio/episodio-1');
        return http.Response('''
        <link rel="canonical" href="${request.url}">
        <meta property="og:title" content="Serie - Episodio 2">
        <button data-server-url="https://files.example/episode2.mp4"
                data-server-name="Video" data-server-language="SUB"></button>
      ''', 200);
      });
      addTearDown(client.close);
      expect(
        await TvAnimeSources(client: client)
            .find(const Anime(id: 18, title: 'Serie'), 1),
        isEmpty,
      );
    },
  );

  test(
    'uses the verified MAL mapping and rejects a conflicting season',
    () async {
      final client = MockClient((request) async {
        if (request.url.path == '/directorio') return http.Response('', 200);
        final slug = request.url.pathSegments[1];
        final (title, id) = switch (slug) {
          'serie' => ('Serie', 380),
          'serie-iii' => ('Serie, tercera temporada', 381),
          _ => throw StateError('Unexpected request to ${request.url}'),
        };
        return http.Response('''
        <link rel="canonical" href="${request.url}">
        <meta property="og:title" content="$title - Episodio 1">
        <div class="anime-detail-item"><strong>$id</strong><small>MAL ID</small></div>
        <button data-server-url="https://files.example/$slug.mp4"
                data-server-name="Video" data-server-language="LATINO"></button>
      ''', 200);
      });
      addTearDown(client.close);
      final source = await TvAnimeSources(client: client).find(
        const Anime(
          id: 18,
          title: 'Serie',
          malId: 381,
          alternateTitles: ['Serie III'],
        ),
        1,
      );
      expect(source.single.url, 'https://files.example/serie-iii.mp4');
      expect(source.single.language, 'Español Latino');
    },
  );
}
