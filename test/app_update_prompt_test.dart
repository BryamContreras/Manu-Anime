import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/updates/app_update_prompt.dart';
import 'package:manu_anime/features/updates/app_update_service.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    final original = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
  });

  final search = find.text('Buscar actualizaciones');
  final available = find.text('Nueva versión disponible');
  final required = find.text('Actualización obligatoria');
  final later = find.text('Más tarde');

  Future<void> openApp(
    WidgetTester tester,
    AppUpdateService service, {
    Future<bool> Function(Uri)? openDownload,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppUpdatePrompt(
          service: service,
          openDownload: openDownload,
          builder: (context, check) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: check,
                child: const Text('Buscar actualizaciones'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('checks on startup and reports a current manual check', (
    tester,
  ) async {
    var release = 'v0.27.0';
    var checks = 0;
    final service = AppUpdateService(
      installedVersion: () async => '0.26.0',
      latestReleaseTag: () async {
        checks++;
        return release;
      },
    );

    await openApp(tester, service);

    expect(checks, 1);
    expect(available, findsOneWidget);
    expect(find.text('Versión instalada 0.26.0'), findsOneWidget);
    expect(find.text('Versión disponible 0.27.0'), findsOneWidget);
    await tester.tap(later);
    await tester.pumpAndSettle();
    expect(available, findsNothing);

    release = 'v0.26.0';
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.text('Ya tienes la versión más reciente.'), findsOneWidget);
  });

  testWidgets('the fourth check requires updating and keeps the app blocked', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var release = 'v0.27.0';
    var offline = false;
    final downloads = <Uri>[];
    await openApp(
      tester,
      AppUpdateService(
        installedVersion: () async => '0.26.0',
        latestReleaseTag: () async {
          if (offline) throw StateError('Offline');
          return release;
        },
      ),
      openDownload: (uri) async {
        downloads.add(uri);
        return true;
      },
    );

    for (var notice = 0; notice < 3; notice++) {
      expect(available, findsOneWidget);
      await tester.tap(later);
      await tester.pumpAndSettle();
      await tester.tap(search);
      await tester.pumpAndSettle();
    }
    expect(required, findsOneWidget);
    expect(later, findsNothing);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(required, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(required, findsOneWidget);

    await tester.tap(find.text('Descargar'));
    await tester.pumpAndSettle();
    expect(downloads, [Uri.parse('https://manu-anime.pages.dev/')]);
    expect(required, findsOneWidget);

    offline = true;
    await tester.tap(find.text('Volver a comprobar'));
    await tester.pumpAndSettle();
    expect(required, findsOneWidget);
    expect(
      find.textContaining('No se pudo buscar actualizaciones.'),
      findsOneWidget,
    );

    offline = false;
    release = 'v0.26.0';
    await tester.tap(find.text('Volver a comprobar'));
    await tester.pumpAndSettle();
    expect(required, findsNothing);
    expect(search.hitTestable(), findsOneWidget);

    release = 'v0.28.0';
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(available, findsOneWidget);
  });
}
