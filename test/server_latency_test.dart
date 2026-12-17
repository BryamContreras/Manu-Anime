import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';
import 'package:manu_anime/features/player/server_latency.dart';

void main() {
  test(
    'times each URL once and records unsuccessful responses separately',
    () async {
      final requests = <(String, String, String?)>[];
      final client = MockClient((request) async {
        final host = request.url.host;
        final range = request.headers['range'];
        requests.add((host, request.method, range));
        if (host == 'tls.example') throw const HandshakeException();
        return http.Response('', switch ((host, request.method)) {
          ('fast.example', _) => 200,
          ('range.example', 'HEAD') => 405,
          ('range.example', 'GET') => 206,
          _ => 503,
        });
      });
      addTearDown(client.close);

      final times = await measureServerLatency(client, const [
        EpisodeVideoSource(
          id: 'fast',
          server: 'Fast',
          url: 'https://fast.example/',
        ),
        EpisodeVideoSource(
          id: 'copy',
          server: 'Copy',
          url: 'https://fast.example/',
        ),
        EpisodeVideoSource(
          id: 'range',
          server: 'Range',
          url: 'https://range.example/',
        ),
        EpisodeVideoSource(
          id: 'offline',
          server: 'Offline',
          url: 'https://offline.example/',
        ),
        EpisodeVideoSource(
          id: 'tls',
          server: 'TLS failure',
          url: 'https://tls.example/',
        ),
      ]);

      expect(
        times.milliseconds.keys,
        unorderedEquals(['fast', 'copy', 'range']),
      );
      expect(times.milliseconds['fast'], times.milliseconds['copy']);
      expect(times.milliseconds['range'], greaterThan(0));
      expect(times.unresponsiveIds, {'offline', 'tls'});
      expect(
        requests,
        unorderedEquals([
          ('fast.example', 'HEAD', null),
          ('range.example', 'HEAD', null),
          ('range.example', 'GET', 'bytes=0-0'),
          ('offline.example', 'HEAD', null),
          ('tls.example', 'HEAD', null),
        ]),
      );
    },
  );
}
