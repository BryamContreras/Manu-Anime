import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/account/account_presence.dart';
import 'package:manu_anime/features/account/account_session.dart';
import 'package:manu_anime/features/rooms/room_client.dart';

class _Room extends ChangeNotifier implements RoomSession {
  @override
  bool connected = true;

  @override
  String? get presenceCode => connected ? 'ABCDEFGH' : null;

  void updateLink(bool value) {
    connected = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'publishes connected room and foreground status without polling chat',
    (tester) async {
      final accountTransport = MockClient((request) async {
        if (request.method == 'DELETE') return http.Response('{}', 200);
        return http.Response(
          '{"profile":{"id":"account-test","name":"Ana","tier":"standard"}}',
          200,
        );
      });
      addTearDown(accountTransport.close);
      final account = AccountSession(
        client: accountTransport,
        readToken: () async => 'fixture-token',
        deleteToken: () async {},
      );
      addTearDown(account.dispose);
      final sent = <String>[];
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        sent.add((jsonDecode(request.body) as Map)['status'] as String);
        return http.Response('{"ok":true}', 200);
      });
      final presence = AccountPresence(
        account: account,
        client: transport,
        refreshInterval: const Duration(seconds: 90),
      );
      final room = _Room();
      addTearDown(() {
        presence.dispose();
        transport.close();
        room.dispose();
      });
      presence.start();
      presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(sent, isEmpty);

      await account.restore();
      await tester.pump();
      expect(sent, ['online']);

      presence.trackRoom(room);
      await tester.pump();
      expect(sent, ['online', 'in_room']);
      room.updateLink(true);
      await tester.pump();
      expect(sent, hasLength(2));
      await tester.pump(const Duration(seconds: 90));
      expect(sent, ['online', 'in_room', 'in_room']);

      presence.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump();
      expect(sent, hasLength(3));
      room.updateLink(false);
      await tester.pump();
      expect(sent, ['online', 'in_room', 'in_room', 'offline']);
      await tester.pump(const Duration(minutes: 3));
      expect(sent, hasLength(4));

      presence.forgetRoom(room);
      presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(sent.last, 'online');
      await account.signOut();
      await tester.pump(const Duration(minutes: 3));
      expect(sent, hasLength(5));
      for (final request in requests) {
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        expect(
          data['roomCode'],
          data['status'] == 'in_room' ? 'ABCDEFGH' : null,
        );
        expect(
          request.url,
          AccountSession.officialOrigin.resolve('/v1/social/presence'),
        );
        expect(request.headers['authorization'], 'Bearer fixture-token');
        expect(request.followRedirects, isFalse);
      }
    },
  );

  testWidgets('sends a status change after the previous report completes', (
    tester,
  ) async {
    final accountTransport = MockClient(
      (_) async => http.Response(
        '{"profile":{"id":"account-test","name":"Ana","tier":"standard"}}',
        200,
      ),
    );
    addTearDown(accountTransport.close);
    final account = AccountSession(
      client: accountTransport,
      readToken: () async => 'fixture-token',
    );
    addTearDown(account.dispose);
    await account.restore();

    final first = Completer<http.Response>();
    final sent = <Object?>[];
    final transport = MockClient((request) {
      sent.add((jsonDecode(request.body) as Map)['status']);
      return sent.length == 1
          ? first.future
          : Future.value(http.Response('{"ok":true}', 200));
    });
    final presence = AccountPresence(account: account, client: transport);
    final room = _Room();
    addTearDown(() {
      presence.dispose();
      transport.close();
      room.dispose();
    });
    presence.start();
    presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    presence.trackRoom(room);
    await tester.pump();
    expect(sent, ['online']);
    first.complete(http.Response('{"ok":true}', 200));
    await tester.pump();
    expect(sent, ['online', 'in_room']);
    presence.dispose();
  });
}
