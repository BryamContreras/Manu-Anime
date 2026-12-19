import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  posterUrl: 'https://example.test/anime.jpg',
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
  thumbnailUrl: 'https://example.test/episodio-1.jpg',
  lengthMinutes: 23,
);

const _secondEpisode = Episode(
  id: 22,
  number: 2,
  title:
      'El nombre del segundo episodio cuenta lo que pasó cuando los amigos '
      'salieron juntos de la ciudad y se perdieron al volver a casa',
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
    double height = 900,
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
    tester.view.physicalSize = Size(width, height);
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

  testWidgets('puts genres in the header above the play button and synopsis', (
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
    final genre = find.text('Acción');
    final play = find.text('Ver episodio 1');
    expect(find.text('Géneros'), findsNothing);
    expect(
      tester.getBottomLeft(genre).dy,
      lessThan(tester.getTopLeft(play).dy),
    );
    expect(
      tester.getBottomLeft(play).dy,
      lessThan(tester.getTopLeft(find.text('Sinopsis')).dy),
    );
    expect(
      tester
          .getRect(find.byType(AnimeArtwork).first)
          .contains(tester.getCenter(genre)),
      isTrue,
    );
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

  for (final size in const [
    Size(320, 640),
    Size(390, 844),
    Size(768, 1024),
    Size(1280, 800),
    Size(1920, 1080),
  ]) {
    testWidgets(
      'lays out compact episode rows at ${size.width} × ${size.height}',
      (tester) async {
        final repository = _DetailsRepository();
        final played = <int>[];
        final downloaded = <Episode>[];
        await render(
          tester,
          width: size.width,
          height: size.height,
          repository: repository,
          played: played,
          downloaded: downloaded,
        );
        expect(find.textContaining('AniZip'), findsNothing);
        expect(find.textContaining('Último episodio'), findsNothing);
        expect(find.text(_firstEpisode.title), findsOneWidget);
        final header = tester.getRect(find.byType(AnimeArtwork).first);
        final poster = tester.getRect(find.byType(AnimeArtwork).at(1));
        final genre = tester.getRect(find.text('Acción'));
        final play = tester.getRect(find.text('Ver episodio 1'));
        expect(header.width / size.width, greaterThan(.92));
        expect(
          poster.width,
          greaterThanOrEqualTo(size.width < 600 ? 110 : 180),
        );
        expect(header.contains(genre.center), isTrue);
        expect(genre.bottom, lessThan(play.top));
        expect(
          play.bottom,
          lessThan(tester.getRect(find.text('Sinopsis')).top),
        );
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
        expect(
          image.size,
          size.width < 460 ? const Size(112, 63) : const Size(128, 72),
        );
        expect(image.width / image.height, closeTo(16 / 9, .01));
        expect(duration.center.dx, greaterThan(image.center.dx));
        expect(duration.center.dy, greaterThan(image.center.dy));
        expect(image.contains(duration.center), isTrue);
        expect(find.text('1h 22m'), findsOneWidget);
        final secondImage = tester.getRect(secondCover);
        expect(
          tester.widget<AnimeArtwork>(firstCover).url,
          _firstEpisode.thumbnailUrl,
        );
        expect(tester.widget<AnimeArtwork>(secondCover).url, isNull);
        expect(secondImage.left, image.left);
        expect(secondImage.top, greaterThan(image.bottom));
        final label = tester.getRect(find.text('Episodio 1'));
        expect(label.left, greaterThan(image.right));
        final subtitle = tester.getRect(find.text(_firstEpisode.title));
        expect(subtitle.top, greaterThanOrEqualTo(label.bottom));
        expect(subtitle.bottom, lessThan(image.bottom));
        final longTitle = find.text(_secondEpisode.title);
        expect(tester.widget<Text>(longTitle).maxLines, 1);
        expect(tester.widget<Text>(longTitle).overflow, TextOverflow.ellipsis);
        if (size.width < 460) {
          expect(
            tester.renderObject<RenderParagraph>(longTitle).didExceedMaxLines,
            isTrue,
          );
        }

        await tester.ensureVisible(firstCover);
        await tester.tap(firstCover);
        await tester.pumpAndSettle();
        expect(played, [1]);
        final download = find.byTooltip('Descargar episodio 2');
        await tester.ensureVisible(download);
        await tester.tap(download);
        await tester.pumpAndSettle();
        expect(downloaded, [_secondEpisode]);
        expect(played, [1]);

        final refresh = find.byTooltip('Actualizar episodios');
        await tester.ensureVisible(refresh);
        await tester.tap(refresh);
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
      },
    );
  }

  testWidgets('fits long names and large text in a narrow window', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await render(
      tester,
      width: 320,
      height: 640,
      repository: _DetailsRepository(
        const Anime(
          id: 831,
          title: 'Los secretos de la ciudad que quedó dormida junto al mar',
          synopsis: _plainText,
          genres: [
            AnimeGenre(1, 'Acción'),
            AnimeGenre(2, 'Fantasía'),
            AnimeGenre(3, 'Misterio sobrenatural'),
            AnimeGenre(4, 'Ciencia ficción'),
          ],
        ),
      ),
    );
    expect(find.text('Ciencia ficción'), findsOneWidget);
    expect(find.text('Ver episodio 1'), findsOneWidget);
    final lastEpisode = find.text('Episodio 2');
    await tester.ensureVisible(lastEpisode);
    expect(lastEpisode.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
