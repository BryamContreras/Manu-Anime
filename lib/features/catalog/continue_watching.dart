import 'package:flutter/material.dart';

import '../../data/catalog.dart';
import '../media_colors.dart';
import '../player/playback_store.dart';
import 'catalog_widgets.dart';
import 'poster_carousel.dart';

class ContinueWatching extends StatefulWidget {
  const ContinueWatching({
    required this.recent,
    required this.onResume,
    this.onRemove,
    this.loadEpisode,
    super.key,
  });

  final Future<List<PlaybackRecord>> recent;
  final ValueChanged<PlaybackRecord> onResume;
  final Future<void> Function(PlaybackRecord)? onRemove;
  final Future<Episode?> Function(int animeId, int episode)? loadEpisode;

  @override
  State<ContinueWatching> createState() => _ContinueWatchingState();
}

class _ContinueWatchingState extends State<ContinueWatching> {
  static const _seriesLimit = 12;
  static const _thumbnailLimit = 32;
  static const _thumbnailLifetime = Duration(minutes: 15);
  final _thumbnails = <String, ({DateTime requestedAt, Future<String?> url})>{};
  final _removing = <Object>{};
  final _dismissedThrough = <Object, DateTime>{};

  @override
  void didUpdateWidget(covariant ContinueWatching oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loadEpisode != widget.loadEpisode) _thumbnails.clear();
  }

  static Object _seriesKey(PlaybackRecord record) =>
      record.episode?.animeId ?? record.key;

  List<PlaybackRecord> _recentSeries(List<PlaybackRecord> records) {
    final seenSeries = <Object>{};
    final visible = <PlaybackRecord>[];
    // PlaybackStore.recent orders records from newest to oldest.
    for (final record in records) {
      final key = _seriesKey(record);
      final dismissedThrough = _dismissedThrough[key];
      if (_removing.contains(key) ||
          (dismissedThrough != null &&
              !record.updatedAt.isAfter(dismissedThrough)) ||
          !seenSeries.add(key)) {
        continue;
      }
      visible.add(record);
      if (visible.length == _seriesLimit) break;
    }
    return visible;
  }

  Future<void> _remove(PlaybackRecord record) async {
    final remove = widget.onRemove;
    final key = _seriesKey(record);
    if (remove == null || _removing.contains(key)) return;
    setState(() => _removing.add(key));
    try {
      await remove(record);
      // FutureBuilder can retain an older snapshot while the list reloads.
      if (mounted) _dismissedThrough[key] = record.updatedAt;
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo quitar el anime del historial.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _removing.remove(key));
    }
  }

  Future<String?>? _thumbnailFor(PlaybackRecord record) {
    final episode = record.episode;
    final load = widget.loadEpisode;
    if (episode == null || load == null) return null;
    final now = DateTime.now();
    final cached = _thumbnails.remove(record.key);
    final entry =
        cached != null &&
            now.difference(cached.requestedAt) < _thumbnailLifetime
        ? cached
        : (
            requestedAt: now,
            url: _loadThumbnail(() => load(episode.animeId, episode.number)),
          );
    _thumbnails[record.key] = entry;
    if (_thumbnails.length > _thumbnailLimit) {
      _thumbnails.remove(_thumbnails.keys.first);
    }
    return entry.url;
  }

  Future<String?> _loadThumbnail(Future<Episode?> Function() load) async {
    try {
      final thumbnail = (await load())?.thumbnailUrl;
      return thumbnail == null || thumbnail.isEmpty ? null : thumbnail;
    } on Exception {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<PlaybackRecord>>(
    future: widget.recent,
    builder: (context, snapshot) {
      final records = _recentSeries(snapshot.data ?? const []);
      if (records.isEmpty) return const SizedBox.shrink();

      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Continuar viendo', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = switch (constraints.maxWidth) {
                < 430 => 222.0,
                < 800 => 254.0,
                _ => 292.0,
              };
              final cacheWidth =
                  (width * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
                    1,
                    768,
                  );
              return PosterCarousel(
                height: CatalogPosterCard.compactHeight(
                  context,
                  width,
                  coverAspectRatio: _ContinueEpisode.coverAspectRatio,
                ),
                itemWidth: width,
                itemCount: records.length,
                itemBuilder: (context, index) {
                  final record = records[index];
                  return FutureBuilder<String?>(
                    key: ValueKey(record.key),
                    future: _thumbnailFor(record),
                    builder: (context, thumbnail) => _ContinueEpisode(
                      record: record,
                      thumbnailUrl: thumbnail.data,
                      cacheWidth: cacheWidth,
                      onTap: () => widget.onResume(record),
                      onRemove: widget.onRemove == null
                          ? null
                          : () => _remove(record),
                    ),
                  );
                },
              );
            },
          ),
        ],
      );
    },
  );
}

class _ContinueEpisode extends StatelessWidget {
  const _ContinueEpisode({
    required this.record,
    required this.thumbnailUrl,
    required this.cacheWidth,
    required this.onTap,
    required this.onRemove,
  });

  static const coverAspectRatio = 16 / 9;

  final PlaybackRecord record;
  final String? thumbnailUrl;
  final int cacheWidth;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final fraction = record.watchedFraction;
    final percentage = '${(fraction * 100).round()}%';
    final subtitle = switch (record.episodeLabel?.trim()) {
      final label? when label.isNotEmpty => label,
      _ => switch (record.episode?.number) {
        final number? => 'Episodio $number',
        null => 'Video',
      },
    };
    return CatalogPosterCard(
      title: record.title,
      posterUrl: thumbnailUrl ?? record.posterUrl,
      fallbackPosterUrl: record.posterUrl,
      subtitle: subtitle,
      compact: true,
      coverAspectRatio: coverAspectRatio,
      imageCacheWidth: cacheWidth,
      onTap: onTap,
      posterOverlays: [
        PositionedDirectional(
          top: 8,
          start: 8,
          end: 8,
          child: Align(
            alignment: onRemove == null
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: ExcludeSemantics(
              child: CatalogPosterBadge(
                child: Text(
                  percentage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
        if (onRemove != null)
          PositionedDirectional(
            top: 0,
            end: 0,
            child: IconButton(
              tooltip: 'Quitar ${record.title} de Continuar viendo',
              onPressed: onRemove,
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xCC17171A),
                foregroundColor: Colors.white,
                fixedSize: const Size.square(34),
                minimumSize: const Size.square(34),
                padding: EdgeInsets.zero,
              ),
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 4,
            backgroundColor: Colors.white24,
            color: Theme.of(context).colorScheme.accentOnDark,
            semanticsLabel: 'Progreso de reproducción',
            semanticsValue: percentage,
          ),
        ),
      ],
    );
  }
}
