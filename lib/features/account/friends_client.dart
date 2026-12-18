import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'account_session.dart';

enum FriendPresence {
  online('Online'),
  inRoom('En sala'),
  offline('Desconectado');

  const FriendPresence(this.label);

  final String label;

  static FriendPresence fromWire(Object? raw) => switch (raw) {
    'online' => online,
    'in_room' => inRoom,
    _ => offline,
  };
}

enum FriendRelation {
  none,
  incoming,
  outgoing,
  friend;

  static FriendRelation fromWire(Object? raw) => switch (raw) {
    'incoming' => incoming,
    'outgoing' => outgoing,
    'friend' => friend,
    _ => none,
  };
}

enum FriendRequestAction { accept, decline, cancel }

typedef Friend = ({AccountProfile profile, FriendPresence presence});
typedef FriendSearchResult = ({
  AccountProfile profile,
  FriendRelation relation,
});
typedef FriendRequests = ({
  List<AccountProfile> incoming,
  List<AccountProfile> outgoing,
});

final class RoomInvitation {
  const RoomInvitation({
    required this.id,
    required this.roomCode,
    required this.inviter,
    required this.expiresAtMs,
  });

  factory RoomInvitation.fromJson(Map<String, dynamic> data) {
    final id = data['id'];
    final code = data['roomCode'];
    final inviter = data['inviter'];
    final expiresAt = data['expiresAtMs'];
    if (id is! String ||
        id.isEmpty ||
        code is! String ||
        code.length != 8 ||
        inviter is! Map<String, dynamic> ||
        expiresAt is! int) {
      throw const FormatException('Invalid room invitation');
    }
    return RoomInvitation(
      id: id,
      roomCode: code,
      inviter: AccountProfile.fromJson(inviter),
      expiresAtMs: expiresAt,
    );
  }

  final String id;
  final String roomCode;
  final AccountProfile inviter;
  final int expiresAtMs;
}

class FriendsException implements Exception {
  const FriendsException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;
}

class FriendsClient {
  FriendsClient(this._session, {http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final AccountSession _session;
  final http.Client _client;
  final bool _ownsClient;

  Future<List<Friend>> friends() async {
    final data = await _request('GET', const ['friends']);
    return [
      for (final item in _records(data, 'friends'))
        (
          profile: AccountProfile.fromJson(item),
          presence: FriendPresence.fromWire(item['presence']),
        ),
    ];
  }

  Future<FriendRequests> requests() async {
    final data = await _request('GET', const ['requests']);
    return (
      incoming: _records(
        data,
        'incoming',
      ).map(AccountProfile.fromJson).toList(),
      outgoing: _records(
        data,
        'outgoing',
      ).map(AccountProfile.fromJson).toList(),
    );
  }

  Future<List<FriendSearchResult>> search(String query) async {
    final data = await _request(
      'GET',
      const ['search'],
      query: {'q': query.trim()},
    );
    return [
      for (final item in _records(data, 'results'))
        (
          profile: AccountProfile.fromJson(item),
          relation: FriendRelation.fromWire(item['relation']),
        ),
    ];
  }

  Future<void> sendRequest(String accountId) =>
      _request('POST', const ['requests'], body: {'accountId': accountId});

  Future<void> respond(String accountId, FriendRequestAction action) =>
      _request('PATCH', ['requests', accountId], body: {'action': action.name});

  Future<void> removeFriend(String accountId) =>
      _request('DELETE', ['friends', accountId]);

  Future<List<RoomInvitation>> roomInvitations() async {
    final data = await _request('GET', const ['room-invitations']);
    final now = DateTime.now().millisecondsSinceEpoch;
    return _records(data, 'invitations')
        .map(RoomInvitation.fromJson)
        .where((invitation) => invitation.expiresAtMs > now)
        .toList(growable: false);
  }

  Future<void> inviteToRoom(String accountId, String roomCode) => _request(
    'POST',
    const ['room-invitations'],
    body: {'accountId': accountId, 'roomCode': roomCode},
  );

  Future<void> dismissRoomInvitation(String invitationId) =>
      _request('DELETE', ['room-invitations', invitationId]);

  Future<Map<String, dynamic>> _request(
    String method,
    List<String> path, {
    Map<String, String>? query,
    Map<String, String>? body,
  }) async {
    final origin = AccountSession.officialOrigin;
    final token = _session.tokenForRoomEndpoint(origin);
    if (token == null) {
      throw const FriendsException('Inicia sesión para usar Amigos.');
    }
    final url = origin.replace(
      pathSegments: ['v1', 'social', ...path],
      queryParameters: query,
    );
    final request = http.Request(method, url)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 401) {
      throw const FriendsException(
        'Tu sesión caducó. Vuelve a iniciar sesión.',
        statusCode: 401,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final raw = _object(response);
      final message = raw?['message'];
      throw FriendsException(
        message is String && message.isNotEmpty && message.length <= 200
            ? message
            : path.first == 'room-invitations'
            ? 'Las invitaciones de sala no están disponibles en este momento.'
            : 'El servicio de amigos no está disponible en este momento.',
        statusCode: response.statusCode,
      );
    }
    if (method != 'GET' && response.bodyBytes.isEmpty) return const {};
    return _object(response) ??
        (throw const FormatException('Invalid social response'));
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

Map<String, dynamic>? _object(http.Response response) {
  try {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Iterable<Map<String, dynamic>> _records(Map<String, dynamic> data, String key) {
  final list = data[key];
  if (list is! List) throw const FormatException('Missing social list');
  return list.map((item) {
    if (item is! Map<String, dynamic>) {
      throw const FormatException('Invalid social record');
    }
    return item;
  });
}
