import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/data/episode_sources.dart';
import 'package:manu_anime/features/appearance/appearance_settings.dart';
import 'package:manu_anime/features/catalog/catalog_page.dart';
import 'package:manu_anime/features/updates/app_update_service.dart';
import 'package:manu_anime/main.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('explores the requested page and skips upcoming server scans', (
    tester,
  ) async {
    final repository = _TwoPageCatalog();
    final checked = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogView(
            section: CatalogSection.explore,
            repository: repository,
            onOpenAnime: (_) {},
            checkEpisodeSources: (anime, episode) async {
              checked.add(anime.id);
              expect(episode, 1);
              return anime.id == 2 ? _available : _incompatible;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(checked, [1]);
    expect(find.text('Primera ficha'), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    await tester.tap(find.byTooltip('Página siguiente'));
    await tester.pumpAndSettle();
    expect(repository.pages, [1, 2]);
    expect(checked, [1, 2]);
    expect(find.text('Película disponible'), findsOneWidget);
    expect(find.text('Estreno próximo'), findsNothing);
  });

  testWidgets('pauses server scans while Explore is hidden and resumes them', (
    tester,
  ) async {
    final repository = _AvailabilityCatalog();
    final checked = <int>[];
    final waiting = Completer<EpisodeSourceAvailability>();
    Future<EpisodeSourceAvailability> check(Anime anime, int episode) async {
      checked.add(anime.id);
      return anime.id == 2 || anime.id == 3 ? waiting.future : _available;
    }

    Widget view({required bool active}) => MaterialApp(
      home: Scaffold(
        body: CatalogView(
          section: CatalogSection.explore,
          active: active,
          repository: repository,
          checkEpisodeSources: check,
          onOpenAnime: (_) {},
        ),
      ),
    );

    await tester.pumpWidget(view(active: false));
    await tester.pumpAndSettle();
    expect(checked, isEmpty);
    await tester.pumpWidget(view(active: true));
    await tester.pump();
    expect(checked, [1, 2, 3]);
    expect(find.text('Serie disponible 1'), findsOneWidget);

    await tester.pumpWidget(view(active: false));
    waiting.complete(_available);
    await tester.pumpAndSettle();
    expect(checked, [1, 2, 3]);
    expect(find.text('Serie disponible 1'), findsOneWidget);
    expect(find.text('Serie disponible 2'), findsNothing);

    await tester.pumpWidget(view(active: true));
    await tester.pumpAndSettle();
    expect(checked, [1, 2, 3, 2, 3, 4]);
    expect(find.text('Serie disponible 2'), findsOneWidget);
  });

  testWidgets('applies appearance changes without clearing the open section', (
    tester,
  ) async {
    final originalPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance = originalPreferences;
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1140, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final appearance = await AppearanceSettings.load();
    addTearDown(appearance.dispose);
    Future<void> startApp(AppearanceSettings settings) async {
      await tester.pumpWidget(
        ManuAnimeApp(
          repository: _EmptyCatalog(),
          appearance: settings,
          updates: _currentUpdates(),
        ),
      );
      await tester.pumpAndSettle();
    }

    await startApp(appearance);
    expect(find.byTooltip('Abrir reproductor'), findsNothing);

    await tester.tap(find.text('Explorar').first);
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    await tester.enterText(search, 'Serie elegida');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tap(find.text('Ajustes'));
    await tester.pumpAndSettle();

    final appearanceTitle = find.text('Apariencia');
    final playbackTitle = find.text('Reproducción');
    final roomTitle = find.text('Sala');
    final appearanceOrigin = tester.getTopLeft(appearanceTitle);
    final playbackOrigin = tester.getTopLeft(playbackTitle);
    expect(appearanceOrigin.dx, lessThan(90));
    expect(playbackOrigin.dx, greaterThan(570));
    expect(playbackOrigin.dy, closeTo(appearanceOrigin.dy, .5));
    expect(tester.getTopLeft(roomTitle).dx, closeTo(playbackOrigin.dx, .5));

    await tester.tap(find.text('Buscar actualizaciones'));
    await tester.pumpAndSettle();
    expect(find.text('Ya tienes la versión más reciente.'), findsOneWidget);

    final autoplay = find.widgetWithText(
      SwitchListTile,
      'Siguiente episodio automático',
    );
    expect(tester.widget<SwitchListTile>(autoplay).value, isTrue);
    expect(find.text('Fuentes de video'), findsNothing);
    expect(find.text('Catálogo de AniList'), findsNothing);
    await tester.ensureVisible(autoplay);
    await tester.tap(autoplay);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(autoplay).value, isFalse);
    await tester.ensureVisible(find.text('Apariencia'));
    await tester.pumpAndSettle();

    ColorScheme displayedColors() =>
        Theme.of(tester.element(find.text('Apariencia'))).colorScheme;

    expect(displayedColors().brightness, Brightness.dark);
    expect(displayedColors().primary, AccentColor.pink.swatch);
    expect(displayedColors().surface.r, displayedColors().surface.g);
    expect(
      displayedColors().surface.b - displayedColors().surface.r,
      lessThan(.02),
    );
    for (final accent in AccentColor.values) {
      final swatch = find.byTooltip(accent.label);
      expect(swatch, findsOneWidget);
      expect(find.text(accent.label), findsNothing);
      expect(tester.getSize(swatch), const Size.square(48));
    }
    await tester.tap(find.text('Claro'));
    await tester.pumpAndSettle();
    expect(displayedColors().brightness, Brightness.light);
    final lightPink = displayedColors();
    await tester.tap(find.byTooltip(AccentColor.mint.label));
    await tester.pumpAndSettle();
    final lightMint = displayedColors();
    expect(lightMint.primary, isNot(lightPink.primary));
    expect(lightMint.surface, isNot(lightPink.surface));
    expect(lightMint.surfaceContainerLow, isNot(lightPink.surfaceContainerLow));
    expect(lightMint.primary, appearance.colorsFor(Brightness.light).primary);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller?.text, 'Serie elegida');
    expect(Theme.of(tester.element(search)).colorScheme, lightMint);

    final restored = await AppearanceSettings.load();
    addTearDown(restored.dispose);
    expect(restored.brightness, Brightness.light);
    expect(restored.accent, AccentColor.mint);

    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.physicalSize = const Size(350, 900);
    await startApp(restored);
    expect(find.byTooltip('Abrir reproductor'), findsNothing);
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    final mobileAppearance = tester.getTopLeft(appearanceTitle);
    final mobilePlayback = tester.getTopLeft(playbackTitle);
    final mobileRoom = tester.getTopLeft(roomTitle);
    expect(mobileAppearance.dx, lessThan(60));
    expect(mobilePlayback.dx, closeTo(mobileAppearance.dx, .5));
    expect(mobileRoom.dx, closeTo(mobileAppearance.dx, .5));
    expect(mobilePlayback.dy, greaterThan(mobileAppearance.dy));
    expect(mobileRoom.dy, greaterThan(mobilePlayback.dy));
    final rows = {
      for (final accent in AccentColor.values)
        tester.getCenter(find.byTooltip(accent.label)).dy,
    };
    expect(rows, hasLength(1));
    final mintButton = find.ancestor(
      of: find.byTooltip(AccentColor.mint.label),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(mintButton).isSelected, isTrue);
    await tester.scrollUntilVisible(
      autoplay,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(tester.widget<SwitchListTile>(autoplay).value, isFalse);

    tester.view.physicalSize = const Size(320, 650);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('keeps the catalog search when the navigation layout changes', (
    tester,
  ) async {
    final originalPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance = originalPreferences;
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final appearance = await AppearanceSettings.load();
    addTearDown(appearance.dispose);
    await tester.pumpWidget(
      ManuAnimeApp(
        repository: _EmptyCatalog(),
        appearance: appearance,
        updates: _currentUpdates(),
      ),
    );
    await tester.pumpAndSettle();
    final nav = find.byType(NavigationBar);
    expect(nav, findsOneWidget);
    final bar = tester.widget<NavigationBar>(nav);
    expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysShow);
    expect(bar.height, 68);
    expect(bar.backgroundColor?.a, lessThan(1));
    expect(
      find.ancestor(of: nav, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('Buscar anime'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.widgetWithIcon(NavigationDestination, Icons.explore_outlined),
    );
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    await tester.enterText(search, 'Serie elegida');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    for (final (size, rail, bottom) in [
      (const Size(700, 340), true, false),
      (const Size(840, 880), true, false),
      (const Size(1180, 760), false, false),
      (const Size(320, 680), false, true),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();

      expect(find.byType(NavigationRail), rail ? findsOneWidget : findsNothing);
      expect(
        find.byType(NavigationBar),
        bottom ? findsOneWidget : findsNothing,
      );
      expect(find.byTooltip('Buscar anime'), findsNothing);
      expect(find.text('Buscar anime'), findsNothing);
      expect(
        tester.widget<TextField>(search).controller?.text,
        'Serie elegida',
      );
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

AppUpdateService _currentUpdates() => AppUpdateService(
  installedVersion: () async => '1.0.0',
  latestReleaseTag: () async => 'v1.0.0',
);

class _EmptyCatalog extends Fake implements CatalogRepository {
  static const _empty = CatalogPage<Anime>(
    items: [],
    page: 1,
    hasNextPage: false,
  );

  @override
  Future<CatalogPage<Anime>> seasonal({int page = 1}) async => _empty;

  @override
  Future<CatalogPage<Anime>> popular({int page = 1}) async => _empty;

  @override
  Future<List<AnimeGenre>> genres() async => [];

  @override
  Future<CatalogPage<Anime>> search({
    String query = '',
    int? genreId,
    AnimeFormat? format,
    int page = 1,
  }) async => _empty;
}

class _TwoPageCatalog extends _EmptyCatalog {
  final pages = <int>[];

  @override
  Future<CatalogPage<Anime>> search({
    String query = '',
    int? genreId,
    AnimeFormat? format,
    int page = 1,
  }) async {
    pages.add(page);
    return CatalogPage(
      page: page,
      hasNextPage: page == 1,
      items: page == 1
          ? const [Anime(id: 1, title: 'Primera ficha')]
          : const [
              Anime(
                id: 2,
                title: 'Película disponible',
                format: AnimeFormat.movie,
              ),
              Anime(
                id: 3,
                title: 'Estreno próximo',
                status: AnimeStatus.upcoming,
              ),
            ],
    );
  }
}

const _available = EpisodeSourceAvailability(
  sources: [],
  unresponsiveProviders: {},
  matchedProviders: {'Proveedor de prueba'},
);
const _incompatible = EpisodeSourceAvailability(
  sources: [],
  unresponsiveProviders: {},
);

class _AvailabilityCatalog extends _EmptyCatalog {
  @override
  Future<CatalogPage<Anime>> search({
    String query = '',
    int? genreId,
    AnimeFormat? format,
    int page = 1,
  }) async => CatalogPage(
    items: [
      for (var i = 1; i < 5; i++) Anime(id: i, title: 'Serie disponible $i'),
    ],
    page: page,
    hasNextPage: false,
  );
}
