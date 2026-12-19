import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/updates/app_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  AppUpdateService service({
    String installed = '0.26.0',
    String? latest = 'v0.27.0',
  }) => AppUpdateService(
    installedVersion: () async => installed,
    latestReleaseTag: () async => latest,
  );

  test(
    'allows three warnings across app launches, then requires an update',
    () async {
      for (var notice = 0; notice < 3; notice++) {
        final result = await service().check();
        expect(result.status, AppUpdateStatus.available);
        expect(result.installedVersion, '0.26.0');
        expect(result.latestVersion, '0.27.0');
      }

      expect((await service().check()).status, AppUpdateStatus.required);
      final nextRelease = await service(latest: 'v0.28.0').check();
      expect(nextRelease.status, AppUpdateStatus.required);
      expect(nextRelease.latestVersion, '0.28.0');
    },
  );

  test(
    'does not spend warnings during network or malformed response failures',
    () async {
      AppUpdateService offline() => AppUpdateService(
        installedVersion: () async => '0.26.0',
        latestReleaseTag: () async => throw const SocketException('offline'),
      );
      expect((await service().check()).status, AppUpdateStatus.available);
      expect((await offline().check()).status, AppUpdateStatus.unavailable);
      expect(
        (await service(latest: 'latest').check()).status,
        AppUpdateStatus.unavailable,
      );
      expect((await service().check()).status, AppUpdateStatus.available);
      expect((await service().check()).status, AppUpdateStatus.available);
      expect((await service().check()).status, AppUpdateStatus.required);

      final blockedOffline = await offline().check();
      expect(blockedOffline.status, AppUpdateStatus.required);
      expect(blockedOffline.latestVersion, '0.27.0');
      expect(
        (await service(latest: 'latest').check()).status,
        AppUpdateStatus.required,
      );
    },
  );

  test(
    'clears the warning count after a successful check finds no update',
    () async {
      for (var notice = 0; notice < 4; notice++) {
        await service().check();
      }
      expect(
        (await service(latest: null).check()).status,
        AppUpdateStatus.current,
      );

      for (var notice = 0; notice < 3; notice++) {
        expect((await service().check()).status, AppUpdateStatus.available);
      }
      expect((await service().check()).status, AppUpdateStatus.required);
      expect(
        (await service(latest: 'v0.26.0').check()).status,
        AppUpdateStatus.current,
      );
      expect((await service().check()).status, AppUpdateStatus.available);
    },
  );

  test('each newly installed version gets its own warning count', () async {
    for (var notice = 0; notice < 4; notice++) {
      await service(installed: '0.26.0+38').check();
    }
    expect(
      (await service(installed: '0.26.0+39').check()).status,
      AppUpdateStatus.available,
    );
    expect(
      (await service(installed: '0.27.0', latest: 'v0.28.0').check()).status,
      AppUpdateStatus.available,
    );
  });

  test(
    'recovers a mandatory update before requesting data from GitHub',
    () async {
      for (var notice = 0; notice < 3; notice++) {
        await service().check();
      }
      expect(await service().requiredAtStartup(), isNull);
      expect((await service().check()).status, AppUpdateStatus.required);

      var requests = 0;
      final updates = AppUpdateService(
        installedVersion: () async => '0.26.0',
        latestReleaseTag: () async {
          requests++;
          return 'v0.27.0';
        },
      );
      final saved = await updates.requiredAtStartup();
      expect(saved?.status, AppUpdateStatus.required);
      expect(saved?.latestVersion, '0.27.0');
      expect(requests, 0);
      expect(await service(installed: '0.27.0').requiredAtStartup(), isNull);
    },
  );

  test('compares numeric releases and ignores build metadata', () async {
    expect(
      (await service(installed: '0.9.0', latest: 'v0.10.0').check()).status,
      AppUpdateStatus.available,
    );
    expect(
      (await service(installed: '0.10.0', latest: 'v0.9.0').check()).status,
      AppUpdateStatus.current,
    );
    expect(
      (await service(
        installed: '0.10.0+1',
        latest: 'v0.10.0+2',
      ).check()).status,
      AppUpdateStatus.current,
    );
    expect(
      (await service(
        installed: '0.10.0-rc.2',
        latest: 'v0.10.0',
      ).check()).status,
      AppUpdateStatus.available,
    );
  });

  test(
    'merges simultaneous checks into a single request and warning',
    () async {
      var requests = 0;
      final release = Completer<String?>();
      final updates = AppUpdateService(
        installedVersion: () async => '0.26.0',
        latestReleaseTag: () {
          requests++;
          return release.future;
        },
      );

      final first = updates.check();
      final second = updates.check();
      release.complete('v0.27.0');
      for (final result in await Future.wait([first, second])) {
        expect(result.status, AppUpdateStatus.available);
      }
      expect(requests, 1);
      expect((await updates.check()).status, AppUpdateStatus.available);
      expect((await updates.check()).status, AppUpdateStatus.available);
      expect((await updates.check()).status, AppUpdateStatus.required);
    },
  );

  test('recovers from an unreadable stored warning record', () async {
    await SharedPreferencesAsync().setString(
      'manu.updates.noticeState.v1',
      '{invalid',
    );

    expect((await service().check()).status, AppUpdateStatus.available);
  });

  test('tracks notices within the app if preferences storage fails', () async {
    final updates = AppUpdateService(
      installedVersion: () async => '0.26.0',
      latestReleaseTag: () async => 'v0.27.0',
      preferences: _UnavailablePreferences(),
    );

    for (var notice = 0; notice < 3; notice++) {
      expect((await updates.check()).status, AppUpdateStatus.available);
    }
    expect((await updates.check()).status, AppUpdateStatus.required);
  });
}

class _UnavailablePreferences extends SharedPreferencesAsync {
  @override
  Future<String?> getString(String key) async => throw FileSystemException();

  @override
  Future<void> setString(String key, String value) async =>
      throw FileSystemException();

  @override
  Future<void> remove(String key) async => throw FileSystemException();
}
