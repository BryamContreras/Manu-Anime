import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../data/catalog.dart';
import 'episode_video_source.dart';
import 'media_source_picker.dart';
import 'offline_media_store.dart';
import 'server_latency.dart';

class EpisodeDownloadTask {
  EpisodeDownloadTask._(
    this._notify, {
    required this.animeId,
    required this.episodeNumber,
    required this.title,
    required this.episodeLabel,
    required this.posterUrl,
  });

  final int animeId;
  final int episodeNumber;
  final String title;
  final String episodeLabel;
  final String? posterUrl;
  final VoidCallback _notify;
  final _cancellation = OfflineTransferCancellation();
  http.Client? _probeClient;
  String _status = 'Buscando servidores…';
  String? _server;
  int _received = 0;
  int? _total;

  String get status => isCanceled ? 'Cancelando…' : _status;
  String? get server => _server;
  int get received => _received;
  int? get total => _total;
  bool get isCanceled => _cancellation.isCanceled;

  double? get fraction {
    final length = total;
    return length != null && length > 0
        ? (received / length).clamp(0.0, 1.0)
        : null;
  }

  void cancel() {
    if (isCanceled) return;
    _cancellation.cancel();
    _probeClient?.close();
    _notify();
  }

  void _checkCancellation() {
    if (isCanceled) {
      throw const OfflineTransferException('Se canceló la transferencia.');
    }
  }
}

class EpisodeDownloadManager extends ChangeNotifier {
  EpisodeDownloadManager({OfflineMediaStore? store})
    : _store = store ?? OfflineMediaStore.instance;

  static final instance = EpisodeDownloadManager();

  final OfflineMediaStore _store;
  final _tasks = <(int, int), EpisodeDownloadTask>{};
  final _pending = <(int, int), Future<OfflineVideo>>{};

  List<EpisodeDownloadTask> get active => List.unmodifiable(_tasks.values);

  EpisodeDownloadTask? taskFor(
    int animeId,
    int episodeNumber, {
    int? legacyAnimeId,
  }) {
    final id = _store.currentAnimeId(animeId);
    return _tasks[(id, episodeNumber)] ??
        _tasks.values.where((task) {
          return task.episodeNumber == episodeNumber &&
              (task.animeId == legacyAnimeId ||
                  _store.currentAnimeId(task.animeId) == id);
        }).firstOrNull;
  }

  bool isActive(int animeId, int episodeNumber, {int? legacyAnimeId}) =>
      taskFor(animeId, episodeNumber, legacyAnimeId: legacyAnimeId) != null;

  Future<OfflineVideo> download({
    required int animeId,
    required int episodeNumber,
    required String title,
    required String episodeLabel,
    int? legacyAnimeId,
    String? posterUrl,
    required Future<List<EpisodeVideoSource>> Function() loadSources,
    Future<Episode?> Function()? loadEpisode,
    EpisodeVideoSource? preferredSource,
  }) {
    if (animeId < 1 || episodeNumber < 1) {
      return Future.error(
        const OfflineTransferException('Selecciona un episodio válido.'),
      );
    }
    final active = taskFor(
      animeId,
      episodeNumber,
      legacyAnimeId: legacyAnimeId,
    );
    if (active != null) return _pending[(active.animeId, episodeNumber)]!;
    final id = _store.currentAnimeId(animeId);
    final key = (id, episodeNumber);

    final task = EpisodeDownloadTask._(
      notifyListeners,
      animeId: id,
      episodeNumber: episodeNumber,
      title: title,
      episodeLabel: episodeLabel,
      posterUrl: posterUrl,
    );
    _tasks[key] = task;
    final pending =
        _run(
          task,
          loadSources,
          loadEpisode,
          preferredSource,
          legacyAnimeId,
        ).whenComplete(() {
          _tasks.remove(key);
          _pending.remove(key);
          notifyListeners();
        });
    _pending[key] = pending;
    notifyListeners();
    return pending;
  }

  Future<OfflineVideo> _run(
    EpisodeDownloadTask task,
    Future<List<EpisodeVideoSource>> Function() loadSources,
    Future<Episode?> Function()? loadEpisode,
    EpisodeVideoSource? preferredSource,
    int? legacyAnimeId,
  ) async {
    final saved = await _store.findEpisode(
      task.animeId,
      task.episodeNumber,
      legacyAnimeId: legacyAnimeId,
    );
    task._checkCancellation();
    if (saved != null) return saved;
    Future<Episode?>? metadata;

    var found = const <EpisodeVideoSource>[];
    try {
      found = await loadSources().timeout(const Duration(seconds: 30));
    } on CatalogException catch (error) {
      if (preferredSource == null) {
        throw OfflineTransferException(error.message);
      }
    } catch (_) {
      if (preferredSource == null) {
        throw const OfflineTransferException('No se pudo buscar servidores.');
      }
    }
    task._checkCancellation();

    final candidates = <String, EpisodeVideoSource>{};
    if (preferredSource != null) {
      candidates[preferredSource.id] = preferredSource;
    }
    final preferredLanguage = ServerLanguage.from(preferredSource?.language);
    for (final source in found) {
      if (preferredSource != null &&
          (preferredLanguage == ServerLanguage.other
              ? source.language != preferredSource.language
              : ServerLanguage.from(source.language) != preferredLanguage)) {
        continue;
      }
      candidates.putIfAbsent(source.id, () => source);
    }
    final sources = await _rank(task, candidates.values, preferredSource);
    var attemptedDownload = false;
    for (final source in sources) {
      task._checkCancellation();
      task._status = 'Conectando…';
      task._server = source.server;
      task._received = 0;
      task._total = null;
      notifyListeners();

      final ResolvedEpisodeVideo video;
      try {
        video =
            await source.resolve?.call().timeout(const Duration(seconds: 12)) ??
            ResolvedEpisodeVideo(url: source.url);
      } catch (_) {
        continue;
      }
      task._checkCancellation();
      final url = parseVideoUrl(video.url);
      if (url == null || isStreamingPlaylist(url)) continue;
      attemptedDownload = true;

      try {
        final details = await (metadata ??= _episodeDetails(
          loadEpisode,
          task.episodeNumber,
        ));
        task._checkCancellation();
        return await _store.download(
          url,
          title: task.title,
          episode: (
            animeId: task.animeId,
            episodeNumber: task.episodeNumber,
            episodeLabel: task.episodeLabel,
            posterUrl: task.posterUrl,
            episodeTitle: details?.title,
            episodeThumbnailUrl: details?.thumbnailUrl,
            language: source.language,
            provider: source.provider,
            server: source.server,
          ),
          headers: {...source.headers, ...video.headers},
          cancellation: task._cancellation,
          onProgress: (received, total) {
            task._status = 'Descargando…';
            task._received = received;
            task._total = total;
            notifyListeners();
          },
        );
      } on FileSystemException {
        throw const OfflineTransferException(
          'No se pudo guardar el video en este dispositivo.',
        );
      } catch (_) {
        task._checkCancellation();
      }
    }
    task._checkCancellation();
    throw OfflineTransferException(
      attemptedDownload
          ? 'No se pudo descargar el episodio desde los servidores disponibles.'
          : preferredSource != null
          ? 'No hay un archivo disponible para descargar en el idioma elegido.'
          : 'Este episodio no tiene un archivo de video disponible para descargar.',
    );
  }

  Future<Episode?> _episodeDetails(
    Future<Episode?> Function()? load,
    int number,
  ) async {
    if (load == null) return null;
    try {
      final details = await load().timeout(const Duration(seconds: 4));
      return details?.number == number ? details : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<EpisodeVideoSource>> _rank(
    EpisodeDownloadTask task,
    Iterable<EpisodeVideoSource> candidates,
    EpisodeVideoSource? preferred,
  ) async {
    final measured = candidates.toList();
    if (measured.length < 2) return measured;

    final client = http.Client();
    task._probeClient = client;
    task._status = 'Midiendo respuesta…';
    notifyListeners();
    final ServerLatency latency;
    try {
      latency = await measureServerLatency(client, measured);
    } finally {
      client.close();
      task._probeClient = null;
    }
    task._checkCancellation();

    final originalOrder = {
      for (var index = 0; index < measured.length; index++)
        measured[index].id: index,
    };
    const unknownLatency = 1 << 31;
    return measured..sort((left, right) {
      final preference = (left.id == preferred?.id ? 0 : 1).compareTo(
        right.id == preferred?.id ? 0 : 1,
      );
      if (preference != 0) return preference;
      final response = (latency.milliseconds[left.id] ?? unknownLatency)
          .compareTo(latency.milliseconds[right.id] ?? unknownLatency);
      if (response != 0) return response;
      return originalOrder[left.id]!.compareTo(originalOrder[right.id]!);
    });
  }
}
