import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

const _roomPath = '/v1/rooms';
const _officialRoomHost =
    'manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev';
const _roomCodeLength = 8;
const roomNameLimit = 30;
const roomChatLimit = 400;
const _chatHistoryLimit = 60;
final _roomCodePattern = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$');
final _accountIdPattern = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  caseSensitive: false,
);

String normalizeRoomCode(String value) =>
    value.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

bool isRoomCode(String value) =>
    _roomCodePattern.hasMatch(normalizeRoomCode(value));

Uri? parseRoomEndpoint(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'wss')) {
    return null;
  }
  if (uri.host == 'localhost' ||
      InternetAddress.tryParse(uri.host)?.isLoopback == true) {
    return null;
  }
  return _socketEndpoint(uri);
}

Uri? _socketEndpoint(Uri uri) {
  if (uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !const {'', '/', _roomPath, '$_roomPath/'}.contains(uri.path)) {
    return null;
  }
  if (uri.scheme == 'https' || uri.scheme == 'wss') {
    return uri.replace(scheme: 'wss', path: _roomPath);
  }
  if (uri.scheme == 'ws' &&
      InternetAddress.tryParse(uri.host)?.isLoopback == true) {
    return uri.replace(path: _roomPath);
  }
  return null;
}

bool isOfficialRoomEndpoint(Uri endpoint) {
  final socket = _socketEndpoint(endpoint);
  return socket != null &&
      socket.scheme == 'wss' &&
      socket.host == _officialRoomHost &&
      (!socket.hasPort || socket.port == 443);
}

final class RoomException implements Exception {
  const RoomException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

final class RoomMedia {
  const RoomMedia({
    required this.animeId,
    required this.episode,
    required this.sourceId,
    required this.language,
  });

  factory RoomMedia._fromJson(Map<String, Object?> json) => RoomMedia(
    animeId: _integer(json, 'animeId', minimum: 1),
    episode: _integer(json, 'episode', minimum: 1),
    sourceId: _string(json, 'sourceId'),
    language: _string(json, 'language'),
  );

  final int animeId;
  final int episode;
  final String sourceId;
  final String language;

  Map<String, Object?> _toJson() => {
    'animeId': animeId,
    'episode': episode,
    'sourceId': sourceId,
    'language': language,
  };

  @override
  bool operator ==(Object other) =>
      other is RoomMedia &&
      animeId == other.animeId &&
      episode == other.episode &&
      sourceId == other.sourceId &&
      language == other.language;

  @override
  int get hashCode => Object.hash(animeId, episode, sourceId, language);
}

final class RoomPlaybackState {
  const RoomPlaybackState({
    required this.media,
    required this.position,
    required this.playing,
    required this.revision,
    required this.updatedAtMs,
  });

  factory RoomPlaybackState._fromJson(Map<String, Object?> json) =>
      RoomPlaybackState(
        media: RoomMedia._fromJson(_object(json['media'])),
        position: Duration(milliseconds: _integer(json, 'positionMs')),
        playing: _boolean(json, 'playing'),
        revision: _integer(json, 'revision'),
        updatedAtMs: _integer(json, 'updatedAtMs'),
      );

  final RoomMedia media;
  final Duration position;
  final bool playing;
  final int revision;
  final int updatedAtMs;

  Duration positionAt(int serverTimeMs) => playing
      ? position +
            Duration(milliseconds: math.max(0, serverTimeMs - updatedAtMs))
      : position;
}

final class RoomChatQuote {
  const RoomChatQuote({
    required this.id,
    required this.name,
    required this.text,
  });

  final String id;
  final String name;
  final String text;

  static RoomChatQuote? _fromJson(Object? raw) {
    if (raw
        case {
          'id': final String id,
          'name': final String name,
          'text': final String text,
        }
        when id.isNotEmpty && name.isNotEmpty && text.isNotEmpty) {
      return RoomChatQuote(id: id, name: name, text: text);
    }
    return null;
  }
}

enum RoomChatKind { chat, join, leave }

final class RoomChatMessage {
  const RoomChatMessage({
    required this.id,
    required this.name,
    required this.text,
    required this.sentAtMs,
    required this.isHost,
    this.senderId,
    this.avatarUrl,
    this.countryCode,
    this.replyTo,
    this.authenticated = false,
    this.premium = false,
    this.kind = RoomChatKind.chat,
  });

  factory RoomChatMessage._fromJson(Map<String, Object?> json) =>
      RoomChatMessage(
        id: _string(json, 'id'),
        name: _string(json, 'name'),
        text: _string(json, 'text'),
        sentAtMs: _integer(json, 'sentAtMs'),
        isHost: _isHostRole(json),
        senderId: json['senderId'] is String
            ? json['senderId'] as String
            : null,
        avatarUrl: _avatarUrl(json['avatarUrl']),
        countryCode: _roomCountryCode(json['country']),
        replyTo: RoomChatQuote._fromJson(json['replyTo']),
        authenticated: json['authenticated'] == true,
        premium: json['tier'] == 'premium',
        kind: switch (json['kind']) {
          'join' => RoomChatKind.join,
          'leave' => RoomChatKind.leave,
          _ => RoomChatKind.chat,
        },
      );

  final String id;
  final String name;
  final String text;
  final int sentAtMs;
  final bool isHost;
  final String? senderId;
  final String? avatarUrl;
  final String? countryCode;
  final RoomChatQuote? replyTo;
  final bool authenticated;
  final bool premium;
  final RoomChatKind kind;
}

final class RoomParticipant {
  const RoomParticipant({
    required this.id,
    required this.name,
    required this.isHost,
    this.avatarUrl,
    this.countryCode,
    this.authenticated = false,
    this.premium = false,
  });

  factory RoomParticipant._fromJson(Map<String, Object?> json) =>
      RoomParticipant(
        id: _string(json, 'id'),
        name: _string(json, 'name'),
        isHost: _isHostRole(json),
        avatarUrl: _avatarUrl(json['avatarUrl']),
        countryCode: _roomCountryCode(json['country']),
        authenticated: json['authenticated'] == true,
        premium: json['tier'] == 'premium',
      );

  final String id;
  final String name;
  final bool isHost;
  final String? avatarUrl;
  final String? countryCode;
  final bool authenticated;
  final bool premium;

  @override
  bool operator ==(Object other) =>
      other is RoomParticipant &&
      id == other.id &&
      name == other.name &&
      isHost == other.isHost &&
      avatarUrl == other.avatarUrl &&
      countryCode == other.countryCode &&
      authenticated == other.authenticated &&
      premium == other.premium;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    isHost,
    avatarUrl,
    countryCode,
    authenticated,
    premium,
  );
}

enum RoomConnectionStatus { connected, reconnecting, ended }

class RoomSession extends ChangeNotifier {
  RoomSession._(this._endpoint, this._sessionToken);

  final Uri _endpoint;
  final String? _sessionToken;
  final _clock = Stopwatch()..start();
  WebSocket? _socket;
  HttpClient? _connectingClient;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  Completer<void>? _handshake;
  Completer<void>? _leaveConfirmation;
  Future<void>? _leaving;
  int? _retrySinceMs;
  int _retryCount = 0;
  int _serverClockOffsetMs = 0;
  int _lastClockProbeMs = 0;
  ({int sentAtMs, int elapsedMs})? _pendingPing;
  RoomConnectionStatus _status = RoomConnectionStatus.reconnecting;
  String? _errorMessage;
  String? _resumeToken;
  String? _participantId;
  late String _code;
  late bool _isHost;
  bool _isPublic = false;
  ({bool value, Completer<void> confirmation})? _visibilityChange;
  late RoomPlaybackState _state;
  bool _hostConnected = false;
  int _members = 0;
  List<RoomChatMessage> _messages = const [];
  List<RoomParticipant> _participants = const [];
  bool _disposeStarted = false;

  String get code => _code;
  bool get isHost => _isHost;
  bool get isPublic => _isPublic;
  String? get presenceCode => canInviteFriends ? _code : null;
  String? get participantId => _participantId;
  RoomPlaybackState get state => _state;
  List<RoomChatMessage> get messages => _messages;
  List<RoomParticipant> get participants => _participants;
  int get members => _members;
  bool get hostConnected => _hostConnected;
  bool get connected => _status == RoomConnectionStatus.connected;
  bool get canInviteFriends => connected && _sessionToken != null;
  RoomConnectionStatus get status => _status;
  String? get errorMessage => _errorMessage;

  static Future<RoomSession> create({
    required Uri endpoint,
    required String name,
    required RoomMedia media,
    required Duration position,
    required bool playing,
    String? sessionToken,
  }) => _start(endpoint, {
    'type': 'create',
    'name': _memberName(name),
    'media': media._toJson(),
    'positionMs': math.max(0, position.inMilliseconds),
    'playing': playing,
  }, sessionToken: sessionToken);

  static Future<RoomSession> join({
    required Uri endpoint,
    required String code,
    required String name,
    required String sessionToken,
  }) async {
    if (sessionToken.trim().isEmpty) {
      throw const RoomException(
        'Inicia sesión para unirte a una sala.',
        code: 'account_required',
      );
    }
    final normalized = normalizeRoomCode(code);
    if (!_roomCodePattern.hasMatch(normalized)) {
      throw const RoomException('Introduce un código de sala válido.');
    }
    return _start(endpoint, {
      'type': 'join',
      'name': _memberName(name),
      'code': normalized,
    }, sessionToken: sessionToken);
  }

  static Future<RoomSession> _start(
    Uri endpoint,
    Map<String, Object?> command, {
    String? sessionToken,
    Duration timeout = const Duration(seconds: 75),
  }) async {
    final socketEndpoint = _socketEndpoint(endpoint);
    if (socketEndpoint == null) {
      throw const RoomException(
        'La dirección del servicio de salas no es válida.',
      );
    }
    final session = RoomSession._(
      socketEndpoint,
      isOfficialRoomEndpoint(socketEndpoint) ? sessionToken : null,
    );
    try {
      await session._connect(command, timeout);
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  static Future<RoomSession> joinFriend({
    required Uri endpoint,
    required String friendId,
    required String name,
    required String sessionToken,
  }) async {
    if (sessionToken.trim().isEmpty || !isOfficialRoomEndpoint(endpoint)) {
      throw const RoomException(
        'Inicia sesión en el servicio oficial para unirte a un amigo.',
        code: 'account_required',
      );
    }
    if (!_accountIdPattern.hasMatch(friendId)) {
      throw const RoomException('La cuenta de tu amigo no es válida.');
    }
    return _start(
      endpoint,
      {'type': 'join_friend', 'friendId': friendId, 'name': _memberName(name)},
      sessionToken: sessionToken,
      timeout: const Duration(seconds: 12),
    );
  }

  Duration estimatedPosition() =>
      _state.positionAt(_clock.elapsedMilliseconds + _serverClockOffsetMs);

  Future<void> setVisibility(bool isPublic) async {
    if (!connected || !_isHost) {
      throw const RoomException(
        'Solo el anfitrión conectado puede cambiar el estado de la sala.',
      );
    }
    if (isPublic == _isPublic || _visibilityChange != null) return;
    final change = (value: isPublic, confirmation: Completer<void>());
    _visibilityChange = change;
    try {
      _send({'type': 'visibility', 'isPublic': isPublic});
      await change.confirmation.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw const RoomException(
          'La sala tardó demasiado en confirmar el cambio de estado.',
        ),
      );
    } finally {
      _visibilityChange = null;
    }
  }

  void publishPlayback({
    required RoomMedia media,
    required Duration position,
    required bool playing,
  }) {
    if (!connected || !_isHost) return;
    _send({
      'type': 'state',
      'media': media._toJson(),
      'positionMs': math.max(0, position.inMilliseconds),
      'playing': playing,
    });
  }

  void sendChat(String text, {String? replyToId}) {
    final message = text.trim();
    if (!connected || message.isEmpty) return;
    if (message.runes.length > roomChatLimit) {
      _errorMessage = 'El mensaje admite hasta $roomChatLimit caracteres.';
      notifyListeners();
      return;
    }
    _send({'type': 'chat', 'text': message, 'replyToId': ?replyToId});
  }

  void makeHost(String participantId) {
    if (!connected || !_isHost || participantId == _participantId) return;
    _send({'type': 'promote', 'participantId': participantId});
  }

  void kickParticipant(String participantId) {
    if (!connected || !_isHost || participantId == _participantId) return;
    _send({'type': 'kick', 'participantId': participantId});
  }

  void banParticipant(String participantId) {
    if (!connected || !_isHost || participantId == _participantId) return;
    _send({'type': 'ban', 'participantId': participantId});
  }

  Future<void> leave() => _leaving ??= _leave();

  Future<void> _leave() async {
    if (connected && _socket?.readyState == WebSocket.open) {
      final confirmation = _leaveConfirmation = Completer<void>();
      try {
        _send({'type': 'leave'});
        // The server closes this connection after receiving a deliberate exit.
        await confirmation.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
      } finally {
        _leaveConfirmation = null;
        await _end();
      }
    } else {
      await _end();
    }
  }

  @override
  void dispose() {
    _disposeStarted = true;
    unawaited(_end());
    super.dispose();
  }

  Future<void> _connect(Map<String, Object?> command, Duration timeout) async {
    final client = HttpClient()..connectionTimeout = timeout;
    _connectingClient = client;
    final action = command['type'] as String;
    WebSocket? socket;
    try {
      socket = await WebSocket.connect(
        _endpoint.toString(),
        headers: {
          'X-Manu-Room-Action': action,
          if (command['code'] case final String code) 'X-Manu-Room-Code': code,
          if (command['friendId'] case final String friendId)
            'X-Manu-Room-Friend': friendId,
          if (_sessionToken case final token?) 'Authorization': 'Bearer $token',
        },
        customClient: client,
      ).timeout(timeout);
      if (_status == RoomConnectionStatus.ended) {
        throw const RoomException('Se cerró la conexión con la sala.');
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 20);
      final handshake = Completer<void>();
      _handshake = handshake;
      _subscription = socket.listen(
        (frame) => _receive(socket!, frame, handshake),
        onDone: () => _connectionLost(socket!, handshake),
        onError: (Object _) => _connectionLost(socket!, handshake),
      );
      final ready = handshake.future.timeout(const Duration(seconds: 10));
      socket.add(jsonEncode(command));
      await ready;
    } catch (error) {
      if (socket != null) {
        if (identical(_socket, socket)) {
          _socket = null;
          final subscription = _subscription;
          _subscription = null;
          if (subscription != null) unawaited(subscription.cancel());
        }
        unawaited(_close(socket));
      }
      if (error is RoomException) rethrow;
      if (error is WebSocketException) {
        if (error.httpStatusCode == HttpStatus.forbidden &&
            action == 'create') {
          throw const RoomException(
            'Solo las cuentas Premium pueden crear salas.',
            code: 'premium_required',
          );
        }
        if (error.httpStatusCode == HttpStatus.unauthorized) {
          throw const RoomException(
            'Tu sesión ya no es válida. Vuelve a iniciar sesión.',
            code: 'invalid_session',
          );
        }
        if (action == 'join_friend') {
          if (error.httpStatusCode == HttpStatus.forbidden) {
            throw const RoomException(
              'Solo puedes entrar si la sala es pública o tienes una invitación.',
              code: 'room_private',
            );
          }
          if (error.httpStatusCode == HttpStatus.notFound) {
            throw const RoomException(
              'Tu amigo no está en una sala activa.',
              code: 'room_not_found',
            );
          }
        }
        if (error.httpStatusCode == HttpStatus.notFound && action != 'create') {
          throw const RoomException(
            'No se encontró una sala activa con ese código.',
            code: 'room_not_found',
          );
        }
        if (error.httpStatusCode == HttpStatus.tooManyRequests) {
          throw const RoomException(
            'El servicio recibió demasiadas solicitudes. Inténtalo más tarde.',
            code: 'rate_limited',
          );
        }
      }
      throw const RoomException(
        'No se pudo conectar con el servicio de salas.',
      );
    } finally {
      client.close(force: true);
      if (identical(_connectingClient, client)) _connectingClient = null;
    }
  }

  void _receive(WebSocket socket, Object? frame, Completer<void> handshake) {
    if (!identical(_socket, socket) || frame is! String) return;
    try {
      final data = _object(jsonDecode(frame));
      switch (data['type']) {
        case 'room':
          if (!handshake.isCompleted) _acceptRoom(data, handshake);
        case 'state':
          if (!handshake.isCompleted) return;
          final state = RoomPlaybackState._fromJson(_object(data['state']));
          if (state.revision > _state.revision) {
            _state = state;
            if (_clock.elapsedMilliseconds - _lastClockProbeMs >= 300000) {
              _ping();
            }
            notifyListeners();
          }
        case 'presence':
          if (!handshake.isCompleted) return;
          final members = _integer(data, 'members');
          final hostConnected = _boolean(data, 'hostConnected');
          final participants = _roomParticipants(data['participants']);
          if (_members == members &&
              _hostConnected == hostConnected &&
              listEquals(_participants, participants)) {
            return;
          }
          _members = members;
          _hostConnected = hostConnected;
          final self = participants
              .where((participant) => participant.id == _participantId)
              .firstOrNull;
          if (self != null) _isHost = self.isHost;
          _participants = participants;
          notifyListeners();
        case 'visibility':
          if (!handshake.isCompleted) return;
          final isPublic = _boolean(data, 'isPublic');
          final change = _visibilityChange;
          if (change != null &&
              change.value == isPublic &&
              !change.confirmation.isCompleted) {
            change.confirmation.complete();
          }
          if (_isPublic != isPublic) {
            _isPublic = isPublic;
            notifyListeners();
          }
        case 'message':
          if (!handshake.isCompleted) return;
          final message = RoomChatMessage._fromJson(_object(data['message']));
          if (_messages.any((item) => item.id == message.id)) return;
          _messages = _recentMessages([..._messages, message]);
          notifyListeners();
        case 'pong':
          _receivePong(data);
        case 'error':
          final error = RoomException(
            _string(data, 'message'),
            code: _string(data, 'code'),
          );
          if (!handshake.isCompleted) {
            handshake.completeError(error);
          } else if (data['operation'] == 'visibility') {
            _rejectVisibilityChange(error);
          } else {
            _errorMessage = error.message;
            notifyListeners();
          }
        case 'ended':
          final message = _string(data, 'message');
          if (!handshake.isCompleted) {
            handshake.completeError(
              RoomException(message, code: 'room_not_found'),
            );
          } else {
            unawaited(_end(message));
          }
        case 'removed':
          unawaited(_end(_string(data, 'message')));
      }
    } on FormatException {
      if (!handshake.isCompleted) {
        handshake.completeError(
          const RoomException('El servicio devolvió una respuesta inválida.'),
        );
      }
    }
  }

  void _acceptRoom(Map<String, Object?> data, Completer<void> handshake) {
    final state = RoomPlaybackState._fromJson(_object(data['state']));
    final code = _string(data, 'code');
    final token = _string(data, 'resumeToken');
    final host = _isHostRole(data);
    final serverTimeMs = _integer(data, 'serverTimeMs');
    final members = _integer(data, 'members');
    final hostConnected = _boolean(data, 'hostConnected');
    final participantId = data['participantId'] is String
        ? data['participantId'] as String
        : null;
    final chat = data['messages'];
    if (code.length != _roomCodeLength ||
        !_roomCodePattern.hasMatch(code) ||
        token.isEmpty ||
        chat is! List) {
      throw const FormatException('Invalid room snapshot');
    }
    final messages = _recentMessages([
      for (final entry in chat) RoomChatMessage._fromJson(_object(entry)),
    ]);
    final participants = _roomParticipants(data['participants']);

    _state = state;
    _code = code;
    _resumeToken = token;
    _participantId = participantId;
    _isHost = host;
    _isPublic = data['isPublic'] == true;
    _members = members;
    _hostConnected = hostConnected;
    _messages = messages;
    _participants = participants;
    _serverClockOffsetMs = serverTimeMs - _clock.elapsedMilliseconds;
    _retrySinceMs = null;
    _retryCount = 0;
    _errorMessage = null;
    _status = RoomConnectionStatus.connected;
    handshake.complete();
    _ping();
    notifyListeners();
  }

  void _ping() {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    _lastClockProbeMs = _clock.elapsedMilliseconds;
    _pendingPing = (sentAtMs: stamp, elapsedMs: _lastClockProbeMs);
    _send({'type': 'ping', 'sentAtMs': stamp});
  }

  void _receivePong(Map<String, Object?> data) {
    final ping = _pendingPing;
    if (ping == null || ping.sentAtMs != _integer(data, 'sentAtMs')) return;
    _pendingPing = null;
    final received = _clock.elapsedMilliseconds;
    final roundTrip = received - ping.elapsedMs;
    if (roundTrip > 5000) return;
    _serverClockOffsetMs =
        _integer(data, 'serverTimeMs') + roundTrip ~/ 2 - received;
  }

  void _send(Map<String, Object?> message) {
    final socket = _socket;
    if (socket?.readyState == WebSocket.open) socket!.add(jsonEncode(message));
  }

  void _rejectVisibilityChange(RoomException error) {
    final confirmation = _visibilityChange?.confirmation;
    if (confirmation != null && !confirmation.isCompleted) {
      confirmation.completeError(error);
    }
  }

  void _connectionLost(WebSocket socket, Completer<void> handshake) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    unawaited(_close(socket));
    if (!handshake.isCompleted) {
      handshake.completeError(
        const RoomException('Se interrumpió la conexión con la sala.'),
      );
      return;
    }
    if (_confirmLeave()) return;
    if (!connected || _resumeToken == null) return;
    _rejectVisibilityChange(
      const RoomException('Se interrumpió la conexión con la sala.'),
    );
    _pendingPing = null;
    _status = RoomConnectionStatus.reconnecting;
    _errorMessage = null;
    _retrySinceMs = _clock.elapsedMilliseconds;
    notifyListeners();
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_status != RoomConnectionStatus.reconnecting) return;
    final since = _retrySinceMs;
    if (since == null) return;
    if (_clock.elapsedMilliseconds - since >= 85000) {
      unawaited(_end('No se pudo recuperar la conexión con la sala.'));
      return;
    }
    final delay = Duration(
      milliseconds: 500 * (1 << math.min(_retryCount++, 4)),
    );
    _retry = Timer(delay, () => unawaited(_resume()));
  }

  Future<void> _resume() async {
    if (_status != RoomConnectionStatus.reconnecting) return;
    try {
      await _connect({
        'type': 'resume',
        'code': _code,
        'resumeToken': _resumeToken,
      }, const Duration(seconds: 8));
    } on RoomException catch (error) {
      if (error.code == 'room_not_found' || error.code == 'invalid_session') {
        await _end(error.message);
      } else {
        _scheduleRetry();
      }
    }
  }

  bool _confirmLeave() {
    final confirmation = _leaveConfirmation;
    if (confirmation == null) return false;
    if (!confirmation.isCompleted) confirmation.complete();
    return true;
  }

  Future<void> _end([String? message]) async {
    if (_status == RoomConnectionStatus.ended) return;
    _status = RoomConnectionStatus.ended;
    _errorMessage = message;
    _confirmLeave();
    _rejectVisibilityChange(
      RoomException(message ?? 'Se cerró la conexión con la sala.'),
    );
    _resumeToken = null;
    _retry?.cancel();
    _connectingClient?.close(force: true);
    final handshake = _handshake;
    if (handshake != null && !handshake.isCompleted) {
      handshake.completeError(
        const RoomException('Se cerró la conexión con la sala.'),
      );
    }
    final socket = _socket;
    _socket = null;
    final subscription = _subscription;
    _subscription = null;
    if (!_disposeStarted) notifyListeners();
    if (socket != null) await _close(socket);
    if (subscription != null) await subscription.cancel();
  }
}

Future<void> _close(WebSocket socket) async {
  try {
    await socket
        .close(WebSocketStatus.normalClosure)
        .timeout(const Duration(seconds: 2));
  } on Exception {
    // The peer may have already disconnected.
  }
}

String _memberName(String value) {
  final name = value.trim();
  if (name.isEmpty || name.runes.length > roomNameLimit) {
    throw const RoomException(
      'Introduce un nombre de hasta $roomNameLimit caracteres.',
    );
  }
  return name;
}

Map<String, Object?> _object(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const FormatException('Expected object');
}

String _string(Map<String, Object?> data, String key) {
  if (data[key] case final String value) return value;
  throw FormatException('Expected string: $key');
}

int _integer(Map<String, Object?> data, String key, {int minimum = 0}) {
  if (data[key] case final int value when value >= minimum) return value;
  throw FormatException('Expected integer: $key');
}

bool _boolean(Map<String, Object?> data, String key) {
  if (data[key] case final bool value) return value;
  throw FormatException('Expected boolean: $key');
}

bool _isHostRole(Map<String, Object?> data) => switch (data['role']) {
  'host' => true,
  'guest' => false,
  _ => throw const FormatException('Invalid room role'),
};

List<RoomChatMessage> _recentMessages(List<RoomChatMessage> messages) =>
    List.unmodifiable(
      messages.skip(math.max(0, messages.length - _chatHistoryLimit)),
    );

List<RoomParticipant> _roomParticipants(Object? raw) {
  if (raw == null) return const [];
  if (raw is! List<Object?>) {
    throw const FormatException('Invalid participants');
  }
  return List.unmodifiable([
    for (final entry in raw) RoomParticipant._fromJson(_object(entry)),
  ]);
}

String? _avatarUrl(Object? raw) {
  if (raw is! String || raw.length > 2048) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  if (uri.host == _officialRoomHost && uri.path.startsWith('/v1/avatars/')) {
    return raw;
  }
  if (uri.host == 'googleusercontent.com' ||
      uri.host.endsWith('.googleusercontent.com')) {
    return raw;
  }
  return null;
}

String? _roomCountryCode(Object? raw) {
  if (raw is! String) return null;
  final code = raw.toUpperCase();
  if (code.length != 2 || code == 'XX') return null;
  if (code.codeUnits.any((unit) => unit < 65 || unit > 90)) return null;
  return code;
}
