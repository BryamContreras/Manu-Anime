import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../features/player/episode_video_source.dart';

class Mp4AudioLanguage {
  const Mp4AudioLanguage(this._client);

  static const _timeout = Duration(milliseconds: 2300);

  final http.Client _client;

  Future<String?> label(String? original, ResolvedEpisodeVideo video) async {
    if (ServerLanguage.from(original) != ServerLanguage.dubbed) return original;
    return (await read(video))?.label ?? original;
  }

  Future<ServerLanguage?> read(ResolvedEpisodeVideo video) async {
    final uri = Uri.tryParse(video.url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !uri.path.toLowerCase().endsWith('.mp4')) {
      return null;
    }
    final reader = _Mp4Reader(_client, uri, video.headers);
    try {
      return await _readTracks(reader).timeout(_timeout);
    } on http.ClientException {
      return null;
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    } on FormatException {
      return null;
    } finally {
      reader.close();
    }
  }

  Future<ServerLanguage?> _readTracks(_Mp4Reader reader) async {
    final header = await reader.bytes(0, 8);
    if (header == null || header.getUint32(4) != 0x66747970) return null;
    final movie = await reader.find('moov', 0, reader.length!);
    if (movie == null) return null;

    final languages = <ServerLanguage>{};
    await for (final track in reader.boxes(movie.content, movie.end)) {
      if (track.type != 'trak') continue;
      final media = await reader.find('mdia', track.content, track.end);
      if (media == null) continue;
      final handler = await reader.find('hdlr', media.content, media.end);
      if (handler == null || handler.end - handler.content < 12) continue;
      final type = await reader.bytes(handler.content + 8, 4);
      if (type?.getUint32(0) != 0x736f756e) continue;
      final language = await _trackLanguage(reader, media);
      final classification = ServerLanguage.from(language);
      if (!const {
        ServerLanguage.spanish,
        ServerLanguage.latinAmerican,
        ServerLanguage.castilian,
      }.contains(classification)) {
        return null;
      }
      languages.add(classification);
    }

    if (languages.isEmpty || reader.incomplete) return null;
    return languages.length == 1 ? languages.single : ServerLanguage.spanish;
  }

  Future<String?> _trackLanguage(_Mp4Reader reader, _Mp4Box media) async {
    final extended = await reader.find('elng', media.content, media.end);
    if (extended != null &&
        extended.end - extended.content > 4 &&
        extended.end - extended.content <= 36) {
      final tag = await reader.bytes(
        extended.content + 4,
        extended.end - extended.content - 4,
      );
      if (tag != null) {
        return String.fromCharCodes(
          tag.buffer
              .asUint8List(tag.offsetInBytes, tag.lengthInBytes)
              .takeWhile((value) => value != 0),
        );
      }
    }

    final header = await reader.find('mdhd', media.content, media.end);
    if (header == null || header.end - header.content < 22) return null;
    final version = await reader.bytes(header.content, 1);
    final offset = switch (version?.getUint8(0)) {
      0 => 20,
      1 => 32,
      _ => null,
    };
    if (offset == null || header.end - header.content < offset + 2) return null;
    final code = await reader.bytes(header.content + offset, 2);
    if (code == null) return null;
    final packed = code.getUint16(0);
    return String.fromCharCodes([
      for (final shift in [10, 5, 0]) ((packed >> shift) & 31) + 96,
    ]);
  }
}

typedef _Mp4Box = ({String type, int content, int end});

class _Mp4Reader {
  _Mp4Reader(this._client, this._uri, this._headers);

  static const _windowSize = 8192;
  static const _requestLimit = 6;
  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  final http.Client _client;
  final Uri _uri;
  final Map<String, String> _headers;
  final _abort = Completer<void>();
  Uint8List? _window;
  int _windowStart = 0;
  int _requests = 0;
  int? length;
  bool incomplete = false;

  Future<_Mp4Box?> find(String type, int start, int end) async {
    await for (final box in boxes(start, end)) {
      if (box.type == type) return box;
    }
    return null;
  }

  Stream<_Mp4Box> boxes(int start, int end) async* {
    var cursor = start;
    while (cursor + 8 <= end) {
      final head = await bytes(cursor, 8);
      if (head == null) return;
      var size = head.getUint32(0);
      var headerSize = 8;
      if (size == 1 && cursor + 16 <= end) {
        final wide = await bytes(cursor + 8, 8);
        if (wide == null) return;
        size = wide.getUint64(0);
        headerSize = 16;
      } else if (size == 0) {
        size = end - cursor;
      }
      if (size < headerSize || size > end - cursor) {
        incomplete = true;
        return;
      }
      final type = String.fromCharCodes([
        for (var index = 4; index < 8; index++) head.getUint8(index),
      ]);
      yield (type: type, content: cursor + headerSize, end: cursor + size);
      cursor += size;
    }
  }

  Future<ByteData?> bytes(int start, int count) async {
    final window = _window;
    if (window != null &&
        start >= _windowStart &&
        start + count <= _windowStart + window.length) {
      return ByteData.sublistView(
        window,
        start - _windowStart,
        start - _windowStart + count,
      );
    }

    if (_abort.isCompleted || _requests >= _requestLimit) {
      incomplete = true;
      return null;
    }
    _requests++;
    final end = min(start + _windowSize, length ?? start + _windowSize) - 1;
    final request =
        http.AbortableRequest('GET', _uri, abortTrigger: _abort.future)
          ..followRedirects = false
          ..headers.addAll(_headers)
          ..headers['Range'] = 'bytes=$start-$end'
          ..headers['Accept-Encoding'] = 'identity';
    final response = await _client.send(request);
    final range = _contentRange.firstMatch(
      response.headers['content-range'] ?? '',
    );
    final receivedStart = int.tryParse(range?[1] ?? '');
    final receivedEnd = int.tryParse(range?[2] ?? '');
    final total = int.tryParse(range?[3] ?? '');
    if (response.statusCode != 206 ||
        receivedStart != start ||
        receivedEnd == null ||
        receivedEnd < start + count - 1 ||
        receivedEnd > end ||
        total == null ||
        total <= receivedEnd ||
        (length != null && length != total)) {
      await response.stream.listen(null, onError: (Object _) {}).cancel();
      incomplete = true;
      return null;
    }

    final body = BytesBuilder(copy: false);
    final expected = receivedEnd - start + 1;
    await for (final chunk in response.stream) {
      if (body.length + chunk.length > expected) {
        incomplete = true;
        return null;
      }
      body.add(chunk);
    }
    if (body.length != expected) {
      incomplete = true;
      return null;
    }
    _window = body.takeBytes();
    _windowStart = start;
    length = total;
    return ByteData.sublistView(_window!, 0, count);
  }

  void close() => _abort.complete();
}
