import 'package:flutter/material.dart';

import '../catalog/catalog_widgets.dart';
import 'episode_video_source.dart';

class EpisodeServerPicker extends StatelessWidget {
  const EpisodeServerPicker({
    required this.title,
    required this.sources,
    required this.onSelect,
    required this.onRetry,
    this.episodeLabel,
    this.posterUrl,
    this.latencyMs = const {},
    this.unresponsiveIds = const {},
    this.measuringLatency = false,
    this.loading = false,
    this.playWithAd = false,
    this.loadingAd = false,
    this.onResumeWithAd,
    this.error,
    this.selectedSourceId,
    this.onOpenFile,
    this.onOpenLink,
    super.key,
  });

  final String title;
  final String? episodeLabel;
  final String? posterUrl;
  final List<EpisodeVideoSource> sources;
  final Map<String, int> latencyMs;
  final Set<String> unresponsiveIds;
  final bool measuringLatency;
  final bool loading;
  final bool playWithAd;
  final bool loadingAd;
  final VoidCallback? onResumeWithAd;
  final String? error;
  final String? selectedSourceId;
  final ValueChanged<EpisodeVideoSource> onSelect;
  final VoidCallback onRetry;
  final VoidCallback? onOpenFile;
  final VoidCallback? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final groups = <ServerLanguage, List<EpisodeVideoSource>>{};
    for (final source in sources) {
      final language = ServerLanguage.from(source.language).displayGroup;
      groups.putIfAbsent(language, () => []).add(source);
    }
    for (final group in groups.values) {
      group.sort(_byLatency);
    }
    final Widget status;
    if (loadingAd) {
      status = const _ServerStatus(
        key: ValueKey('loadingAd'),
        message: 'Preparando anuncio…',
        loading: true,
      );
    } else if (loading && sources.isEmpty) {
      status = const _ServerStatus(
        key: ValueKey('loading'),
        message: 'Buscando servidores…',
        loading: true,
      );
    } else if (error case final message?) {
      status = _ServerStatus(
        key: const ValueKey('error'),
        message: message,
        onRetry: onRetry,
      );
    } else if (sources.isEmpty) {
      status = _ServerStatus(
        key: const ValueKey('empty'),
        message: 'La búsqueda no encontró un video compatible para este episodio en las fuentes consultadas.',
        onRetry: onRetry,
      );
    } else if (loading || measuringLatency) {
      status = const _ServerStatus(
        key: ValueKey('measuring'),
        message: 'Midiendo el tiempo de respuesta…',
        loading: true,
      );
    } else {
      status = const SizedBox.shrink();
    }
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);

    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = constraints.maxWidth >= 640 ? 30.0 : 16.0;
        final serverList = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padding, 22, padding, 28),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1090),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        colors: [
                          colors.primary.withValues(alpha: .10),
                          colors.surfaceContainer,
                        ],
                      ),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        if (posterUrl case final url? when url.isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: SizedBox(
                              width: 52,
                              height: 72,
                              child: AnimeArtwork(url: url),
                            ),
                          ),
                          const SizedBox(width: 14),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (episodeLabel case final label?)
                                Text(
                                  label,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Volver a buscar servidores',
                          onPressed: loading || loadingAd ? null : onRetry,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (onResumeWithAd case final resume?) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(
                        onPressed: loadingAd ? null : resume,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Reanudar con anuncio'),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  AnimatedSwitcher(
                    duration: transitionDuration,
                    switchInCurve: Curves.easeOutCubic,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        for (final outgoing in previous)
                          IgnorePointer(
                            child: ExcludeSemantics(child: outgoing),
                          ),
                        ?current,
                      ],
                    ),
                    child: status,
                  ),
                  if (sources.isNotEmpty) ...[
                    if (status is _ServerStatus) const SizedBox(height: 18),
                    for (final language in const [
                      ServerLanguage.subtitled,
                      ServerLanguage.dubbed,
                      ServerLanguage.other,
                    ])
                      if (language != ServerLanguage.other ||
                          groups.containsKey(language))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 22),
                          child: _ServerSection(
                            label: language.label,
                            children: [
                              for (final source
                                  in groups[language] ??
                                      const <EpisodeVideoSource>[])
                                _ServerCard(
                                  key: ValueKey(source.id),
                                  source: source,
                                  latencyMs: latencyMs[source.id],
                                  unavailable: unresponsiveIds.contains(
                                    source.id,
                                  ),
                                  measuring: measuringLatency,
                                  selected: source.id == selectedSourceId,
                                  playWithAd: playWithAd,
                                  onTap: loadingAd
                                      ? null
                                      : () => onSelect(source),
                                ),
                            ],
                          ),
                        ),
                  ],
                  if (onOpenFile != null || onOpenLink != null) ...[
                    const SizedBox(height: 8),
                    const Divider(),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (onOpenFile != null)
                          TextButton.icon(
                            onPressed: loadingAd ? null : onOpenFile,
                            icon: const Icon(Icons.folder_open_outlined),
                            label: const Text('Abrir archivo'),
                          ),
                        if (onOpenLink != null)
                          TextButton.icon(
                            onPressed: loadingAd ? null : onOpenLink,
                            icon: const Icon(Icons.link_rounded),
                            label: const Text('Abrir enlace'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        if (!playWithAd || sources.isEmpty) return serverList;
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(padding, 8, padding, 0),
              child: Text(
                'Elige un servidor para ver un anuncio y empezar la reproducción.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(child: serverList),
          ],
        );
      },
    );
  }

  int _byLatency(EpisodeVideoSource a, EpisodeVideoSource b) {
    final first = latencyMs[a.id];
    final second = latencyMs[b.id];
    if (first != null && second != null) {
      final order = first.compareTo(second);
      if (order != 0) return order;
    } else if (first != null || second != null) {
      return first == null ? 1 : -1;
    }
    final firstFailed = unresponsiveIds.contains(a.id);
    final secondFailed = unresponsiveIds.contains(b.id);
    if (firstFailed != secondFailed) return firstFailed ? 1 : -1;
    final byName = a.server.toLowerCase().compareTo(b.server.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }
}

class _ServerSection extends StatelessWidget {
  const _ServerSection({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        if (children.isEmpty)
          Text(
            'Sin servidores disponibles en este idioma.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 10.0;
              final columns = constraints.maxWidth >= 900
                  ? 3
                  : constraints.maxWidth >= 540
                  ? 2
                  : 1;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final card in children)
                    SizedBox(width: width, child: card),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({
    required this.source,
    required this.latencyMs,
    required this.unavailable,
    required this.measuring,
    required this.selected,
    required this.playWithAd,
    required this.onTap,
    super.key,
  });

  final EpisodeVideoSource source;
  final int? latencyMs;
  final bool unavailable;
  final bool measuring;
  final bool selected;
  final bool playWithAd;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final details = [
      if (source.provider case final provider? when provider.isNotEmpty)
        provider,
      if (source.quality case final quality? when quality.isNotEmpty) quality,
    ].join(' · ');
    final border = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(13),
      side: BorderSide(
        color: selected ? colors.primary : colors.outlineVariant,
      ),
    );
    final card = Material(
      color: selected ? colors.primaryContainer : colors.surfaceContainer,
      shape: border,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: selected ? colors.onPrimaryContainer : colors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.server, style: theme.textTheme.titleSmall),
                    if (details.isNotEmpty)
                      Text(
                        details,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _LatencyBadge(
                    milliseconds: latencyMs,
                    unavailable: unavailable,
                    measuring: measuring,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return playWithAd
        ? Semantics(hint: 'Ver un anuncio antes del video', child: card)
        : card;
  }
}

class _LatencyBadge extends StatelessWidget {
  const _LatencyBadge({
    required this.milliseconds,
    required this.unavailable,
    required this.measuring,
  });

  final int? milliseconds;
  final bool unavailable;
  final bool measuring;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final neutral = theme.colorScheme.onSurfaceVariant;
    final danger = dark ? const Color(0xFFFFABA5) : const Color(0xFFA73935);
    final (label, icon, color) = switch (milliseconds) {
      final time? when time < 500 => (
        'Buena',
        Icons.signal_cellular_alt_rounded,
        dark ? const Color(0xFF8AE3B0) : const Color(0xFF1F6845),
      ),
      final time? when time < 1500 => (
        'Lenta',
        Icons.signal_cellular_alt_2_bar_rounded,
        dark ? const Color(0xFFFFCC80) : const Color(0xFF854800),
      ),
      _? => ('Muy lenta', Icons.signal_cellular_alt_1_bar_rounded, danger),
      _ when unavailable => ('Sin respuesta', Icons.link_off_rounded, danger),
      _ when measuring => ('Midiendo…', Icons.schedule_rounded, neutral),
      _ => ('Sin medición', Icons.horizontal_rule_rounded, neutral),
    };
    final time = milliseconds;
    final textStyle = theme.textTheme.labelSmall?.copyWith(
      color: color,
      fontWeight: FontWeight.w600,
    );

    return Semantics(
      excludeSemantics: true,
      label: time == null
          ? 'Tiempo de respuesta. $label'
          : 'Respuesta ${label.toLowerCase()}, $time milisegundos',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          border: Border.all(color: color.withValues(alpha: .22)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 4),
                  Flexible(child: Text(label, style: textStyle)),
                ],
              ),
              if (time != null)
                Text(
                  '$time ms',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerStatus extends StatelessWidget {
  const _ServerStatus({
    super.key,
    required this.message,
    this.loading = false,
    this.onRetry,
  });

  final String message;
  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final showSpinner = loading && !MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            if (showSpinner)
              SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeCap: StrokeCap.round,
                  strokeWidth: 2,
                  color: colors.primary,
                ),
              )
            else
              Icon(
                loading
                    ? Icons.hourglass_top_rounded
                    : Icons.info_outline_rounded,
                color: colors.onSurfaceVariant,
                size: 20,
              ),
            const SizedBox(width: 12),
            Expanded(child: Text(message)),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Reintentar')),
          ],
        ),
      ),
    );
  }
}
