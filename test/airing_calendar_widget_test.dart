import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/episode_sources.dart';
import 'package:manu_anime/features/catalog/airing_calendar.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';

const _longTitle =
    'Una serie programada con un título largo para el calendario';
const _available = EpisodeSourceAvailability(
  sources: [],
  unresponsiveProviders: {},
  matchedProviders: {'Proveedor de prueba'},
);

Future<EpisodeSourceAvailability> _checkAvailable(Anime _, int _) async =>
    _available;

class _CalendarRepository extends Fake implements CatalogRepository {
  static const count = 9;

  @override
  Future<SchedulePage> schedule({
    required DateTime day,
    int page = 1,
    bool refresh = false,
  }) async {
    return SchedulePage(
      page: page,
      hasNextPage: false,
      total: count,
      items: [
        for (var i = 1; i <= count; i++)
          (
            airing: (
              taizenId: i,
              kitsuId: i == 2 ? null : i,
              episode: i + 4,
              title: i == 3 ? _longTitle : 'Serie programada $i',
              posterUrl: null,
              date: day.add(Duration(hours: i + 12)),
            ),
            anime: i == 2
                ? null
                : Anime(
                    id: i,
                    title: i == 3 ? _longTitle : 'Serie programada $i',
                  ),
          ),
      ],
    );
  }
}

void main() {
  testWidgets('uses compact portrait covers in responsive columns', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final opened = <Anime>[];
    final repository = _CalendarRepository();
    for (final (width, columns) in [(320.0, 2), (850.0, 6), (1180.0, 8)]) {
      tester.view.physicalSize = Size(width, 1000);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiringCalendar(
                repository: repository,
                onOpenAnime: opened.add,
                checkEpisodeSources: _checkAvailable,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final artwork = find.byType(AnimeArtwork);
      const visible = _CalendarRepository.count - 1;
      expect(artwork, findsNWidgets(visible));
      final firstRowTop = tester.getTopLeft(artwork.first).dy;
      final firstRow = [
        for (var i = 0; i < visible; i++)
          if (tester.getTopLeft(artwork.at(i)).dy == firstRowTop) artwork.at(i),
      ];
      expect(firstRow, hasLength(columns));
      final cover = tester.getSize(artwork.first);
      expect(cover.width, inInclusiveRange(100, 150));
      expect(cover.aspectRatio, closeTo(.70, .015));
      final card = find.byType(CatalogPosterCard).first;
      final badge = find.byType(CatalogPosterBadge).first;
      expect(
        tester.getRect(artwork.first).contains(tester.getCenter(badge)),
        isTrue,
      );
      final title = tester.getRect(find.text('Serie programada 1'));
      expect(title.top, greaterThan(tester.getRect(artwork.first).bottom));
      expect(tester.getSize(card).height, lessThan(275));
      expect(find.text('8 emisiones'), findsOneWidget);
      expect(find.text('Serie programada 2'), findsNothing);
      expect(find.text('Datos de Taizen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Serie programada 1'));
    expect(opened.single.id, 1);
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

    final title = tester.getRect(find.text(_longTitle));
    final episode = tester.getRect(find.text('Episodio 7'));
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
