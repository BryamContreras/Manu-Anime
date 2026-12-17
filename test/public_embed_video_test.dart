import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/public_embed_video.dart';

void main() {
  test(
    'resolves the MP4Upload video element using the embed referer',
    () async {
      final embed = Uri.parse('https://www.mp4upload.com/embed-abc123.html');
      final episode = Uri.parse('https://jkanime.net/series/1/');
      const video = 'https://a6.mp4upload.com:183/d/path/video.mp4';
      final client = MockClient((request) async {
        expect(request.url, embed);
        expect(request.headers['referer'], episode.toString());
        return http.Response('<video src="$video"></video>', 200);
      });
      addTearDown(client.close);

      final result = await PublicEmbedVideo(client: client)
          .resolve(embed, referer: episode);

      expect(result.url, video);
      expect(result.headers['Referer'], embed.toString());
    },
  );

  test(
    'retains the YourUpload embed referer for the public video URL',
    () async {
      final embed = Uri.parse('https://www.yourupload.com/embed/abc123');
      const video = 'https://vidcache.net:8161/file.mp4';
      final client = MockClient(
        (_) async =>
            http.Response('<meta property="og:video" content="$video">', 200),
      );
      addTearDown(client.close);

      final result = await PublicEmbedVideo(client: client).resolve(embed);

      expect(result.url, video);
      expect(result.headers['Referer'], embed.toString());
    },
  );

  test('rejects third-party playback URLs on a supported embed', () async {
    final client = MockClient(
      (_) async => http.Response(
        '<video src="https://mp4upload.com.example.org/file.mp4"></video>',
        200,
      ),
    );
    addTearDown(client.close);

    await expectLater(
      PublicEmbedVideo(client: client)
          .resolve(Uri.parse('https://www.mp4upload.com/embed-abc123.html')),
      throwsA(isA<FormatException>()),
    );
  });

  test('does not follow an embed redirect to a different provider', () async {
    final requested = <Uri>[];
    final embed = Uri.parse('https://www.mp4upload.com/embed-abc123.html');
    final client = MockClient((request) async {
      requested.add(request.url);
      expect(request.followRedirects, isFalse);
      return http.Response(
        '',
        302,
        headers: {'location': 'https://www.yourupload.com/embed/other'},
      );
    });
    addTearDown(client.close);

    await expectLater(
      PublicEmbedVideo(client: client).resolve(embed),
      throwsA(isA<FormatException>()),
    );
    expect(requested, [embed]);
  });
}
