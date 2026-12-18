import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../rooms/room_client.dart';
import 'account_session.dart';

typedef _Report = ({String token, String status, String? roomCode});

/// Renews a device's presence while the app is visible or connected to a room.
class AccountPresence with WidgetsBindingObserver {
  AccountPresence({
    required this._account,
    http.Client? client,
    this.refreshInterval = const Duration(minutes: 2),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static final instance = AccountPresence(account: AccountSession.instance);

  final AccountSession _account;
  final http.Client _client;
  final bool _ownsClient;
  final Duration refreshInterval;
  final _rooms = <RoomSession>{};
  Timer? _heartbeat;
  _Report? _report;
  bool _started = false;
  bool _disposed = false;
  bool _visible = true;
  bool _detached = false;
  bool _pending = false;
  bool _sending = false;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _account.addListener(_update);
    didChangeAppLifecycleState(
      binding.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  void trackRoom(RoomSession room) {
    if (!_started || _disposed || !_rooms.add(room)) return;
    room.addListener(_update);
    _update();
  }

  void forgetRoom(RoomSession room) {
    if (!_rooms.remove(room)) return;
    room.removeListener(_update);
    _update();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _detached = state == AppLifecycleState.detached;
    _update();
  }

  void _update() {
    if (!_started || _disposed) return;
    final token = _account.tokenForRoomEndpoint(AccountSession.officialOrigin);
    final roomCode = _detached
        ? null
        : _rooms.map((room) => room.presenceCode).nonNulls.lastOrNull;
    final report = token == null
        ? null
        : (
            token: token,
            status: roomCode != null
                ? 'in_room'
                : _visible
                ? 'online'
                : 'offline',
            roomCode: roomCode,
          );
    if (report == _report) return;
    _report = report;
    _heartbeat?.cancel();
    _pending = report != null;
    unawaited(_send());
  }

  Future<void> _send() async {
    final report = _report;
    if (_disposed || _sending || !_pending || report == null) return;
    _pending = false;
    _sending = true;
    var retryAfter = refreshInterval;
    try {
      final request =
          http.Request(
              'POST',
              AccountSession.officialOrigin.resolve('/v1/social/presence'),
            )
            ..followRedirects = false
            ..headers['Authorization'] = 'Bearer ${report.token}'
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode({
              'status': report.status,
              'roomCode': ?report.roomCode,
            });
      final status = await _client
          .send(request)
          .then((response) async {
            await response.stream.drain<void>();
            return response.statusCode;
          })
          .timeout(const Duration(seconds: 10));
      if (status == 401 || status == 404) {
        retryAfter = const Duration(minutes: 5);
      }
    } on Exception {
      // The server expires the previous status if the device is unreachable.
    } finally {
      _sending = false;
      if (!_disposed) {
        if (_pending) {
          unawaited(_send());
        } else if (_report == report && report.status != 'offline') {
          _heartbeat = Timer(retryAfter, () {
            _pending = true;
            unawaited(_send());
          });
        }
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _heartbeat?.cancel();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _account.removeListener(_update);
    }
    for (final room in _rooms) {
      room.removeListener(_update);
    }
    _rooms.clear();
    if (_ownsClient) _client.close();
  }
}
