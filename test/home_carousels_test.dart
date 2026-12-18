import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/features/catalog/catalog_page.dart';
import 'package:manu_anime/features/catalog/poster_carousel.dart';

void main() {
  testWidgets('home shelves expose more posters without the opening banner', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _HomeCatalog();
    Anime? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: CatalogView(
            section: CatalogSection.home,
            repository: repository,
            checkEpisodeSources: (_, _) =>
                throw StateError('Home does not scan for sources'),
            onOpenAnime: (anime) => opened = anime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tu próximo anime empieza aquí'), findsNothing);
    expect(find.text('Explorar catálogo'), findsNothing);
    expect(find.text('Ver calendario'), findsNothing);
    final shelves = find.byType(PosterCarousel);
    expect(shelves, findsNWidgets(2));
    expect(
      tester.widget<PosterCarousel>(shelves.first).itemWidth,
      closeTo(193, 1),
    );
    expect(find.text('Temporada 6').hitTestable(), findsNothing);

    final horizontalList = find.descendant(
      of: shelves.first,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(horizontalList).position;
    await tester.drag(
      horizontalList,
      const Offset(-300, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Temporada 6').hitTestable());
    expect(opened?.id, 6);
  });
}

class _HomeCatalog extends Fake implements CatalogRepository {
  @override
  Future<CatalogPage<Anime>> seasonal({int page = 1}) async =>
      _shelf(page, firstId: 1, title: 'Temporada');

  @override
  Future<CatalogPage<Anime>> popular({int page = 1}) async =>
      _shelf(page, firstId: 7, title: 'Popular');

  CatalogPage<Anime> _shelf(
    int page, {
    required int firstId,
    required String title,
  }) => CatalogPage(
    items: [
      for (var index = 1; index <= 6; index++)
        Anime(id: firstId + index - 1, title: '$title $index'),
    ],
    page: page,
    hasNextPage: false,
  );
}
