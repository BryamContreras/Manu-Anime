import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppUpdateStatus { current, available, required, unavailable }

class AppUpdateResult {
  const AppUpdateResult({
    required this.status,
    this.installedVersion,
    this.latestVersion,
    this.releaseConfirmed = true,
  });

  final AppUpdateStatus status;
  final String? installedVersion;
  final String? latestVersion;
  final bool releaseConfirmed;
}

class AppUpdateService {
  AppUpdateService({
    Future<String> Function()? installedVersion,
    Future<String?> Function()? latestReleaseTag,
    SharedPreferencesAsync? preferences,
  }) : _installedVersion = installedVersion ?? _readPackageVersion,
       _latestReleaseTag = latestReleaseTag ?? _fetchLatestRelease,
       _preferences = preferences ?? SharedPreferencesAsync();

  static const _noticeKey = 'manu.updates.noticeState.v1';
  static const _requiredCheck = 4;
  static final _releaseUri = Uri.https(
    'api.github.com',
    '/repos/BryamContreras/Manu-Anime-Releases/releases/latest',
  );
  final Future<String> Function() _installedVersion;
  final Future<String?> Function() _latestReleaseTag;
  final SharedPreferencesAsync _preferences;
  Future<AppUpdateResult>? _pendingCheck;
  _NoticeState? _notice;
  late final Future<void> _restore = _restoreNotice();

  Future<AppUpdateResult> check() =>
      _pendingCheck ??= _check().whenComplete(() => _pendingCheck = null);

  Future<AppUpdateResult?> requiredAtStartup() async {
    try {
      await _restore;
      if ((_notice?.checks ?? 0) < _requiredCheck) return null;
      return _savedRequirement(await _installed());
    } catch (_) {
      return null;
    }
  }

  Future<AppUpdateResult> _check() async {
    String? installedVersion;
    AppUpdateResult? savedRequirement;
    try {
      final installed = await _installed();
      installedVersion = installed.version.toString();
      await _restore;
      final notice = _notice;
      if (notice != null && notice.installation != installed.identity) {
        await _saveNotice(null);
      }
      savedRequirement = _savedRequirement(installed);

      final latest = await _latestReleaseTag();
      final release = latest == null ? null : _versionWithoutBuild(latest);
      if (release == null || release <= installed.version) {
        await _saveNotice(null);
        return AppUpdateResult(
          status: AppUpdateStatus.current,
          installedVersion: installedVersion,
          latestVersion: release?.toString(),
        );
      }

      final previousChecks = _notice?.checks ?? 0;
      final checks = previousChecks < _requiredCheck
          ? previousChecks + 1
          : _requiredCheck;
      await _saveNotice((
        installation: installed.identity,
        latest: release,
        checks: checks,
      ));
      return AppUpdateResult(
        status: checks == _requiredCheck
            ? AppUpdateStatus.required
            : AppUpdateStatus.available,
        installedVersion: installedVersion,
        latestVersion: release.toString(),
      );
    } catch (_) {
      return savedRequirement ??
          AppUpdateResult(
            status: AppUpdateStatus.unavailable,
            installedVersion: installedVersion,
            releaseConfirmed: false,
          );
    }
  }

  AppUpdateResult? _savedRequirement(_InstalledVersion installed) {
    final notice = _notice;
    if (notice == null ||
        notice.installation != installed.identity ||
        notice.checks < _requiredCheck ||
        notice.latest <= installed.version) {
      return null;
    }
    return AppUpdateResult(
      status: AppUpdateStatus.required,
      installedVersion: installed.version.toString(),
      latestVersion: notice.latest.toString(),
      releaseConfirmed: false,
    );
  }

  Future<_InstalledVersion> _installed() async {
    final identity = (await _installedVersion()).trim();
    return (identity: identity, version: _versionWithoutBuild(identity));
  }

  Future<void> _restoreNotice() async {
    try {
      final stored = await _preferences.getString(_noticeKey);
      if (stored == null) return;
      final data = jsonDecode(stored);
      if (data
          case {
            'installation': final String installation,
            'latest': final String latest,
            'checks': final int checks,
          }
          when checks >= 1 && checks <= _requiredCheck) {
        _notice = (
          installation: installation,
          latest: _versionWithoutBuild(latest),
          checks: checks,
        );
      }
    } catch (_) {
      // A missing preference backend or invalid cache need not stop the app.
    }
  }

  Future<void> _saveNotice(_NoticeState? notice) async {
    if (notice == _notice) return;
    _notice = notice;
    try {
      if (notice == null) {
        await _preferences.remove(_noticeKey);
      } else {
        await _preferences.setString(
          _noticeKey,
          jsonEncode({
            'installation': notice.installation,
            'latest': notice.latest.toString(),
            'checks': notice.checks,
          }),
        );
      }
    } catch (_) {
      // This process can still remember the notices if preferences fail.
    }
  }

  static Version _versionWithoutBuild(String value) {
    final tag = value.trim();
    final version = tag.startsWith('v') || tag.startsWith('V')
        ? tag.substring(1)
        : tag;
    // pub_semver includes build metadata in precedence; release tags do not.
    return Version.parse(version.split('+').first);
  }

  static Future<String> _readPackageVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version}+${info.buildNumber}';
  }

  static Future<String?> _fetchLatestRelease() async {
    final client = http.Client();
    try {
      final response = await client
          .get(_releaseUri, headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 404) return null;
      if (response.statusCode != 200) {
        throw http.ClientException(
          'GitHub responded with ${response.statusCode}',
        );
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data case {'tag_name': final String tag}) return tag;
      throw const FormatException('The release does not contain a tag.');
    } finally {
      client.close();
    }
  }
}

typedef _InstalledVersion = ({String identity, Version version});
typedef _NoticeState = ({String installation, Version latest, int checks});
