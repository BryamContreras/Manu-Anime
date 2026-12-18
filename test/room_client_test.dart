import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/rooms/room_client.dart';

void main() {
  test('normalizes an online endpoint and a shared room code', () {
    final endpoint = Uri.parse('wss://salas.ejemplo.workers.dev/v1/rooms');
    expect(parseRoomEndpoint(' https://salas.ejemplo.workers.dev/ '), endpoint);
    expect(
      parseRoomEndpoint('wss://salas.ejemplo.workers.dev/v1/rooms/'),
      endpoint,
    );
    expect(parseRoomEndpoint('http://salas.ejemplo.workers.dev'), isNull);
    expect(parseRoomEndpoint('https://127.0.0.1'), isNull);
    expect(
      parseRoomEndpoint('https://salas.ejemplo.workers.dev/?t=clave'),
      isNull,
    );
    expect(normalizeRoomCode(' abcD-23 EF '), 'ABCD23EF');
    expect(isRoomCode(' abcD-23 EF '), isTrue);
    expect(isRoomCode('ABCD0123'), isFalse);
  });

  test('account authorization belongs to the exact official room origin', () {
    const origin = 'manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev';
    expect(isOfficialRoomEndpoint(Uri.parse('https://$origin')), isTrue);
    expect(
      isOfficialRoomEndpoint(Uri.parse('wss://$origin:443/v1/rooms')),
      isTrue,
    );
    expect(
      isOfficialRoomEndpoint(Uri.parse('wss://$origin:444/v1/rooms')),
      isFalse,
    );
    expect(
      isOfficialRoomEndpoint(Uri.parse('wss://other.$origin/v1/rooms')),
      isFalse,
    );
    expect(
      isOfficialRoomEndpoint(Uri.parse('wss://$origin/another-path')),
      isFalse,
    );
  });

  test(
    'a guest receives playback and chat, rejects stale state and reconnects',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sockets = <WebSocket>[];
      final commands = <Map<String, dynamic>>[];
      final routeHeaders = <(String?, String?)>[];
      final resumed = Completer<void>();
      final left = Completer<void>();
      final arrivedChat = _chat('first', 'Bienvenido');
      final join = {..._chat('member-joined', 'Se ha unido'), 'kind': 'join'};
      final leave = {..._chat('member-left', 'Se ha ido'), 'kind': 'leave'};
      server.listen((request) async {
        routeHeaders.add((
          request.headers.value('X-Manu-Room-Action'),
          request.headers.value('X-Manu-Room-Code'),
        ));
        expect(request.headers.value('X-Manu-Room-Token'), isNull);
        expect(request.headers.value('Authorization'), isNull);
        expect(request.uri.hasQuery, isFalse);
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.listen((frame) {
          final command = jsonDecode(frame as String) as Map<String, dynamic>;
          commands.add(command);
          switch (command['type']) {
            case 'join':
              _write(socket, _room(revision: 1, messages: [arrivedChat]));
            case 'resume':
              _write(
                socket,
                _room(revision: 4, messages: [arrivedChat, join, leave]),
              );
              resumed.complete();
            case 'ping':
              _write(socket, {
                'type': 'pong',
                'sentAtMs': command['sentAtMs'],
                'serverTimeMs': _now(),
              });
            case 'chat':
              _write(socket, {
                'type': 'message',
                'message': {
                  ..._chat('reply', command['text'] as String),
                  'replyTo': {
                    'id': command['replyToId'],
                    'name': arrivedChat['name'],
                    'text': arrivedChat['text'],
                  },
                },
              });
            case 'leave':
              left.complete();
          }
        });
      });

      final session = await RoomSession.join(
        endpoint: Uri.parse('ws://127.0.0.1:${server.port}'),
        code: 'abcd-23ef',
        name: 'Invitado',
        sessionToken: 'official-origin-only',
      );
      addTearDown(session.dispose);
      expect(session.isHost, isFalse);
      expect(session.isPublic, isFalse);
      expect(session.code, 'ABCD23EF');
      expect(session.hostConnected, isTrue);
      expect(session.messages.single.text, 'Bienvenido');
      expect(session.estimatedPosition(), const Duration(seconds: 5));
      expect(session.state.media.animeId, 7);
      expect(session.participants, isEmpty);

      final first = sockets.single;
      await expectLater(
        session.setVisibility(true),
        throwsA(isA<RoomException>()),
      );
      _write(first, {'type': 'visibility', 'isPublic': true});
      await _until(session, () => session.isPublic);
      expect(
        commands.where((message) => message['type'] == 'visibility'),
        isEmpty,
      );
      _write(first, {
        'type': 'state',
        'state': _state(revision: 3, playing: true),
        'serverTimeMs': _now(),
      });
      _write(first, {
        'type': 'state',
        'state': _state(revision: 2, episode: 8),
        'serverTimeMs': _now(),
      });
      _write(first, {
        'type': 'presence',
        'members': 3,
        'hostConnected': true,
        'participants': [
          {
            'id': 'member-1',
            'name': 'Anfitrión',
            'role': 'host',
            'avatarUrl': 'https://lh3.googleusercontent.com/test',
            'authenticated': true,
          },
        ],
      });
      await _until(session, () => session.members == 3);
      final participant = session.participants.single;
      expect(participant.name, 'Anfitrión');
      expect(participant.authenticated, isTrue);
      expect(participant.avatarUrl, 'https://lh3.googleusercontent.com/test');
      expect(session.state.revision, 3);
      expect(session.state.media.episode, 2);
      expect(
        session.estimatedPosition().inMilliseconds,
        greaterThanOrEqualTo(5000),
      );

      session.publishPlayback(
        media: session.state.media,
        position: const Duration(seconds: 50),
        playing: false,
      );
      session.sendChat('  ¿Listo?  ', replyToId: session.messages.single.id);
      await _until(session, () => session.messages.length == 2);
      expect(session.messages.last.text, '¿Listo?');
      expect(session.messages.last.replyTo?.id, 'first');
      expect(session.messages.last.replyTo?.name, arrivedChat['name']);
      expect(session.messages.last.replyTo?.text, 'Bienvenido');
      expect(commands.where((message) => message['type'] == 'state'), isEmpty);

      _write(first, {'type': 'message', 'message': join});
      _write(first, {'type': 'message', 'message': leave});
      await _until(session, () => session.messages.length == 4);
      expect(session.messages[2].kind, RoomChatKind.join);
      expect(session.messages[3].kind, RoomChatKind.leave);
      expect(session.messages[2].name, 'Anfitrión');

      final reconnecting = _until(session, () => !session.connected);
      await first.close(WebSocketStatus.goingAway);
      await reconnecting;
      expect(session.status, RoomConnectionStatus.reconnecting);
      await resumed.future;
      await _until(session, () => session.connected);
      expect(session.isPublic, isFalse);
      expect(session.state.revision, 4);
      expect(session.messages.map((message) => message.kind), [
        RoomChatKind.chat,
        RoomChatKind.join,
        RoomChatKind.leave,
      ]);
      final resume = commands.singleWhere(
        (message) => message['type'] == 'resume',
      );
      expect(resume['resumeToken'], 'test-resume-token');
      expect(resume['code'], 'ABCD23EF');
      expect(routeHeaders, [('join', 'ABCD23EF'), ('resume', 'ABCD23EF')]);

      final leaving = session.leave();
      await left.future;
      expect(session.connected, isTrue);
      await sockets.last.close(WebSocketStatus.normalClosure);
      await leaving;
      expect(session.status, RoomConnectionStatus.ended);
    },
  );

  test('rejects a join without an account token before connecting', () async {
    await expectLater(
      RoomSession.join(
        endpoint: Uri.parse('wss://salas.example/v1/rooms'),
        code: 'ABCD23EF',
        name: 'Ana',
        sessionToken: '',
      ),
      throwsA(
        isA<RoomException>().having(
          (error) => error.code,
          'code',
          'account_required',
        ),
      ),
    );
  });

  test('a failed room join reports the server error', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {
        _write(socket, {
          'type': 'error',
          'code': 'room_not_found',
          'message': 'Esta sala ya no existe.',
        });
        unawaited(socket.close(WebSocketStatus.policyViolation));
      });
    });
    await expectLater(
      RoomSession.join(
        endpoint: Uri.parse('ws://127.0.0.1:${server.port}'),
        code: 'ABCD23EF',
        name: 'Invitado',
        sessionToken: 'fixture',
      ),
      throwsA(
        isA<RoomException>().having(
          (error) => error.code,
          'code',
          'room_not_found',
        ),
      ),
    );
  });

  test('an expired Cloudflare room is reported at upgrade time', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      expect(request.headers.value('X-Manu-Room-Action'), 'join');
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    await expectLater(
      RoomSession.join(
        endpoint: Uri.parse('ws://127.0.0.1:${server.port}'),
        code: 'ABCD23EF',
        name: 'Invitado',
        sessionToken: 'fixture',
      ),
      throwsA(
        isA<RoomException>().having(
          (error) => error.code,
          'code',
          'room_not_found',
        ),
      ),
    );
  });
}

Map<String, Object?> _room({
  required int revision,
  required List<Object> messages,
}) => {
  'type': 'room',
  'code': 'ABCD23EF',
  'role': 'guest',
  'resumeToken': 'test-resume-token',
  'state': _state(revision: revision),
  'serverTimeMs': _now(),
  'members': 2,
  'hostConnected': true,
  'messages': messages,
};

Map<String, Object?> _state({
  required int revision,
  int episode = 2,
  bool playing = false,
}) => {
  'media': {
    'animeId': 7,
    'episode': episode,
    'sourceId': 'test',
    'language': 'subtitled',
  },
  'positionMs': 5000,
  'playing': playing,
  'revision': revision,
  'updatedAtMs': _now(),
};

Map<String, Object?> _chat(String id, String text) => {
  'id': id,
  'name': 'Anfitrión',
  'text': text,
  'sentAtMs': _now(),
  'role': 'host',
  'avatarUrl': 'https://outside.example/hidden',
};

int _now() => DateTime.now().millisecondsSinceEpoch;

void _write(WebSocket socket, Map<String, Object?> frame) =>
    socket.add(jsonEncode(frame));

Future<void> _until(RoomSession session, bool Function() condition) async {
  if (condition()) return;
  final notified = Completer<void>();
  void check() {
    if (condition() && !notified.isCompleted) notified.complete();
  }

  session.addListener(check);
  try {
    await notified.future.timeout(const Duration(seconds: 5));
  } finally {
    session.removeListener(check);
  }
}
