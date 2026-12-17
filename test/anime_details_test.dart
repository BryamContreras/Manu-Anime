import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/synopsis_translator.dart';
import 'package:manu_anime/features/catalog/anime_details.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';

const _plainText =
    'Dos mundos & un secreto. Esta es la historia de una chica que vive '
    'en una ciudad junto al mar y descubre un camino escondido.\n\n'
    'Una noche se encuentra con alguien que le cuenta cómo empezó todo.';

const _anime = Anime(
  id: 627,
  title: 'La ciudad junto al mar',
  format: AnimeFormat.tv,
  synopsis:
      '<b>Dos mundos &amp; un secreto.</b> Esta es la historia de una chica '
      'que vive en una ciudad junto al mar y descubre un camino escondido.<br>'
      '<br>Una noche se encuentra con alguien que le cuenta cómo empezó todo.'
      '<script>texto que no debe verse</script>',
  genres: [AnimeGenre(1, 'Acción'), AnimeGenre(2, 'Drama')],
);

const _firstEpisode = Episode(
  id: 21,
  number: 1,
  title: 'El nombre interno del episodio',
  lengthMinutes: 23,
);

const _secondEpisode = Episode(
  id: 22,
  number: 2,
  title: 'El nombre interno del segundo episodio',
  lengthMinutes: 82,
);

class _DetailsRepository extends Fake implements CatalogRepository {
  _DetailsRepository([this.anime = _anime]);

  final Anime anime;
  final requests = <(int, bool)>[];

  @override
  Future<Anime> detail(int animeId) async => anime;

  @override
  Future<EpisodePage> episodes(
    int animeId, {
    int page = 1,
    bool refresh = false,
  }) async {
    requests.add((page, refresh));
    return EpisodePage(
      items: page == 1
          ? const [_firstEpisode, _secondEpisode]
          : const [
              Episode(
                id: 23,
                number: 3,
                title: 'El último episodio',
                lengthMinutes: 22,
              ),
            ],
      page: page,
      hasNextPage: page == 1,
      source: 'AniZip',
      latest: _secondEpisode,
    );
  }
}

class _Translator extends Fake implements SynopsisTranslator {
  final requests = <String>[];

  @override
  Future<String> translate(String value) async {
    requests.add(value);
    return 'Una traducción de la sinopsis. $value';
  }
}

void main() {
  Future<void> render(
    WidgetTester tester, {
    required double width,
    required _DetailsRepository repository,
    _Translator? translator,
    List<int>? played,
    List<Episode>? downloaded,
  }) async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: AnimeDetails(
          anime: repository.anime,
          repository: repository,
          translator: translator ?? _Translator(),
          onBack: () {},
          onPlay:
              (
                _,
                number, {
                required resume,
                required startFromBeginning,
              }) async {
                played?.add(number);
              },
          onDownload: (_, episode) => downloaded?.add(episode),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('keeps the expand control hidden for short synopsis text', (
    tester,
  ) async {
    await render(
      tester,
      width: 344,
      repository: _DetailsRepository(
        const Anime(
          id: 928,
          title: 'El viento',
          synopsis: '<p>Una noche &amp; un viaje.</p>',
        ),
      ),
    );
    expect(find.text('Una noche & un viaje.'), findsOneWidget);
    expect(find.byTooltip('Ver sinopsis completa'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('splits genres and keeps the clean synopsis at two lines', (
    tester,
  ) async {
    final translator = _Translator();
    await render(
      tester,
      width: 344,
      repository: _DetailsRepository(),
      translator: translator,
    );
    final original = find.text(_plainText);
    expect(tester.widget<Text>(original).maxLines, 2);
    expect(find.textContaining('<br>'), findsNothing);
    expect(
      tester.getBottomLeft(original).dy,
      lessThan(tester.getTopLeft(find.text('Géneros')).dy),
    );
    expect(find.text('Acción'), findsOneWidget);
    await tester.tap(find.byTooltip('Ver sinopsis completa'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(original).maxLines, isNull);
    await tester.tap(find.byTooltip('Mostrar menos sinopsis'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(original).maxLines, 2);

    await tester.tap(find.text('Traducir'));
    await tester.pumpAndSettle();
    expect(translator.requests, [_plainText]);
    expect(
      tester
          .widget<Text>(find.text('Una traducción de la sinopsis. $_plainText'))
          .maxLines,
      2,
    );
    await tester.tap(find.text('Ver original'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(original).maxLines, 2);
    expect(tester.takeException(), isNull);
  });

  for (final width in [344.0, 1280.0]) {
    testWidgets('shows large episode artwork and clean actions at $width', (
      tester,
    ) async {
      final repository = _DetailsRepository();
      final played = <int>[];
      final downloaded = <Episode>[];
      await render(
        tester,
        width: width,
        repository: repository,
        played: played,
        downloaded: downloaded,
      );
      expect(find.textContaining('AniZip'), findsNothing);
      expect(find.textContaining('Último episodio'), findsNothing);
      expect(find.text(_firstEpisode.title), findsNothing);
      final firstCover = find.descendant(
        of: find.byKey(const ValueKey(1)),
        matching: find.byType(AnimeArtwork),
      );
      final secondCover = find.descendant(
        of: find.byKey(const ValueKey(2)),
        matching: find.byType(AnimeArtwork),
      );
      final image = tester.getRect(firstCover);
      final duration = tester.getRect(find.text('23m'));
      expect(image.width, greaterThan(250));
      expect(image.width / image.height, closeTo(16 / 9, .01));
      expect(duration.center.dx, greaterThan(image.center.dx));
      expect(duration.center.dy, greaterThan(image.center.dy));
      expect(image.contains(duration.center), isTrue);
      expect(find.text('1h 22m'), findsOneWidget);
      final secondTop = tester.getTopLeft(secondCover).dy;
      expect(secondTop, width < 400 ? greaterThan(image.top) : image.top);

      await tester.tapAt(image.center);
      await tester.pumpAndSettle();
      expect(played, [1]);
      await tester.tap(find.byTooltip('Descargar episodio 2'));
      await tester.pumpAndSettle();
      expect(downloaded, [_secondEpisode]);
      expect(played, [1]);

      await tester.tap(find.byTooltip('Actualizar episodios'));
      await tester.pumpAndSettle();
      expect(repository.requests.last, (1, true));
      final next = find.byTooltip('Episodios siguientes');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(repository.requests.last, (2, false));
      expect(find.text('Episodio 3'), findsOneWidget);
      expect(find.text('22m'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
