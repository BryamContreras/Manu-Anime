import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

const accountNameLimit = 30;
const accountAvatarLimit = 128 * 1024;

enum AccountTier {
  standard('Estándar'),
  premium('Premium');

  const AccountTier(this.label);

  final String label;
}

class AccountProfile {
  const AccountProfile({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.tier = AccountTier.standard,
  });

  final String id;
  final String name;
  final String? avatarUrl;
  final AccountTier tier;

  static AccountProfile fromJson(Map<String, dynamic> data) {
    final id = data['id'];
    final name = data['name'];
    final avatar = data['avatarUrl'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw const FormatException('Invalid profile');
    }
    final url = avatar is String ? Uri.tryParse(avatar) : null;
    final origin = AccountSession.officialOrigin;
    final trustedAvatar =
        url != null &&
        url.scheme == 'https' &&
        url.port == 443 &&
        url.userInfo.isEmpty &&
        (url.host == origin.host && url.path.startsWith('/v1/avatars/') ||
            url.host.endsWith('.googleusercontent.com'));
    return AccountProfile(
      id: id,
      name: name,
      avatarUrl: trustedAvatar ? url.toString() : null,
      tier: data['tier'] == 'premium'
          ? AccountTier.premium
          : AccountTier.standard,
    );
  }
}

enum AccountStatus { signedOut, restoring, signingIn, signedIn }

class AccountSession extends ChangeNotifier {
  AccountSession({
    http.Client? client,
    Future<String?> Function()? readToken,
    Future<void> Function(String)? writeToken,
    Future<void> Function()? deleteToken,
    Future<bool> Function(Uri)? openBrowser,
    this.pollInterval = const Duration(seconds: 2),
  }) : _client = client ?? http.Client(),
       _readToken = readToken ?? (() => _storage.read(key: _sessionKey)),
       _writeToken =
           writeToken ??
           ((value) => _storage.write(key: _sessionKey, value: value)),
       _deleteToken = deleteToken ?? (() => _storage.delete(key: _sessionKey)),
       _openBrowser =
           openBrowser ??
           ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

  static final instance = AccountSession();
  static final officialOrigin = Uri.https(
    'manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev',
  );
  static const _storage = FlutterSecureStorage(
    // The downloadable macOS app is ad hoc signed, without a developer team.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static const _sessionKey = 'manu.account.v1.session';

  final http.Client _client;
  final Future<String?> Function() _readToken;
  final Future<void> Function(String) _writeToken;
  final Future<void> Function() _deleteToken;
  final Future<bool> Function(Uri) _openBrowser;
  final Duration pollInterval;

  AccountStatus _status = AccountStatus.signedOut;
  AccountProfile? _profile;
  String? _token;
  String? _message;
  bool _saving = false;
  bool _restored = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void>? _restoring;
  Future<void> _storageQueue = Future.value();

  AccountStatus get status => _status;
  bool get isGuest => _restored && _status == AccountStatus.signedOut;
  AccountProfile? get profile => _profile;
  String? get message => _message;
  bool get saving => _saving;

  String? tokenForRoomEndpoint(Uri endpoint) {
    if (_status != AccountStatus.signedIn ||
        (endpoint.scheme != 'https' && endpoint.scheme != 'wss') ||
        endpoint.host != officialOrigin.host ||
        (endpoint.hasPort && endpoint.port != 443) ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        !const ['', '/', '/v1/rooms', '/v1/rooms/'].contains(endpoint.path)) {
      return null;
    }
    return _token;
  }

  Future<void> restore() {
    if (_disposed || _restored || _status != AccountStatus.signedOut) {
      return _restoring ?? Future.value();
    }
    return _restoring ??= Future<void>.microtask(_restore)
        .whenComplete(() => _restoring = null);
  }

  Future<void> _restore() async {
    if (_disposed || _restored || _status != AccountStatus.signedOut) return;
    final operation = ++_generation;
    _status = AccountStatus.restoring;
    _message = null;
    _notify();
    try {
      await _storageQueue.catchError((Object _) {});
      final token = await _readToken();
      if (!_active(operation)) return;
      if (token == null || token.isEmpty) {
        _status = AccountStatus.signedOut;
        _restored = true;
        return;
      }
      final response = await _request('GET', '/v1/account', token: token);
      if (!_active(operation)) return;
      if (response.statusCode == 401) {
        _status = AccountStatus.signedOut;
        _restored = true;
        _message = 'Tu sesión caducó. Vuelve a iniciar sesión.';
        await _queueStorage(_deleteToken);
        return;
      }
      _requireSuccess(response);
      _profile = _readProfile(response);
      _token = token;
      _restored = true;
      _status = AccountStatus.signedIn;
    } catch (error) {
      if (!_active(operation)) return;
      _status = AccountStatus.signedOut;
      _message = _messageFor(
        error,
        'No se pudo comprobar tu sesión. Intenta de nuevo.',
      );
    } finally {
      if (_active(operation)) _notify();
    }
  }

  Future<void> signIn() async {
    if (_disposed || _status != AccountStatus.signedOut || _saving) return;
    final operation = ++_generation;
    _status = AccountStatus.signingIn;
    _message = null;
    _notify();

    String? issuedToken;
    try {
      final status = await _request('GET', '/v1/auth/status');
      if (!_active(operation)) return;
      _requireSuccess(status);
      if (_map(status.body)['available'] != true) {
        throw const _AccountError(
          'El inicio de sesión con Google aún no está disponible.',
        );
      }

      final startResponse = await _request('POST', '/v1/auth/start');
      if (!_active(operation)) return;
      _requireSuccess(startResponse);
      final start = _map(startResponse.body);
      final attemptId = start['attemptId'];
      final pollToken = start['pollToken'];
      final expires = start['expiresInSeconds'];
      final url = start['authorizationUrl'];
      final authorization = url is String ? Uri.tryParse(url) : null;
      if (attemptId is! String ||
          attemptId.isEmpty ||
          pollToken is! String ||
          pollToken.isEmpty ||
          expires is! int ||
          expires <= 0 ||
          expires > 600 ||
          authorization == null ||
          authorization.scheme != 'https' ||
          authorization.host != 'accounts.google.com' ||
          authorization.port != 443 ||
          authorization.userInfo.isNotEmpty ||
          authorization.path != '/o/oauth2/v2/auth') {
        throw const FormatException('Invalid sign-in');
      }

      final expiry = Stopwatch()..start();
      if (!await _openBrowser(authorization)) {
        throw const _AccountError('No se pudo abrir el navegador de Google.');
      }
      while (_active(operation) &&
          expiry.elapsed < Duration(seconds: expires)) {
        final result = await _request(
          'POST',
          '/v1/auth/poll',
          token: pollToken,
          json: {'attemptId': attemptId},
        );
        if (result.statusCode == 200) {
          final body = _map(result.body);
          final token = body['sessionToken'];
          if (body['status'] != 'authenticated' ||
              token is! String ||
              token.isEmpty) {
            throw const FormatException('Invalid session');
          }
          issuedToken = token;
          if (!_active(operation)) return;
          final profile = _readProfile(result);
          await _queueStorage(() async {
            if (_active(operation)) await _writeToken(token);
          });
          if (!_active(operation)) {
            await _queueStorage(() async {
              if (await _readToken() == token) await _deleteToken();
            });
            return;
          }
          _token = token;
          _profile = profile;
          _restored = true;
          _status = AccountStatus.signedIn;
          issuedToken = null;
          return;
        }
        if (!_active(operation)) return;
        if (result.statusCode != 202) _requireSuccess(result);
        await Future<void>.delayed(pollInterval);
      }
      if (_active(operation)) {
        throw const _AccountError('El acceso venció. Inicia sesión de nuevo.');
      }
    } catch (error) {
      if (!_active(operation)) return;
      _status = AccountStatus.signedOut;
      _message = _messageFor(
        error,
        'No se pudo iniciar sesión. Intenta de nuevo.',
      );
    } finally {
      if (issuedToken != null) unawaited(_revoke(issuedToken));
      if (_active(operation)) _notify();
    }
  }

  void cancelSignIn() {
    if (_status != AccountStatus.signingIn || _disposed) return;
    _generation++;
    _status = AccountStatus.signedOut;
    _message = null;
    _notify();
  }

  Future<void> signOut() async {
    final token = _token;
    if (token == null || _disposed || _saving) return;
    final operation = ++_generation;
    _saving = true;
    _message = null;
    _notify();
    try {
      await _queueStorage(_deleteToken);
      if (!_active(operation)) return;
      _profile = null;
      _token = null;
      _status = AccountStatus.signedOut;
      await _revoke(token);
    } catch (_) {
      if (!_active(operation)) return;
      _message =
          'No se pudo borrar la sesión de este dispositivo. Intenta de nuevo.';
    } finally {
      if (_active(operation)) {
        _saving = false;
        _notify();
      }
    }
  }

  Future<void> updateName(String value) async {
    final name = value.trim();
    if (name.isEmpty || name.runes.length > accountNameLimit) {
      _message = 'Escribe un nombre de hasta $accountNameLimit caracteres.';
      _notify();
      return;
    }
    await _updateProfile(
      (token) =>
          _request('PATCH', '/v1/account', token: token, json: {'name': name}),
    );
  }

  Future<void> uploadAvatar(Uint8List png) async {
    if (png.isEmpty || png.length > accountAvatarLimit) {
      _message = 'La imagen de perfil es demasiado grande.';
      _notify();
      return;
    }
    await _updateProfile(
      (token) => _request('PUT', '/v1/account/avatar', token: token, png: png),
    );
  }

  Future<void> _updateProfile(
    Future<http.Response> Function(String) send,
  ) async {
    final token = _token;
    if (token == null || _disposed || _saving) return;
    final operation = _generation;
    _saving = true;
    _message = null;
    _notify();
    try {
      final response = await send(token);
      if (!_active(operation)) return;
      if (response.statusCode == 401) {
        _status = AccountStatus.signedOut;
        _token = null;
        _profile = null;
        _message = 'Tu sesión caducó. Vuelve a iniciar sesión.';
        await _queueStorage(_deleteToken);
        return;
      }
      _requireSuccess(response);
      _profile = _readProfile(response);
    } catch (error) {
      if (!_active(operation)) return;
      _message = _messageFor(error, 'No se pudo guardar el perfil.');
    } finally {
      if (_active(operation)) {
        _saving = false;
        _notify();
      }
    }
  }

  Future<void> _revoke(String token) async {
    try {
      await _request('DELETE', '/v1/auth/session', token: token);
    } catch (_) {
      // The local session is still ended if the server cannot be reached.
    }
  }

  Future<void> _queueStorage(Future<void> Function() operation) {
    final next = _storageQueue.then(
      (_) => operation(),
      onError: (Object _) => operation(),
    );
    _storageQueue = next;
    return next;
  }

  Future<http.Response> _request(
    String method,
    String path, {
    String? token,
    Map<String, String>? json,
    Uint8List? png,
  }) async {
    final request = http.Request(method, officialOrigin.resolve(path))
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (json != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(json);
    }
    if (png != null) {
      request.headers['Content-Type'] = 'image/png';
      request.bodyBytes = png;
    }
    return _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 15));
  }

  bool _active(int operation) => !_disposed && _generation == operation;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _client.close();
    super.dispose();
  }
}

Map<String, dynamic> _map(String text) {
  final value = jsonDecode(text);
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Expected an object');
}

AccountProfile _readProfile(http.Response response) {
  final profile = _map(response.body)['profile'];
  if (profile is Map<String, dynamic>) return AccountProfile.fromJson(profile);
  throw const FormatException('Missing profile');
}

void _requireSuccess(http.Response response) {
  if (response.statusCode >= 200 && response.statusCode < 300) return;
  try {
    final message = _map(response.body)['message'];
    if (message is String && message.isNotEmpty && message.length <= 200) {
      throw _AccountError(message);
    }
  } on FormatException {
    // An upstream service can fail without returning JSON.
  }
  throw const _AccountError(
    'El servicio de cuentas no está disponible en este momento.',
  );
}

String _messageFor(Object error, String fallback) =>
    error is _AccountError ? error.message : fallback;

class _AccountError implements Exception {
  const _AccountError(this.message);

  final String message;
}
