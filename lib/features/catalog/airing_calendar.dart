import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/catalog.dart';
import '../appearance/glass_popups.dart';
import 'catalog_availability.dart';
import 'catalog_widgets.dart';
import 'poster_carousel.dart';

typedef _AiringKey = (int, int, DateTime);
typedef _SourceKey = (_AiringKey, int);
typedef _DailySchedule = ({
  DateTime day,
  List<ScheduleItem> items,
  bool failed,
});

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
  final _dayRequests = <DateTime, Future<_DailySchedule>>{};
  late DateTime _checkedAt;
  late DateTime _weekStart;
  DateTime? _day;
  late Future<List<_DailySchedule>> _results;

  @override
  void initState() {
    super.initState();
    _checkedAt = DateTime.now();
    _weekStart = DateUtils.dateOnly(_checkedAt);
    _loadSelection();
  }

  @override
  void didUpdateWidget(AiringCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository != oldWidget.repository) {
      _dayRequests.clear();
      _availability.reset();
      _loadSelection();
    } else if (widget.checkEpisodeSources != oldWidget.checkEpisodeSources) {
      _availability.reset();
      _scan();
    } else if (widget.active != oldWidget.active) {
      if (!widget.active) {
        _availability.pause();
      } else if (DateUtils.isSameDay(_weekStart, DateTime.now())) {
        _scan();
      } else {
        _loadSelection(refresh: true);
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

  void _selectDay(DateTime? day) {
    if (day == _day) return;
    setState(() {
      _day = day;
      _loadSelection();
    });
  }

  void _loadSelection({bool refresh = false}) {
    if (refresh) {
      final previousStart = _weekStart;
      _weekStart = DateUtils.dateOnly(DateTime.now());
      if (_day case final day?
          when day == previousStart ||
              day.isBefore(_weekStart) ||
              !day.isBefore(_dateAt(7))) {
        _day = _weekStart;
      }
      _dayRequests.clear();
      _availability.reset();
    }
    final days = _day == null
        ? List.generate(7, _dateAt, growable: false)
        : [_day!];
    final repository = widget.repository;
    _results = Future.wait([
      for (final (index, day) in days.indexed)
        _dayRequests.putIfAbsent(
          day,
          () => _loadDay(repository, day, refresh: refresh && index == 0),
        ),
    ]);
    _scan();
  }

  Future<_DailySchedule> _loadDay(
    CatalogRepository repository,
    DateTime day, {
    required bool refresh,
  }) async {
    final items = <ScheduleItem>[];
    try {
      var page = await repository.schedule(day: day, refresh: refresh);
      items.addAll(page.items);
      while (page.hasNextPage) {
        page = await repository.schedule(day: day, page: page.page + 1);
        items.addAll(page.items);
      }
    } on Exception {
      return (day: day, items: items, failed: true);
    }
    return (day: day, items: items, failed: false);
  }

  void _retryDay(DateTime day) => setState(() {
    _dayRequests.remove(day);
    _loadSelection();
  });

  _SourceKey _sourceKey(ScheduleItem item, DateTime at) => (
    _airingKey(item),
    item.airing.date.isAfter(at) ? 1 : item.airing.episode,
  );

  Iterable<CatalogSourceCandidate<_SourceKey>> _candidates(
    List<_DailySchedule> days,
    DateTime at,
  ) sync* {
    for (final day in days) {
      for (final item in day.items) {
        final anime = item.anime;
        if (anime == null || anime.status == AnimeStatus.upcoming) continue;
        final key = _sourceKey(item, at);
        yield (key: key, anime: anime, episode: key.$2);
      }
    }
  }

  void _scan({bool retry = false}) {
    if (!widget.active) return;
    final now = _checkedAt = DateTime.now();
    unawaited(
      _availability.scan(
        _results.then((days) => _candidates(days, now)),
        check: widget.checkEpisodeSources,
        onChanged: () {
          if (mounted) setState(() {});
        },
        retry: retry,
        retainOtherResults: true,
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
    return FutureBuilder<List<_DailySchedule>>(
      future: _results,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final results = loading
            ? const <_DailySchedule>[]
            : snapshot.data ?? [];
        final failed =
            results.isNotEmpty &&
            results.every((day) => day.failed && day.items.isEmpty);
        final retrySources =
            !_availability.checking &&
            _candidates(
              results,
              _checkedAt,
            ).any((candidate) => _availability.isUnverified(candidate.key));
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
                  onPressed: loading
                      ? null
                      : () => setState(() => _loadSelection(refresh: true)),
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
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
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
                    (null, 'Toda la semana'),
                    for (var index = 0; index < 7; index++)
                      (
                        _dateAt(index),
                        index == 0
                            ? 'Hoy · ${dates.formatMediumDate(_dateAt(index))}'
                            : dates.formatMediumDate(_dateAt(index)),
                      ),
                  ],
                  onChanged: _selectDay,
                ),
              ),
            ),
            const SizedBox(height: 24),
            if (loading)
              const LinearProgressIndicator(
                semanticsLabel: 'Cargando emisiones',
              )
            else if (snapshot.hasError || failed)
              CatalogError(
                message: 'No se pudo consultar el calendario.',
                onRetry: () => setState(() => _loadSelection(refresh: true)),
              )
            else ...[
              if (_availability.checking) const CatalogSourceProgress(),
              if (retrySources)
                Align(
                  alignment: Alignment.centerRight,
                  child: CatalogSourceRetry(
                    onPressed: () => setState(() => _scan(retry: true)),
                  ),
                ),
              for (final result in results) _daySection(context, result),
              if (_day == null &&
                  !_availability.checking &&
                  !retrySources &&
                  !results.any((day) => day.failed) &&
                  !_candidates(results, _checkedAt).any(
                    (candidate) =>
                        _availability.providersFor(candidate.key).isNotEmpty,
                  ))
                const Text(
                  'Sin emisiones con servidores compatibles esta semana.',
                ),
            ],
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

  Widget _daySection(BuildContext context, _DailySchedule result) {
    final theme = Theme.of(context);
    final dates = MaterialLocalizations.of(context);
    final visibleItems = [
      for (final item in result.items)
        if (_availability.providersFor(_sourceKey(item, _checkedAt)).isNotEmpty)
          item,
    ];
    if (visibleItems.isEmpty &&
        !result.failed &&
        (_day == null || _availability.checking)) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: ValueKey(result.day),
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (visibleItems.isNotEmpty) ...[
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 12,
              overflowSpacing: 4,
              children: [
                Text(
                  dates.formatFullDate(result.day),
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  visibleItems.length == 1
                      ? '1 emisión'
                      : '${visibleItems.length} emisiones',
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _AiringShelf(items: visibleItems, onOpenAnime: widget.onOpenAnime),
          ],
          if (result.failed)
            CatalogError(
              message:
                  'No se pudieron cargar todas las emisiones del '
                  '${dates.formatFullDate(result.day)}.',
              onRetry: () => _retryDay(result.day),
            )
          else if (result.items.isEmpty ||
              (visibleItems.isEmpty && !_availability.checking))
            Text(
              result.items.isEmpty
                  ? 'Sin emisiones programadas.'
                  : result.items.any(
                      (item) => _availability.isUnverified(
                        _sourceKey(item, _checkedAt),
                      ),
                    )
                  ? 'No se pudo confirmar la disponibilidad de las emisiones.'
                  : 'Sin emisiones con servidores compatibles.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _AiringShelf extends StatelessWidget {
  const _AiringShelf({required this.items, required this.onOpenAnime});

  final List<ScheduleItem> items;
  final ValueChanged<Anime> onOpenAnime;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = CatalogPosterCard.shelfWidth(constraints.maxWidth);
        return PosterCarousel(
          height: CatalogPosterCard.compactHeight(context, width),
          itemWidth: width,
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return _AiringCard(
              key: ValueKey(_airingKey(item)),
              item: item,
              onOpenAnime: onOpenAnime,
            );
          },
        );
      },
    );
  }
}

class _AiringCard extends StatelessWidget {
  const _AiringCard({required this.item, required this.onOpenAnime, super.key});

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
