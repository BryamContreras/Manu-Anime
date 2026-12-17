import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';
import 'package:manu_anime/features/catalog/continue_watching.dart';
import 'package:manu_anime/features/catalog/poster_carousel.dart';
import 'package:manu_anime/features/player/playback_store.dart';

void main() {
  testWidgets('keeps progress and resumes from a compact portrait card', (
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
      position: const Duration(minutes: 6),
      duration: const Duration(minutes: 24),
      updatedAt: DateTime(2026),
    );
    final resumed = <PlaybackRecord>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: ContinueWatching(
            recent: Future.value([record]),
            onResume: resumed.add,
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
    final cover = tester.getSize(find.byType(AnimeArtwork));
    expect(cover.width, 112);
    expect(cover.height, greaterThan(cover.width));
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, .25);
    expect(progress.semanticsValue, '25%');

    await tester.tapAt(tester.getCenter(find.byType(AnimeArtwork)));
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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContinueWatching(
            recent: Future.value(records),
            onResume: resumed.add,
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
  });
}
