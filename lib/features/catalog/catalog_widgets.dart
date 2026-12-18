import 'package:flutter/material.dart';

import '../../data/catalog.dart';
import '../media_colors.dart';
import 'poster_title.dart';

class AnimePosterCard extends StatelessWidget {
  const AnimePosterCard({
    required this.anime,
    required this.onTap,
    this.sourceProviders,
    super.key,
  });

  final Anime anime;
  final VoidCallback onTap;
  final Set<String>? sourceProviders;

  @override
  Widget build(BuildContext context) {
    final tags = [
      if (anime.status == AnimeStatus.upcoming) anime.status.label,
      anime.format.label,
      if (anime.year case final year?) '$year',
    ];
    return CatalogPosterCard(
      title: anime.title,
      posterUrl: anime.posterUrl,
      subtitle: sourceProviders == null
          ? tags.join(' · ')
          : ([...sourceProviders!]..sort()).join(' · '),
      onTap: onTap,
      posterOverlays: [
        if (anime.score case final score? when score > 0)
          Positioned(
            top: 9,
            right: 9,
            child: CatalogPosterBadge(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.star_rounded,
                    size: 13,
                    color: Theme.of(context).colorScheme.accentOnDark,
                  ),
                  const SizedBox(width: 4),
                  Text(score.toStringAsFixed(1)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class CatalogPosterCard extends StatelessWidget {
  const CatalogPosterCard({
    required this.title,
    required this.posterUrl,
    required this.subtitle,
    this.caption,
    this.compact = false,
    this.coverAspectRatio = .70,
    this.imageCacheWidth,
    this.fallbackPosterUrl,
    this.onTap,
    this.posterOverlays = const [],
    super.key,
  });

  static const exploreMaxCrossAxisExtent = 200.0;
  static const exploreCrossAxisSpacing = 16.0;
  static const exploreCardAspectRatio = .59;
  static const _compactSpacing = 7.0;
  static const _summarySpacing = 4.0;
  static const _radius = BorderRadius.all(Radius.circular(13));

  final String title;
  final String? posterUrl;
  final String subtitle;
  final String? caption;
  final bool compact;
  final double coverAspectRatio;
  final int? imageCacheWidth;
  final String? fallbackPosterUrl;
  final VoidCallback? onTap;
  final List<Widget> posterOverlays;

  static TextStyle _titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleSmall!
          .copyWith(fontWeight: FontWeight.w700);

  static TextStyle _detailStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!
          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

  /// Height of a compact tile with a single metadata line in a lazy list.
  static double compactHeight(
    BuildContext context,
    double width, {
    double coverAspectRatio = .70,
  }) {
    double lineHeight(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: 'Ág', style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    return width / coverAspectRatio +
        _compactSpacing +
        lineHeight(_titleStyle(context)) +
        _summarySpacing +
        lineHeight(_detailStyle(context)) +
        2;
  }

  static double shelfWidth(double availableWidth) {
    final columns =
        (availableWidth / (exploreMaxCrossAxisExtent + exploreCrossAxisSpacing))
            .ceil()
            .clamp(1, double.infinity);
    final exploreWidth =
        (availableWidth - (columns - 1) * exploreCrossAxisSpacing) / columns;
    return ((exploreWidth + exploreMaxCrossAxisExtent) / 2)
        .clamp(1, availableWidth.clamp(1, exploreMaxCrossAxisExtent))
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final cover = ClipRRect(
      borderRadius: _radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimeArtwork(
            url: posterUrl,
            fallbackUrl: fallbackPosterUrl,
            cacheWidth: imageCacheWidth,
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0x5508090B)],
                stops: [.72, 1],
              ),
            ),
          ),
          ...posterOverlays,
        ],
      ),
    );
    final metadataStyle = _detailStyle(context);
    return Semantics(
      button: onTap != null,
      child: Material(
        color: Colors.transparent,
        borderRadius: _radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: _radius,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              if (compact)
                AspectRatio(aspectRatio: coverAspectRatio, child: cover)
              else
                Expanded(child: cover),
              SizedBox(height: compact ? _compactSpacing : 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PosterTitle(title: title, style: _titleStyle(context)),
                    const SizedBox(height: _summarySpacing),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metadataStyle,
                    ),
                    if (caption case final caption?)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          caption,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: metadataStyle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CatalogPosterBadge extends StatelessWidget {
  const CatalogPosterBadge({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xE51A1B1E),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: DefaultTextStyle.merge(
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Colors.white),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: child,
      ),
    ),
  );
}

class AnimeArtwork extends StatelessWidget {
  const AnimeArtwork({
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.fallbackUrl,
    this.cacheWidth,
    super.key,
  });

  final String? url;
  final BoxFit fit;
  final Alignment alignment;
  final String? fallbackUrl;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    const fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2C2D31), Color(0xFF17181B)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_filter_outlined,
          size: 31,
          color: Color(0xFFB4B5BC),
        ),
      ),
    );
    final image = url;
    if (image == null || image.isEmpty) return fallback;
    final placeholder = fallbackUrl == null || fallbackUrl == image
        ? fallback
        : AnimeArtwork(
            url: fallbackUrl,
            fit: fit,
            alignment: alignment,
            cacheWidth: cacheWidth,
          );
    return Image.network(
      image,
      fit: fit,
      alignment: alignment,
      cacheWidth: cacheWidth,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => placeholder,
      frameBuilder: (context, child, frame, loaded) {
        if (loaded || frame != null) return child;
        return placeholder;
      },
    );
  }
}

class CatalogError extends StatelessWidget {
  const CatalogError({required this.message, required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(message)),
          const SizedBox(width: 12),
          TextButton(onPressed: onRetry, child: const Text('Reintentar')),
        ],
      ),
    );
  }
}
