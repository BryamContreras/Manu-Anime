import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../data/catalog.dart';
import '../appearance/glass_popups.dart';
import '../catalog/catalog_widgets.dart';
import 'episode_download_manager.dart';
import 'episode_video_source.dart';
import 'media_source_picker.dart';
import 'offline_media_store.dart';
import 'playback_store.dart';
import 'player_screen.dart';

enum _AddVideo { link, file }

const _offlineVideoTypes = XTypeGroup(
  label: 'Archivos de video',
  extensions: ['mp4', 'mkv', 'webm', 'mov', 'm4v', 'avi', 'ts', 'mpeg', 'mpg'],
  mimeTypes: ['video/*'],
  uniformTypeIdentifiers: ['public.movie', 'public.audiovisual-content'],
);

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({
    super.key,
    this.embedded = false,
    this.loadEpisode,
    this.onHistoryChanged,
  }) : _anime = null;

  const DownloadsScreen._episodes(
    int animeId,
    String title,
    this.loadEpisode,
    this.onHistoryChanged,
  ) : embedded = false,
      _anime = (id: animeId, title: title);

  final bool embedded;
  final Future<Episode?> Function(int animeId, int episodeNumber)? loadEpisode;
  final VoidCallback? onHistoryChanged;
  final ({int id, String title})? _anime;

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  final _store = OfflineMediaStore.instance;
  final _downloads = EpisodeDownloadManager.instance;
  final _episodeLookups = <(int, int), Future<Episode?>>{};
  late Future<List<OfflineVideo>> _items;
  OfflineTransferCancellation? _transfer;
  String? _activeTitle;
  int _received = 0;
  int? _total;

  @override
  void initState() {
    super.initState();
    _items = _store.list();
    _store.changes.addListener(_reload);
  }

  @override
  void dispose() {
    _store.changes.removeListener(_reload);
    _transfer?.cancel();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _items = _store.list();
    });
  }

  Future<void> _import() async {
    try {
      final file = await openFile(acceptedTypeGroups: [_offlineVideoTypes]);
      if (!mounted || file == null) return;
      await _runTransfer(file.name, (cancellation, progress) {
        return _store.import(
          file,
          cancellation: cancellation,
          onProgress: progress,
        );
      });
    } catch (_) {
      if (mounted) _showMessage('No se pudo seleccionar el archivo.');
    }
  }

  Future<void> _download() async {
    final url = await showVideoUrlDialog(context, forDownload: true);
    if (!mounted || url == null) return;
    await _runTransfer(url.host, (cancellation, progress) {
      return _store.download(
        url,
        cancellation: cancellation,
        onProgress: progress,
      );
    });
  }

  Future<void> _runTransfer(
    String title,
    Future<OfflineVideo> Function(
      OfflineTransferCancellation cancellation,
      TransferProgress onProgress,
    )
    transfer,
  ) async {
    if (_transfer != null) return;
    final cancellation = OfflineTransferCancellation();
    setState(() {
      _activeTitle = title;
      _transfer = cancellation;
      _received = 0;
      _total = null;
    });
    try {
      await transfer(cancellation, (received, total) {
        if (!mounted) return;
        setState(() {
          _received = received;
          _total = total;
        });
      });
      if (mounted) _showMessage('Video disponible sin conexión.');
    } on OfflineTransferException catch (error) {
      if (mounted && !cancellation.isCanceled) _showMessage(error.message);
    } catch (_) {
      if (mounted && !cancellation.isCanceled) {
        _showMessage('No se pudo guardar el video.');
      }
    } finally {
      if (mounted) {
        setState(() => _transfer = null);
      }
    }
  }

  Future<void> _play(OfflineVideo video) async {
    try {
      final file = await _store.fileFor(video);
      final exists = await file.exists();
      if (!mounted) return;
      if (!exists) {
        _showMessage('El archivo ya no está disponible en este dispositivo.');
        return;
      }
      final episodes = await _offlineEpisodes(video);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            title: video.title,
            episodeLabel: video.episodeLabel,
            posterUrl: video.posterUrl,
            playbackKey: 'offline:${video.id}',
            initialSource: file.path,
            offlineEpisodes: episodes,
          ),
        ),
      );
      if (mounted) widget.onHistoryChanged?.call();
    } catch (_) {
      if (mounted) _showMessage('No se pudo abrir el video.');
    }
  }

  Future<List<OfflinePlayerEpisode>> _offlineEpisodes(
    OfflineVideo current,
  ) async {
    final number = current.episodeNumber;
    final id = current.animeId;
    if (id == null || number == null || current.episodeLabel == 'Película') {
      return const [];
    }
    final entries = {number: current};
    final items = await _items;
    final animeId = _store.currentAnimeId(id);
    for (final video in items) {
      final episode = video.episodeNumber;
      final id = video.animeId;
      if (episode != null &&
          id != null &&
          _store.currentAnimeId(id) == animeId) {
        entries.putIfAbsent(episode, () => video);
      }
    }
    final numbers = entries.keys.toList()..sort();
    final episodes = await Future.wait([
      for (final number in numbers) _offlinePlayerEpisode(entries[number]!),
    ]);
    return episodes.nonNulls.toList();
  }

  Future<OfflinePlayerEpisode?> _offlinePlayerEpisode(
    OfflineVideo video,
  ) async {
    final file = await _store.fileFor(video);
    if (!await file.exists()) return null;
    return (
      number: video.episodeNumber!,
      playbackKey: 'offline:${video.id}',
      source: () async => await file.exists() ? file.path : null,
    );
  }

  Future<void> _remove(OfflineVideo video) async {
    final label = video.animeId == null
        ? '«${video.title}»'
        : '${_episodeLabel(video)} de «${video.title}»';
    final confirm = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar copia sin conexión'),
        content: Text('¿Quieres eliminar $label de Descargas?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await _store.delete(video);
      await PlaybackStore.instance.remove('offline:${video.id}');
      if (mounted) widget.onHistoryChanged?.call();
    } catch (_) {
      if (mounted) _showMessage('No se pudo eliminar el video.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).ceil()} KB';
  }

  String? _transferSize(int received, int? total) {
    if (received == 0 && total == null) return null;
    return total == null
        ? _sizeLabel(received)
        : '${_sizeLabel(received)} / ${_sizeLabel(total)}';
  }

  String _episodeLabel(OfflineVideo video) =>
      video.episodeLabel ??
      (video.episodeNumber == null
          ? 'Video'
          : 'Episodio ${video.episodeNumber}');

  Future<Episode?>? _missingEpisodeDetails(OfflineVideo video) {
    final load = widget.loadEpisode;
    final id = video.animeId;
    final number = video.episodeNumber;
    if (load == null ||
        id == null ||
        number == null ||
        (video.episodeThumbnailUrl != null && video.episodeTitle != null)) {
      return null;
    }
    return _episodeLookups.putIfAbsent((id, number), () => load(id, number));
  }

  Widget _videoCard(OfflineVideo video, {required bool episode}) => Builder(
    key: ValueKey(video.id),
    builder: (context) => FutureBuilder(
      future: episode ? _missingEpisodeDetails(video) : null,
      builder: (context, snapshot) {
        final language = ServerLanguage.from(video.language).displayGroup;
        final title = episode ? _episodeLabel(video) : video.title;
        final episodeTitle = (video.episodeTitle ?? snapshot.data?.title)
            ?.trim();
        return _DownloadedVideoCard(
          store: _store,
          video: video,
          episode: episode,
          title: title,
          thumbnailUrl:
              video.episodeThumbnailUrl ?? snapshot.data?.thumbnailUrl,
          details: [
            if (episode &&
                episodeTitle != null &&
                episodeTitle.isNotEmpty &&
                episodeTitle != title)
              episodeTitle,
            if (language != ServerLanguage.other) language.label,
            _sizeLabel(video.bytes),
          ].join(' · '),
          onPlay: () => unawaited(_play(video)),
          onRemove: () => unawaited(_remove(video)),
        );
      },
    ),
  );

  List<Widget> _animeGroups(List<OfflineVideo> videos) {
    final groups = <int, List<OfflineVideo>>{};
    final files = <OfflineVideo>[];
    for (final video in videos) {
      if (video.animeId case final id?) {
        (groups[id] ??= []).add(video);
      } else {
        files.add(video);
      }
    }
    return [
      if (groups.isNotEmpty)
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 12.0;
            final columns = constraints.maxWidth >= 850 ? 2 : 1;
            final width =
                (constraints.maxWidth - (columns - 1) * gap) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final entry in groups.entries)
                  SizedBox(
                    width: width,
                    child: _DownloadedAnimeCard(
                      store: _store,
                      videos: entry.value,
                      onOpen: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => DownloadsScreen._episodes(
                            entry.key,
                            entry.value.first.title,
                            widget.loadEpisode,
                            widget.onHistoryChanged,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      if (files.isNotEmpty) ...[
        if (groups.isNotEmpty) const SizedBox(height: 24),
        Text(
          'Archivos añadidos',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final video in files) _videoCard(video, episode: false),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final colors = theme.colorScheme;
    final anime = widget._anime;
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth > 700 ? 34.0 : 18.0;
        return FutureBuilder(
          future: _items,
          builder: (context, snapshot) {
            final allVideos = snapshot.data ?? const <OfflineVideo>[];
            final animeId = anime == null
                ? null
                : _store.currentAnimeId(anime.id);
            final videos = anime == null
                ? allVideos
                : (allVideos.where((video) {
                    final id = video.animeId;
                    return id != null && _store.currentAnimeId(id) == animeId;
                  }).toList()..sort(
                    (left, right) => (left.episodeNumber ?? 0).compareTo(
                      right.episodeNumber ?? 0,
                    ),
                  ));
            return ListView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                30,
                horizontalPadding,
                32 +
                    (widget.embedded
                        ? MediaQuery.paddingOf(context).bottom
                        : 0),
              ),
              children: [
                if (widget.embedded) ...[
                  Text('Descargas', style: text.headlineMedium),
                  const SizedBox(height: 10),
                ],
                if (anime == null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Descarga desde la lista de episodios o el reproductor.',
                          style: text.bodyLarge?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      GlassPopupMenuButton<_AddVideo>(
                        tooltip: 'Añadir archivo o enlace',
                        icon: const Icon(Icons.more_horiz_rounded),
                        enabled: _transfer == null,
                        onSelected: (option) => switch (option) {
                          _AddVideo.link => unawaited(_download()),
                          _AddVideo.file => unawaited(_import()),
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: _AddVideo.link,
                            child: Text('Descargar desde enlace'),
                          ),
                          PopupMenuItem(
                            value: _AddVideo.file,
                            child: Text('Importar archivo'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  ListenableBuilder(
                    listenable: _downloads,
                    builder: (context, _) {
                      final active = _downloads.active;
                      if (active.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 14),
                          for (final task in active) ...[
                            _TransferCard(
                              title: '${task.title} · ${task.episodeLabel}',
                              status: [
                                task.status,
                                ?task.server,
                                ?_transferSize(task.received, task.total),
                              ].join(' · '),
                              fraction: task.fraction,
                              onCancel: task.isCanceled ? null : task.cancel,
                            ),
                            const SizedBox(height: 8),
                          ],
                        ],
                      );
                    },
                  ),
                  if (_transfer != null) ...[
                    const SizedBox(height: 22),
                    _TransferCard(
                      title: _activeTitle!,
                      status: _transfer!.isCanceled
                          ? 'Cancelando…'
                          : _transferSize(_received, _total) ??
                                'Preparando el archivo…',
                      fraction: (_total ?? 0) > 0
                          ? (_received / _total!).clamp(0.0, 1.0)
                          : null,
                      onCancel: _transfer!.isCanceled
                          ? null
                          : () => setState(() => _transfer!.cancel()),
                    ),
                  ],
                  const SizedBox(height: 26),
                ],
                if (snapshot.hasError)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('No se pudieron cargar las descargas.'),
                      TextButton(
                        onPressed: _reload,
                        child: const Text('Reintentar'),
                      ),
                    ],
                  )
                else if (!snapshot.hasData)
                  const Center(child: CircularProgressIndicator())
                else if (videos.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 42,
                      horizontal: 18,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.download_for_offline_outlined,
                          size: 37,
                          color: colors.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          anime == null
                              ? 'Aún no hay episodios guardados'
                              : 'Este anime ya no tiene episodios guardados',
                          style: text.titleMedium,
                        ),
                      ],
                    ),
                  )
                else if (anime == null)
                  ..._animeGroups(videos)
                else
                  for (final video in videos) _videoCard(video, episode: true),
              ],
            );
          },
        );
      },
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(anime?.title ?? 'Descargas')),
      body: body,
    );
  }
}

class _DownloadedAnimeCard extends StatelessWidget {
  const _DownloadedAnimeCard({
    required this.store,
    required this.videos,
    required this.onOpen,
  });

  final OfflineMediaStore store;
  final List<OfflineVideo> videos;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final video = videos.firstWhere(
      (video) => video.posterUrl?.isNotEmpty ?? false,
      orElse: () => videos.first,
    );
    final count = videos.length;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 67,
                height: 98,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: _DownloadedArtwork(store: store, video: video),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      videos.first.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '$count ${count == 1 ? 'descarga' : 'descargas'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadedVideoCard extends StatelessWidget {
  const _DownloadedVideoCard({
    required this.store,
    required this.video,
    required this.episode,
    required this.title,
    required this.thumbnailUrl,
    required this.details,
    required this.onPlay,
    required this.onRemove,
  });

  final OfflineMediaStore store;
  final OfflineVideo video;
  final bool episode;
  final String title;
  final String? thumbnailUrl;
  final String details;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth >= 600 ? 136.0 : 92.0;
          return Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onPlay,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: width,
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: _DownloadedArtwork(
                                store: store,
                                video: video,
                                episode: episode,
                                thumbnailUrl: thumbnailUrl,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                details,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Reproducir $title',
                onPressed: onPlay,
                icon: Icon(
                  Icons.play_circle_outline_rounded,
                  color: theme.colorScheme.primary,
                ),
              ),
              IconButton(
                tooltip: 'Eliminar copia',
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DownloadedArtwork extends StatefulWidget {
  const _DownloadedArtwork({
    required this.store,
    required this.video,
    this.episode = false,
    this.thumbnailUrl,
  });

  final OfflineMediaStore store;
  final OfflineVideo video;
  final bool episode;
  final String? thumbnailUrl;

  @override
  State<_DownloadedArtwork> createState() => _DownloadedArtworkState();
}

class _DownloadedArtworkState extends State<_DownloadedArtwork> {
  late Future<List<File?>> _artwork;

  @override
  void initState() {
    super.initState();
    _artwork = _load();
  }

  @override
  void didUpdateWidget(_DownloadedArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video != widget.video ||
        oldWidget.episode != widget.episode ||
        oldWidget.store != widget.store) {
      _artwork = _load();
    }
  }

  Future<List<File?>> _load() => Future.wait([
    widget.store.artworkFor(widget.video),
    if (widget.episode) widget.store.artworkFor(widget.video, episode: true),
  ]);

  Widget _localImage(File? file, Widget fallback) {
    if (file == null) return fallback;
    return Image.file(
      file,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback,
      frameBuilder: (_, child, frame, loaded) =>
          loaded || frame != null ? child : fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _artwork,
      builder: (context, snapshot) {
        final files = snapshot.data;
        final poster = _localImage(
          files?.firstOrNull,
          AnimeArtwork(url: widget.video.posterUrl),
        );
        if (!widget.episode) return poster;

        final url = widget.thumbnailUrl;
        final thumbnail = url == null || url.isEmpty
            ? poster
            : Image.network(
                url,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => poster,
                frameBuilder: (_, child, frame, loaded) =>
                    loaded || frame != null ? child : poster,
              );
        return _localImage(files?.elementAtOrNull(1), thumbnail);
      },
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({
    required this.title,
    required this.status,
    required this.fraction,
    required this.onCancel,
  });

  final String title;
  final String status;
  final double? fraction;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: onCancel,
                  tooltip: 'Cancelar transferencia',
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            LinearProgressIndicator(value: fraction),
            const SizedBox(height: 8),
            Text(status, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
