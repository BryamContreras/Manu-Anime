import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/episode_sources.dart';
import 'package:manu_anime/features/catalog/airing_calendar.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';
import 'package:manu_anime/features/catalog/poster_carousel.dart';

const _longTitle =
    'Una serie programada con un título largo para el calendario';
const _available = EpisodeSourceAvailability(
  sources: [],
  unresponsiveProviders: {},
  matchedProviders: {'Proveedor de prueba'},
);

Future<EpisodeSourceAvailability> _checkAvailable(Anime _, int _) async =>
    _available;

Finder _option(Finder title) => find.ancestor(
  of: title,
  matching: find.byWidgetPredicate((widget) => widget is CheckedPopupMenuItem),
);

class _CalendarRepository extends Fake implements CatalogRepository {
  static const count = 9;
  final calls = <(DateTime, int, bool)>[];
  final today = DateUtils.dateOnly(DateTime.now());

  @override
  Future<SchedulePage> schedule({
    required DateTime day,
    int page = 1,
    bool refresh = false,
  }) async {
    calls.add((day, page, refresh));
    final dayIndex = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    final first = page == 1 ? 1 : 7;
    final last = page == 1 ? 6 : count;
    return SchedulePage(
      page: page,
      hasNextPage: page == 1,
      total: count,
      items: [
        for (var i = first; i <= last; i++)
          (
            airing: (
              taizenId: dayIndex * 100 + i,
              kitsuId: i == 2 ? null : i,
              episode: i + 4,
              title: i == 3 ? _longTitle : 'Serie programada $i',
              posterUrl: null,
              date: day.add(Duration(hours: i + 12)),
            ),
            anime: i == 2
                ? null
                : Anime(
                    id: dayIndex * 100 + i,
                    title: dayIndex == 0 && i == 3
                        ? _longTitle
                        : dayIndex == 0
                        ? 'Serie programada $i'
                        : 'Día $dayIndex, serie $i',
                  ),
          ),
      ],
    );
  }
}

void main() {
  testWidgets('shows a week of responsive scrollable shelves and filters it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final opened = <Anime>[];
    final repository = _CalendarRepository();
    final checked = <(int, int)>[];
    Future<EpisodeSourceAvailability> check(Anime anime, int episode) async {
      checked.add((anime.id, episode));
      return _available;
    }

    final app = MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AiringCalendar(
            repository: repository,
            onOpenAnime: opened.add,
            checkEpisodeSources: check,
          ),
        ),
      ),
    );
    for (final width in [320.0, 850.0, 1180.0]) {
      tester.view.physicalSize = Size(width, 1000);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();

      final shelves = find.byType(PosterCarousel);
      expect(shelves, findsNWidgets(7));
      expect(find.text('Toda la semana'), findsOneWidget);
      const available = _CalendarRepository.count - 1;
      expect(tester.widget<PosterCarousel>(shelves.first).itemCount, available);
      final artwork = find.descendant(
        of: shelves.first,
        matching: find.byType(AnimeArtwork),
      );
      final cover = tester.getSize(artwork.first);
      expect(cover.width, inInclusiveRange(150, 200));
      expect(cover.aspectRatio, closeTo(.70, .015));
      final badge = find.byType(CatalogPosterBadge).first;
      expect(
        tester.getRect(artwork.first).contains(tester.getCenter(badge)),
        isTrue,
      );
      final title = tester.getRect(find.text('Serie programada 1'));
      expect(title.top, greaterThan(tester.getRect(artwork.first).bottom));
      expect(find.text('8 emisiones'), findsNWidgets(7));
      expect(find.text('Serie programada 2'), findsNothing);
      expect(find.text('Datos de Taizen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Serie programada 1'));
    expect(opened.single.id, 1);

    final shelf = find.byType(PosterCarousel).first;
    final list = find.descendant(of: shelf, matching: find.byType(ListView));
    final scroll = tester.widget<ListView>(list).controller!;
    await tester.drag(list, const Offset(-325, 0));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));

    await tester.tap(find.text('Toda la semana'));
    await tester.pumpAndSettle();
    await tester.tap(_option(find.textContaining('Hoy · ')));
    await tester.pumpAndSettle();
    expect(find.byType(PosterCarousel), findsOneWidget);
    expect(find.text('8 emisiones'), findsOneWidget);
    expect(find.text('Día 1, serie 1'), findsNothing);

    final l10n = MaterialLocalizations.of(
      tester.element(find.byType(AiringCalendar)),
    );
    final tomorrow = DateUtils.addDaysToDate(repository.today, 1);
    await tester.tap(find.textContaining('Hoy · '));
    await tester.pumpAndSettle();
    await tester.tap(_option(find.text(l10n.formatMediumDate(tomorrow))));
    await tester.pumpAndSettle();
    expect(find.text('Día 1, serie 1'), findsOneWidget);
    expect(find.text('Serie programada 1'), findsNothing);

    await tester.tap(find.text(l10n.formatMediumDate(tomorrow)));
    await tester.pumpAndSettle();
    await tester.tap(_option(find.text('Toda la semana')));
    await tester.pumpAndSettle();
    expect(find.byType(PosterCarousel), findsNWidgets(7));
    expect(repository.calls, hasLength(14));
    expect(checked, hasLength(7 * 8));
  });

  testWidgets('prioritizes the selected day and pauses hidden source checks', (
    tester,
  ) async {
    final repository = _CalendarRepository();
    final checks = <(int, Completer<EpisodeSourceAvailability>)>[];
    Future<EpisodeSourceAvailability> check(Anime anime, int episode) {
      final result = Completer<EpisodeSourceAvailability>();
      checks.add((anime.id, result));
      return result.future;
    }

    Future<void> show({required bool active}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiringCalendar(
              repository: repository,
              onOpenAnime: (_) {},
              checkEpisodeSources: check,
              active: active,
            ),
          ),
        ),
      ),
    );

    await show(active: true);
    await tester.pump();
    expect(checks.map((call) => call.$1), [1, 3]);
    final l10n = MaterialLocalizations.of(
      tester.element(find.byType(AiringCalendar)),
    );
    final tomorrow = DateUtils.addDaysToDate(repository.today, 1);
    expect(find.text(l10n.formatFullDate(repository.today)), findsNothing);
    expect(find.text(l10n.formatFullDate(tomorrow)), findsNothing);
    await tester.tap(find.text('Toda la semana'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(_option(find.text(l10n.formatMediumDate(tomorrow))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(checks, hasLength(2));

    for (final check in checks.take(2)) {
      check.$2.complete(_available);
    }
    await tester.pump();
    expect(checks.map((call) => call.$1), [1, 3, 101, 103]);
    expect(find.text(l10n.formatFullDate(tomorrow)), findsNothing);

    await show(active: false);
    for (final check in checks.skip(2)) {
      check.$2.complete(_available);
    }
    await tester.pumpAndSettle();
    expect(checks, hasLength(4));
  });

  testWidgets('lets a compact card grow for larger text', (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: AiringCalendar(
                repository: _CalendarRepository(),
                onOpenAnime: (_) {},
                checkEpisodeSources: _checkAvailable,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final titleFinder = find.text(_longTitle);
    final card = find.ancestor(
      of: titleFinder,
      matching: find.byType(CatalogPosterCard),
    );
    final title = tester.getRect(titleFinder);
    final episode = tester.getRect(
      find.descendant(of: card, matching: find.text('Episodio 7')),
    );
    expect(title.bottom, lessThan(episode.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('verifies aired episodes and retries unavailable providers', (
    tester,
  ) async {
    final checked = <(int, int)>[];
    var failed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiringCalendar(
              repository: _MixedCalendarRepository(),
              onOpenAnime: (_) {},
              checkEpisodeSources: (anime, episode) async {
                checked.add((anime.id, episode));
                if (anime.id == 1 && !failed) {
                  failed = true;
                  return const EpisodeSourceAvailability(
                    sources: [],
                    unresponsiveProviders: {'Proveedor de prueba'},
                  );
                }
                return _available;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(checked, [(1, 8), (2, 1)]);
    expect(find.text('Ya emitida'), findsNothing);
    expect(find.text('Próxima emisión'), findsOneWidget);
    expect(find.text('Serie sin estrenar'), findsNothing);
    expect(find.text('Sin ficha'), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    await tester.tap(find.text('Reintentar servidores'));
    await tester.pumpAndSettle();

    expect(checked, [(1, 8), (2, 1), (1, 8)]);
    expect(find.text('Ya emitida'), findsOneWidget);
    expect(find.text('Reintentar servidores'), findsNothing);
  });
}

class _MixedCalendarRepository extends Fake implements CatalogRepository {
  @override
  Future<SchedulePage> schedule({
    required DateTime day,
    int page = 1,
    bool refresh = false,
  }) async {
    final now = DateTime.now();
    if (!DateUtils.isSameDay(day, now)) {
      return const SchedulePage(
        items: [],
        page: 1,
        hasNextPage: false,
        total: 0,
      );
    }
    const titles = [
      'Ya emitida',
      'Próxima emisión',
      'Serie sin estrenar',
      'Sin ficha',
    ];
    return SchedulePage(
      page: page,
      hasNextPage: false,
      total: titles.length,
      items: [
        for (final (index, title) in titles.indexed)
          (
            airing: (
              taizenId: index + 1,
              kitsuId: index == 3 ? null : index + 1,
              episode: index < 2 ? 8 + index : 1,
              title: title,
              posterUrl: null,
              date: now.add(Duration(minutes: index == 0 ? -10 : 10)),
            ),
            anime: index == 3
                ? null
                : Anime(
                    id: index + 1,
                    title: title,
                    status: index == 2
                        ? AnimeStatus.upcoming
                        : AnimeStatus.airing,
                  ),
          ),
      ],
    );
  }
}
