import 'package:flutter/material.dart';

import '../media_colors.dart';
import '../player/playback_store.dart';
import 'catalog_widgets.dart';
import 'poster_carousel.dart';

class ContinueWatching extends StatelessWidget {
  const ContinueWatching({
    required this.recent,
    required this.onResume,
    super.key,
  });

  final Future<List<PlaybackRecord>> recent;
  final ValueChanged<PlaybackRecord> onResume;

  static const _seriesLimit = 12;

  static List<PlaybackRecord> _recentSeries(List<PlaybackRecord> records) {
    final seenSeries = <Object>{};
    final visible = <PlaybackRecord>[];
    // PlaybackStore.recent orders records from newest to oldest.
    for (final record in records) {
      if (!seenSeries.add(record.episode?.animeId ?? record.key)) continue;
      visible.add(record);
      if (visible.length == _seriesLimit) break;
    }
    return visible;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<PlaybackRecord>>(
    future: recent,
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
              final width = constraints.maxWidth < 600 ? 112.0 : 128.0;
              return PosterCarousel(
                height: CatalogPosterCard.compactHeight(context, width),
                itemWidth: width,
                itemCount: records.length,
                itemBuilder: (context, index) {
                  final record = records[index];
                  return _ContinuePoster(
                    key: ValueKey(record.key),
                    record: record,
                    onTap: () => onResume(record),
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

class _ContinuePoster extends StatelessWidget {
  const _ContinuePoster({required this.record, required this.onTap, super.key});

  final PlaybackRecord record;
  final VoidCallback onTap;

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
      posterUrl: record.posterUrl,
      subtitle: subtitle,
      compact: true,
      onTap: onTap,
      posterOverlays: [
        PositionedDirectional(
          top: 8,
          start: 8,
          end: 8,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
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
