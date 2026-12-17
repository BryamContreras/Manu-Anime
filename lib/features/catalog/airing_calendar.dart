import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/catalog.dart';
import '../appearance/glass_popups.dart';
import 'catalog_availability.dart';
import 'catalog_widgets.dart';

typedef _AiringKey = (int, int, DateTime);
typedef _SourceKey = (_AiringKey, int);

_AiringKey _airingKey(ScheduleItem item) =>
    (item.airing.taizenId, item.airing.episode, item.airing.date);

class AiringCalendar extends StatefulWidget {
  const AiringCalendar({
    required this.repository,
    required this.onOpenAnime,
    required this.checkEpisodeSources,
    this.active = true,
    super.key,
  });

  final CatalogRepository repository;
  final ValueChanged<Anime> onOpenAnime;
  final CheckCatalogEpisode checkEpisodeSources;
  final bool active;

  @override
  State<AiringCalendar> createState() => _AiringCalendarState();
}

class _AiringCalendarState extends State<AiringCalendar> {
  final _availability = CatalogAvailability<_SourceKey>();
  late DateTime _checkedAt;
  late DateTime _weekStart;
  late DateTime _day;
  late Future<SchedulePage> _results;
  int _page = 1;

  @override
  void initState() {
    super.initState();
    _checkedAt = DateTime.now();
    _weekStart = _day = DateUtils.dateOnly(_checkedAt);
    _results = widget.repository.schedule(day: _day);
    _scan();
  }

  @override
  void didUpdateWidget(AiringCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository != oldWidget.repository) {
      _availability.reset();
      _results = widget.repository.schedule(day: _day, page: _page);
      _scan();
    } else if (widget.checkEpisodeSources != oldWidget.checkEpisodeSources) {
      _availability.reset();
      _scan();
    } else if (widget.active != oldWidget.active) {
      if (widget.active) {
        _scan();
      } else {
        _availability.pause();
      }
    }
  }

  @override
  void dispose() {
    _availability.pause();
    super.dispose();
  }

  DateTime _dateAt(int index) =>
      DateTime(_weekStart.year, _weekStart.month, _weekStart.day + index);

  void _load({DateTime? day, int page = 1, bool refresh = false}) {
    setState(() {
      if (refresh) _weekStart = DateUtils.dateOnly(DateTime.now());
      final nextDay = day ?? _day;
      final outsideWeek =
          nextDay.isBefore(_weekStart) || !nextDay.isBefore(_dateAt(7));
      _day = outsideWeek ? _weekStart : nextDay;
      _page = outsideWeek ? 1 : page;
      _results = widget.repository.schedule(
        day: _day,
        page: _page,
        refresh: refresh,
      );
      _availability.reset();
      _scan();
    });
  }

  _SourceKey _sourceKey(ScheduleItem item, DateTime at) => (
    _airingKey(item),
    item.airing.date.isAfter(at) ? 1 : item.airing.episode,
  );

  Iterable<CatalogSourceCandidate<_SourceKey>> _candidates(
    SchedulePage page,
    DateTime at,
  ) sync* {
    for (final item in page.items) {
      final anime = item.anime;
      if (anime == null || anime.status == AnimeStatus.upcoming) continue;
      final key = _sourceKey(item, at);
      yield (key: key, anime: anime, episode: key.$2);
    }
  }

  void _scan({bool retry = false}) {
    if (!widget.active) return;
    final now = _checkedAt = DateTime.now();
    unawaited(
      _availability.scan(
        _results.then((page) => _candidates(page, now)),
        check: widget.checkEpisodeSources,
        onChanged: () {
          if (mounted) setState(() {});
        },
        retry: retry,
      ),
    );
  }

  Future<void> _openCredit() async {
    try {
      if (await launchUrl(
        Uri.https('taizen.moe'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // The system browser may be unavailable.
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No se pudo abrir Taizen.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dates = MaterialLocalizations.of(context);
    return FutureBuilder<SchedulePage>(
      future: _results,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final result = snapshot.data;
        final checking = _availability.checking;
        final visibleItems = [
          for (final item in result?.items ?? const <ScheduleItem>[])
            if (_availability
                .providersFor(_sourceKey(item, _checkedAt))
                .isNotEmpty)
              item,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Calendario',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                IconButton.outlined(
                  tooltip: 'Actualizar calendario',
                  onPressed: loading ? null : () => _load(refresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Horarios de emisión en tu hora local.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: GlassSelect<DateTime>(
                value: _day,
                label: 'Día de emisión',
                decoration: const InputDecoration(
                  labelText: 'Día de emisión',
                  prefixIcon: Icon(Icons.calendar_month_rounded),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                options: [
                  for (var index = 0; index < 7; index++)
                    (
                      _dateAt(index),
                      index == 0
                          ? 'Hoy · ${dates.formatMediumDate(_dateAt(index))}'
                          : dates.formatMediumDate(_dateAt(index)),
                    ),
                ],
                onChanged: loading
                    ? null
                    : (value) {
                        if (value != null) _load(day: value);
                      },
              ),
            ),
            const SizedBox(height: 24),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 12,
              overflowSpacing: 4,
              children: [
                Text(
                  dates.formatFullDate(_day),
                  style: theme.textTheme.titleLarge,
                ),
                if (visibleItems.isNotEmpty)
                  Text(
                    visibleItems.length == 1
                        ? '1 emisión'
                        : '${visibleItems.length} emisiones',
                    style: theme.textTheme.labelMedium,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (!loading && checking) const CatalogSourceProgress(),
            AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              child: loading
                  ? const Padding(
                      key: ValueKey('loading'),
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: LinearProgressIndicator(
                        semanticsLabel: 'Cargando emisiones',
                      ),
                    )
                  : snapshot.hasError
                  ? CatalogError(
                      key: const ValueKey('error'),
                      message: 'No se pudo consultar el calendario.',
                      onRetry: () => _load(page: _page, refresh: true),
                    )
                  : visibleItems.isNotEmpty
                  ? _AiringList(
                      key: ValueKey((_day, _page)),
                      items: visibleItems,
                      onOpenAnime: widget.onOpenAnime,
                    )
                  : checking
                  ? const SizedBox.shrink()
                  : Padding(
                      key: const ValueKey('empty'),
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        result == null || result.items.isEmpty
                            ? 'Aún no hay emisiones programadas para esta fecha.'
                            : _availability.hasUnverified
                            ? 'No se pudo confirmar la disponibilidad de las emisiones.'
                            : 'No se encontraron emisiones con servidores compatibles en esta página.',
                        textAlign: TextAlign.center,
                      ),
                    ),
            ),
            if (!checking && _availability.hasUnverified)
              Align(
                alignment: Alignment.center,
                child: CatalogSourceRetry(
                  onPressed: () => setState(() => _scan(retry: true)),
                ),
              ),
            if (!loading && result != null && (_page > 1 || result.hasNextPage))
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton.outlined(
                      tooltip: 'Página anterior',
                      onPressed: _page > 1
                          ? () => _load(page: _page - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text('Página $_page'),
                    ),
                    IconButton.outlined(
                      tooltip: 'Página siguiente',
                      onPressed: result.hasNextPage
                          ? () => _load(page: _page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _openCredit,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Datos de Taizen'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AiringList extends StatelessWidget {
  const _AiringList({
    required this.items,
    required this.onOpenAnime,
    super.key,
  });

  final List<ScheduleItem> items;
  final ValueChanged<Anime> onOpenAnime;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final compactScreen = constraints.maxWidth < 480;
        final preferredWidth = compactScreen ? 102.0 : 126.0;
        final maxWidth = compactScreen ? 136.0 : 150.0;
        final columns = ((constraints.maxWidth + gap) / (preferredWidth + gap))
            .floor()
            .clamp(1, items.length);
        final fittedWidth =
            (constraints.maxWidth - (columns - 1) * gap) / columns;
        final width = fittedWidth.clamp(0.0, maxWidth);
        return SizedBox(
          width: constraints.maxWidth,
          child: Wrap(
            spacing: gap,
            runSpacing: 18,
            children: [
              for (final item in items)
                SizedBox(
                  key: ValueKey(_airingKey(item)),
                  width: width,
                  child: _AiringCard(item: item, onOpenAnime: onOpenAnime),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _AiringCard extends StatelessWidget {
  const _AiringCard({required this.item, required this.onOpenAnime});

  final ScheduleItem item;
  final ValueChanged<Anime> onOpenAnime;

  @override
  Widget build(BuildContext context) {
    final anime = item.anime!;
    final airing = item.airing;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(airing.date.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return CatalogPosterCard(
      title: anime.title,
      posterUrl: anime.posterUrl ?? airing.posterUrl,
      subtitle: 'Episodio ${airing.episode}',
      compact: true,
      onTap: () => onOpenAnime(anime),
      posterOverlays: [
        Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: CatalogPosterBadge(child: Text(time)),
            ),
          ),
        ),
      ],
    );
  }
}
