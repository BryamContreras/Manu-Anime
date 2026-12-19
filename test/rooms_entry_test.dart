import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/catalog.dart';
import 'package:manu_anime/features/appearance/appearance_settings.dart';
import 'package:manu_anime/features/rooms/room_client.dart';
import 'package:manu_anime/features/updates/app_update_service.dart';
import 'package:manu_anime/main.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'requires an account to join on desktop and mobile and remembers the service',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues(const {});
      final originalPlatform = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() {
        SharedPreferencesAsyncPlatform.instance = originalPlatform;
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final appearance = await AppearanceSettings.load();
      addTearDown(appearance.dispose);
      await tester.pumpWidget(
        ManuAnimeApp(
          repository: _RoomsCatalog(),
          appearance: appearance,
          updates: AppUpdateService(
            installedVersion: () async => '1.0.0',
            latestReleaseTag: () async => 'v1.0.0',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Servicio de salas'), findsNothing);

      await tester.tap(find.text('Unirse a una sala'));
      await tester.pumpAndSettle();
      expect(find.text('Inicia sesión para unirte'), findsOneWidget);
      expect(find.text('Código de la sala'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Iniciar sesión'));
      await tester.pumpAndSettle();
      expect(find.text('Mi cuenta'), findsOneWidget);
      Navigator.of(tester.element(find.text('Mi cuenta'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Código de la sala'), findsNothing);

      tester.view.physicalSize = const Size(350, 850);
      await tester.pumpAndSettle();
      final brandLogo = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName == 'assets/art/app_logo.png',
      );
      expect(tester.getSize(brandLogo).width, 42);
      expect(tester.widget<Text>(find.text('Manu Anime')).style?.fontSize, 21);
      await tester.tap(find.byTooltip('Unirse a una sala'));
      await tester.pumpAndSettle();
      expect(find.text('Inicia sesión para unirte'), findsOneWidget);
      expect(find.text('Código de la sala'), findsNothing);
      expect(find.text('Servicio de salas'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      final serviceTile = find.widgetWithText(ListTile, 'Servicio de salas');
      await tester.scrollUntilVisible(
        serviceTile.hitTestable(),
        180,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('settings-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(serviceTile);
      await tester.pumpAndSettle();

      final url = find.byType(TextFormField);
      final configuredEndpoint =
          parseRoomEndpoint(const String.fromEnvironment('MANU_ROOMS_URL')) ??
          Uri.parse(
            'wss://manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev/v1/rooms',
          );
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        configuredEndpoint.toString(),
      );
      await tester.enterText(url, 'http://127.0.0.1:8000');
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      expect(
        find.text('Introduce la dirección pública HTTPS o WSS.'),
        findsOneWidget,
      );

      await tester.enterText(url, 'https://salas.example.com');
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(serviceTile);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'wss://salas.example.com/v1/rooms',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _RoomsCatalog extends Fake implements CatalogRepository {
  static const _empty = CatalogPage<Anime>(
    items: [],
    page: 1,
    hasNextPage: false,
  );

  @override
  Future<CatalogPage<Anime>> seasonal({int page = 1}) async => _empty;

  @override
  Future<CatalogPage<Anime>> popular({int page = 1}) async => _empty;
}
