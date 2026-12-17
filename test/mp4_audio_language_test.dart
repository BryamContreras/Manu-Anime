import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/mp4_audio_language.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';

void main() {
  test('reads the Spanish audio tag across small byte ranges', () async {
    final movie = _movie('spa');
    final requested = <int>[];
    final client = _rangeClient(movie, requested);
    addTearDown(client.close);

    final result = await Mp4AudioLanguage(client).read(_video);

    expect(result, ServerLanguage.spanish);
    expect(requested, hasLength(2));
    expect(requested.first, 0);
    expect(requested.last, greaterThan(24 * 1024));
  });

  test('keeps a dub label when only the subtitles declare Spanish', () async {
    final client = _rangeClient(_movie('und'), []);
    addTearDown(client.close);

    final language = await Mp4AudioLanguage(client).label('DUB', _video);

    expect(language, 'DUB');
  });
}

const _video = ResolvedEpisodeVideo(
  url: 'https://video.example/episode.mp4',
  headers: {'Referer': 'https://video.example/embed'},
);

MockClient _rangeClient(List<int> movie, List<int> requested) =>
    MockClient((request) async {
      final range = request.headers['Range']!.substring(6).split('-');
      final start = int.parse(range.first);
      final end = min(int.parse(range.last), movie.length - 1);
      requested.add(start);
      expect(end - start + 1, lessThanOrEqualTo(8192));
      expect(request.headers['Referer'], _video.headers['Referer']);
      return http.Response.bytes(
        movie.sublist(start, end + 1),
        206,
        headers: {'content-range': 'bytes $start-$end/${movie.length}'},
      );
    });

List<int> _movie(String audioLanguage) => [
  ..._box('ftyp', 'isom'.codeUnits),
  ..._box('moov', [
    ..._track('vide', 'und', extra: _box('free', List.filled(24 * 1024, 0))),
    ..._track('text', 'spa'),
    ..._track('soun', audioLanguage),
  ]),
];

List<int> _track(String kind, String language, {List<int> extra = const []}) {
  final packed = language.codeUnits.fold(
    0,
    (value, letter) => (value << 5) | (letter - 96),
  );
  return _box('trak', [
    ..._box('mdia', [
      ..._box('mdhd', [...List.filled(20, 0), packed >> 8, packed & 255]),
      ..._box('hdlr', [...List.filled(8, 0), ...kind.codeUnits]),
      ...extra,
    ]),
  ]);
}

List<int> _box(String type, List<int> content) {
  final header = ByteData(4)..setUint32(0, content.length + 8);
  return [...header.buffer.asUint8List(), ...type.codeUnits, ...content];
}
