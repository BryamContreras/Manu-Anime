import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';
import 'package:manu_anime/features/catalog/continue_watching.dart';
import 'package:manu_anime/features/catalog/poster_carousel.dart';
import 'package:manu_anime/features/player/playback_store.dart';

void main() {
  testWidgets('shows the saved episode in a wide card and keeps progress', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final record = PlaybackRecord(
      key: 'anime:1:8',
      title: 'Una serie con un título bastante largo para la tarjeta',
      source: 'https://example.com/episode.mp4',
      posterUrl: 'https://example.com/series.jpg',
      position: const Duration(minutes: 6),
      duration: const Duration(minutes: 24),
      updatedAt: DateTime(2026),
    );
    final resumed = <PlaybackRecord>[];
    var requests = 0;
    Future<Episode> loadEpisode(int animeId, int number) async {
      expect((animeId, number), (1, 8));
      requests++;
      return Episode(
        id: number,
        number: number,
        title: 'Episodio 8',
        thumbnailUrl: 'https://example.com/episode.jpg',
      );
    }

    final records = Future.value([record]);
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, state) {
              rebuild = state;
              return ContinueWatching(
                recent: records,
                onResume: resumed.add,
                loadEpisode: loadEpisode,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = tester.widget<CatalogPosterCard>(
      find.byType(CatalogPosterCard),
    );
    expect(card.title, record.title);
    expect(card.subtitle, 'Episodio 8');
    expect(card.posterUrl, 'https://example.com/episode.jpg');
    expect(card.fallbackPosterUrl, record.posterUrl);
    final artwork = find.byType(AnimeArtwork).first;
    final cover = tester.getSize(artwork);
    expect(cover.width, 222);
    expect(cover.width / cover.height, closeTo(16 / 9, .001));
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, .25);
    expect(progress.semanticsValue, '25%');

    rebuild(() {});
    await tester.pumpAndSettle();
    expect(requests, 1);
    await tester.tapAt(tester.getCenter(artwork));
    expect(resumed, [record]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows one latest episode per series, up to twelve entries', (
    tester,
  ) async {
    PlaybackRecord record(String key, String title, int minute) =>
        PlaybackRecord(
          key: key,
          title: title,
          source: 'https://example.com/episode.mp4',
          position: const Duration(minutes: 6),
          duration: const Duration(minutes: 24),
          updatedAt: DateTime(2026, 12, 1, 0, minute),
        );
    final records = [
      record('anime:1:8', 'Serie reciente', 30),
      record('anime:1:7', 'Serie reciente', 29),
      record('manual-1', 'Video', 28),
      record('manual-2', 'Video', 27),
      for (var i = 2; i <= 16; i++) record('anime:$i:1', 'Serie $i', 27 - i),
    ];
    final resumed = <PlaybackRecord>[];
    final thumbnailRequests = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContinueWatching(
            recent: Future.value(records),
            onResume: resumed.add,
            loadEpisode: (animeId, episode) async {
              thumbnailRequests.add((animeId, episode));
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<PosterCarousel>(find.byType(PosterCarousel)).itemCount,
      12,
    );
    final cards = tester.widgetList<CatalogPosterCard>(
      find.byType(CatalogPosterCard),
    );
    final latest = cards.singleWhere((card) => card.title == 'Serie reciente');
    expect(latest.subtitle, 'Episodio 8');
    expect(cards.where((card) => card.title == 'Video'), hasLength(2));
    expect(thumbnailRequests, contains((1, 8)));
    expect(thumbnailRequests, isNot(contains((1, 7))));
    expect(thumbnailRequests.length, lessThan(10));
    await tester.tapAt(tester.getCenter(find.byType(AnimeArtwork).first));
    expect(resumed.single, records.first);

    final controller = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<CatalogPosterCard>(find.byType(CatalogPosterCard))
          .last
          .title,
      'Serie 10',
    );
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      thumbnailRequests.where((request) => request == (1, 8)),
      hasLength(1),
    );
  });

  testWidgets('hides the whole series until a newly watched episode returns', (
    tester,
  ) async {
    PlaybackRecord episode(int number, int minute) => PlaybackRecord(
      key: 'anime:8:$number',
      title: 'Serie para quitar',
      source: 'https://example.com/episode.mp4',
      position: const Duration(minutes: 2),
      duration: const Duration(minutes: 24),
      updatedAt: DateTime(2026, 12, 18, 9, minute),
    );
    final latest = episode(3, 5);
    final older = episode(2, 3);
    final removal = Completer<void>();
    final reloading = Completer<List<PlaybackRecord>>();
    final removed = <PlaybackRecord>[];
    final resumed = <PlaybackRecord>[];
    var recent = Future.value([latest, older]);
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return ContinueWatching(
                recent: recent,
                onResume: resumed.add,
                onRemove: (record) async {
                  removed.add(record);
                  await removal.future;
                  rebuild(() {
                    recent = reloading.future;
                  });
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip('Quitar Serie para quitar de Continuar viendo'),
    );
    await tester.pumpAndSettle();
    expect(removed, [latest]);
    expect(resumed, isEmpty);
    expect(find.byType(CatalogPosterCard), findsNothing);

    removal.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CatalogPosterCard), findsNothing);
    reloading.complete([]);
    await tester.pumpAndSettle();
    expect(find.byType(CatalogPosterCard), findsNothing);

    rebuild(() {
      recent = Future.value([episode(2, 7)]);
    });
    await tester.pumpAndSettle();
    expect(find.byType(CatalogPosterCard), findsOneWidget);
    expect(find.text('Episodio 2'), findsOneWidget);
  });
}
