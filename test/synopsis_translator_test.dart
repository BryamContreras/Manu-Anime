import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/data/synopsis_translator.dart';

void main() {
  test(
    'translates within segment limits and caches original paragraphs',
    () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        expect(request.url.host, 'api.mymemory.translated.net');
        expect(request.url.queryParameters['langpair'], 'en|es');
        final segment = request.url.queryParameters['q']!;
        expect(utf8.encode(segment).length, lessThanOrEqualTo(500));
        requests.add(segment);
        return http.Response(
          jsonEncode({
            'responseStatus': 200,
            'responseData': {'translatedText': 'Traducido &amp; listo'},
          }),
          200,
        );
      });
      addTearDown(client.close);
      final translator = SynopsisTranslator(client: client);
      final paragraph = List.filled(160, 'naïve').join(' ');
      final original = '$paragraph\n\nA final sentence.';

      final result = await translator.translate(original);

      expect(requests.sublist(0, requests.length - 1).join(' '), paragraph);
      expect(requests.last, 'A final sentence.');
      expect(result, contains('Traducido & listo\n\nTraducido & listo'));
      final count = requests.length;
      expect(await translator.translate(original), result);
      expect(requests, hasLength(count));
    },
  );

  test(
    'quota and network failures leave the original available for retry',
    () async {
      var count = 0;
      final client = MockClient((_) async {
        count++;
        if (count == 1) return http.Response('Rate limit', 429);
        return http.Response(
          '{"responseStatus":200,"responseData":{"translatedText":"Una historia."}}',
          200,
        );
      });
      addTearDown(client.close);
      final translator = SynopsisTranslator(client: client);

      await expectLater(
        translator.translate('A story.'),
        throwsA(isA<SynopsisTranslationException>()),
      );
      expect(await translator.translate('A story.'), 'Una historia.');
    },
  );

  test('prefers to end a segment at a sentence boundary', () async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.url.queryParameters['q']!);
      return http.Response(
        '{"responseStatus":200,"responseData":{"translatedText":"Texto traducido."}}',
        200,
      );
    });
    addTearDown(client.close);
    final translator = SynopsisTranslator(client: client);
    final sentence = '${List.filled(25, 'A longer sentence').join(' ')}.';

    await translator.translate('$sentence $sentence');

    expect(requests, [sentence, sentence]);
  });
}
