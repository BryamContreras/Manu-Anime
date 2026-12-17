import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

class SynopsisTranslationException implements Exception {
  const SynopsisTranslationException(this.message);

  final String message;
}

class SynopsisTranslator {
  SynopsisTranslator({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static const _segmentBytes = 500;
  static const _cacheSize = 32;
  static final _paragraphBreak = RegExp(r'\r?\n\s*\r?\n');
  static final _whitespace = RegExp(r'\s');
  static final _sentencePunctuation = RegExp(r'[.!?…]');

  final http.Client _client;
  final bool _ownsClient;
  final _cache = <String, String>{};
  final _pending = <String, Future<String>>{};

  Future<String> translate(String synopsis) async {
    final original = synopsis.trim();
    if (original.isEmpty) return original;
    final cached = _cache.remove(original);
    if (cached != null) {
      _cache[original] = cached;
      return cached;
    }
    return _pending.putIfAbsent(original, () async {
      try {
        final paragraphs = <String>[];
        for (final paragraph in original.split(_paragraphBreak)) {
          final translated = <String>[];
          for (final segment in _segments(paragraph.trim())) {
            translated.add(await _translateSegment(segment));
          }
          if (translated.isNotEmpty) paragraphs.add(translated.join(' '));
        }
        final result = paragraphs.join('\n\n');
        _cache[original] = result;
        if (_cache.length > _cacheSize) _cache.remove(_cache.keys.first);
        return result;
      } finally {
        _pending.remove(original);
      }
    });
  }

  Iterable<String> _segments(String paragraph) sync* {
    var start = 0;
    while (start < paragraph.length) {
      var end = start;
      var wordEnd = start;
      var sentenceEnd = start;
      var afterSentence = false;
      var bytes = 0;
      for (final rune in paragraph.substring(start).runes) {
        final character = String.fromCharCode(rune);
        bytes += utf8.encode(character).length;
        if (bytes > _segmentBytes) break;
        end += character.length;
        if (_whitespace.hasMatch(character)) {
          wordEnd = end;
          if (afterSentence) sentenceEnd = end;
        } else {
          afterSentence = _sentencePunctuation.hasMatch(character);
        }
      }
      if (end < paragraph.length) {
        if (sentenceEnd > start) {
          end = sentenceEnd;
        } else if (wordEnd > start) {
          end = wordEnd;
        }
      }
      final segment = paragraph.substring(start, end).trim();
      if (segment.isNotEmpty) yield segment;
      start = end;
    }
  }

  Future<String> _translateSegment(String segment) async {
    const unavailable = SynopsisTranslationException(
      'No se pudo traducir la sinopsis. Inténtalo de nuevo.',
    );
    const limit = SynopsisTranslationException(
      'Se alcanzó el límite de traducciones. Puedes intentarlo mañana.',
    );
    final uri = Uri.https('api.mymemory.translated.net', '/get', {
      'q': segment,
      'langpair': 'en|es',
    });
    try {
      final response = await _client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 429) throw limit;
      final document = jsonDecode(utf8.decode(response.bodyBytes));
      if (document case {'quotaFinished': true}) throw limit;
      if (document
          case {
            'responseStatus': 200 || '200',
            'responseData': {'translatedText': final String translated},
          }
          when response.statusCode == 200) {
        final text = html.parseFragment(translated).text?.trim();
        if (text != null && text.isNotEmpty) return text;
      }
      throw unavailable;
    } on TimeoutException {
      throw unavailable;
    } on http.ClientException {
      throw unavailable;
    } on IOException {
      throw unavailable;
    } on FormatException {
      throw unavailable;
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
