import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'episode_video_source.dart';
import 'media_source_picker.dart';

class ServerLatency {
  const ServerLatency({
    this.milliseconds = const {},
    this.unresponsiveIds = const {},
  });

  final Map<String, int> milliseconds;
  final Set<String> unresponsiveIds;
}

/// Measures time to HTTP response headers, without fetching the video body.
Future<ServerLatency> measureServerLatency(
  http.Client client,
  Iterable<EpisodeVideoSource> sources,
) async {
  final endpoints = <Uri, List<EpisodeVideoSource>>{};
  for (final source in sources) {
    final url = parseVideoUrl(source.url);
    if (url != null) {
      (endpoints[url] ??= []).add(source);
    }
  }
  final targets = endpoints.entries.toList();
  final milliseconds = <String, int>{};
  final unresponsive = <String>{};
  var next = 0;

  Future<void> measure() async {
    while (next < targets.length) {
      final target = targets[next++];
      final elapsed = await _probe(
        client,
        target.key,
        target.value.first.headers,
      );
      for (final source in target.value) {
        if (elapsed == null) {
          unresponsive.add(source.id);
        } else {
          milliseconds[source.id] = elapsed;
        }
      }
    }
  }

  await Future.wait(List.generate(min(6, targets.length), (_) => measure()));
  return ServerLatency(
    milliseconds: Map.unmodifiable(milliseconds),
    unresponsiveIds: Set.unmodifiable(unresponsive),
  );
}

Future<int?> _probe(
  http.Client client,
  Uri url,
  Map<String, String> headers,
) async {
  final elapsed = Stopwatch()..start();
  try {
    var status = await _request(client, url, 'HEAD', headers);
    if (const {403, 405, 501}.contains(status)) {
      elapsed.reset();
      status = await _request(client, url, 'GET', {
        ...headers,
        'Range': 'bytes=0-0',
      });
    }
    return status >= 200 && status < 300
        ? max(1, elapsed.elapsedMilliseconds)
        : null;
  } on http.ClientException {
    return null;
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

Future<int> _request(
  http.Client client,
  Uri url,
  String method,
  Map<String, String> headers,
) async {
  const timeout = Duration(seconds: 4);
  final abort = Completer<void>();
  final timer = Timer(timeout, abort.complete);
  try {
    final request = http.AbortableRequest(
      method,
      url,
      abortTrigger: abort.future,
    )..headers.addAll(headers);
    final response = await client.send(request).timeout(timeout);
    unawaited(
      response.stream
          .listen(null, onError: (Object _) {})
          .cancel()
          .catchError((Object _) {}),
    );
    return response.statusCode;
  } finally {
    timer.cancel();
  }
}
