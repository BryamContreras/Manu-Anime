import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/account/account_session.dart';
import 'package:manu_anime/features/account/friends_client.dart';
import 'package:manu_anime/features/account/request_count_badge.dart';
import 'package:manu_anime/features/rooms/room_client.dart';
import 'package:manu_anime/features/rooms/room_dialogs.dart';

void main() {
  testWidgets('validates and normalizes a private invite', (tester) async {
    final attempts = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showJoinRoomDialog(
                context,
                authenticatedName: 'Ana',
                join: (name, code) async {
                  attempts.add((name, code));
                  throw const RoomException('Esta sala ya terminó.');
                },
              ),
              child: const Text('Unirse'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Unirse'));
    await tester.pumpAndSettle();

    final code = find.byType(TextFormField);
    await tester.enterText(code, 'no');
    await tester.tap(find.text('Unirme'));
    await tester.pumpAndSettle();
    expect(attempts, isEmpty);
    expect(
      find.text('Introduce un código válido de 8 caracteres.'),
      findsOneWidget,
    );

    await tester.enterText(code, 'abcd-2345');
    await tester.tap(find.text('Unirme'));
    await tester.pumpAndSettle();
    expect(attempts, [('Ana', 'ABCD2345')]);
    expect(find.text('Esta sala ya terminó.'), findsOneWidget);
  });

  for (final height in [340.0, 580.0]) {
    testWidgets('only the host sees room code and copy at height $height', (
      tester,
    ) async {
      final host = _HostingRoomSession();
      final guest = _RoomSession();
      addTearDown(host.dispose);
      addTearDown(guest.dispose);
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      Future<void> show(RoomSession session) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 380,
                height: height,
                child: RoomChatPanel(session: session),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(session.code), findsNothing);
        expect(find.byTooltip('Copiar código'), findsNothing);
        await tester.tap(find.byTooltip('Ajustes de la sala'));
        await tester.pumpAndSettle();
      }

      await show(guest);
      expect(find.textContaining(guest.code), findsNothing);
      expect(find.byTooltip('Copiar código'), findsNothing);
      expect(find.text('Estado de la sala'), findsNothing);
      expect(find.text('Invitar amigos'), findsOneWidget);
      expect(find.text('Salir de la sala'), findsOneWidget);
      await tester.tapAt(const Offset(750, 410));
      await tester.pumpAndSettle();

      await show(host);
      expect(find.textContaining(host.code), findsOneWidget);
      expect(find.byTooltip('Copiar código'), findsOneWidget);
      expect(find.text('Estado de la sala'), findsOneWidget);
      expect(find.text('Privada'), findsOneWidget);
      await tester.tap(find.byTooltip('Copiar código'));
      await tester.pumpAndSettle();
      expect(clipboard, [host.code]);
      expect(find.text('Código copiado'), findsOneWidget);

      await tester.tap(find.byTooltip('Ajustes de la sala'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Estado de la sala'));
      await tester.pumpAndSettle();
      expect(host.visibilityChanges, [true]);
      expect(find.text('Sala pública'), findsOneWidget);
      expect(find.text('Estado de la sala'), findsNothing);
    });
  }

  testWidgets('puts room settings beside the close button on desktop', (
    tester,
  ) async {
    final session = _HostingRoomSession();
    addTearDown(session.dispose);
    var episodeChanges = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRoomPanel(
                context,
                session,
                onChangeEpisode: () => episodeChanges++,
              ),
              child: const Text('Abrir chat'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir chat'));
    await tester.pumpAndSettle();

    final settings = find.byTooltip('Ajustes de la sala');
    final close = find.byType(CloseButton);
    final gap = tester.getRect(close).left - tester.getRect(settings).right;
    expect(gap, inInclusiveRange(0, 8));
    expect(find.text('Cambiar episodio'), findsNothing);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cambiar episodio'));
    await tester.pumpAndSettle();

    expect(episodeChanges, 1);
    expect(close, findsNothing);
  });

  testWidgets('shows a join and leave in chat, attributed to the member', (
    tester,
  ) async {
    final session = _RoomSession(
      messages: const [
        RoomChatMessage(
          id: 'j',
          name: 'Ana',
          text: 'Se ha unido',
          sentAtMs: 1000,
          isHost: false,
          kind: RoomChatKind.join,
        ),
        RoomChatMessage(
          id: 'l',
          name: 'Paz',
          text: 'Se ha ido',
          sentAtMs: 1001,
          isHost: false,
          kind: RoomChatKind.leave,
        ),
      ],
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomChatPanel(session: session)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Paz'), findsOneWidget);
    expect(find.text('Se ha unido'), findsOneWidget);
    expect(find.text('Se ha ido'), findsOneWidget);
    await tester.longPress(find.text('Se ha ido'));
    await tester.pumpAndSettle();
    expect(find.text('Responder'), findsNothing);
  });

  for (final (size, keyboard) in const [
    (Size(340, 650), 300.0),
    (Size(810, 390), 230.0),
  ]) {
    testWidgets('keeps chat usable above the keyboard at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final session = _RoomSession();
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showRoomPanel(context, session),
                child: const Text('Abrir chat'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir chat'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Ajustes de la sala'), findsOneWidget);
      expect(find.text('Mensaje del anfitrión'), findsOneWidget);
      final field = find.byType(TextField);
      expect(tester.getRect(field).bottom, lessThan(size.height - keyboard));
      await tester.enterText(field, ' Hola ');
      await tester.pump();
      await tester.tap(find.byTooltip('Enviar mensaje'));
      await tester.pumpAndSettle();
      expect(session.sent, ['Hola']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('renders the room chat directly below a mobile video', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final session = _RoomSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(color: Colors.black),
              ),
              Expanded(child: RoomChatPanel(session: session)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RoomChatPanel), findsOneWidget);
    expect(find.byType(CloseButton), findsNothing);
    expect(find.text('Mensaje del anfitrión'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Buenas');
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Enviar mensaje'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('Enviar mensaje'));
    await tester.pumpAndSettle();
    expect(session.sent, ['Buenas']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an authenticated guest joins with the verified profile name', (
    tester,
  ) async {
    final attempts = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showJoinRoomDialog(
                context,
                authenticatedName: 'Ana',
                join: (name, code) async {
                  attempts.add((name, code));
                  throw const RoomException('Esta sala ya terminó.');
                },
              ),
              child: const Text('Unirse'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Unirse'));
    await tester.pumpAndSettle();
    expect(find.text('Entrarás como Ana.'), findsOneWidget);
    expect(find.text('Tu nombre'), findsNothing);
    await tester.enterText(find.byType(TextFormField), 'abcd2345');
    await tester.tap(find.text('Unirme'));
    await tester.pumpAndSettle();
    expect(attempts, [('Ana', 'ABCD2345')]);
  });

  testWidgets('accepts and declines direct invitations from the requests tab', (
    tester,
  ) async {
    final account = AccountSession(
      readToken: () async => 'session-token',
      client: MockClient(
        (_) async =>
            http.Response('{"profile":{"id":"ana","name":"Ana"}}', 200),
      ),
    );
    addTearDown(account.dispose);
    await account.restore();
    final requests = <(String, String)>[];
    final attempts = <(String, String)>[];
    final expiration = DateTime.now().add(const Duration(minutes: 2));
    final transport = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer session-token');
      expect(request.followRedirects, isFalse);
      requests.add((request.method, request.url.path));
      if (request.method == 'POST') {
        expect(jsonDecode(request.body), {
          'accountId': 'lia',
          'roomCode': 'ABCD2345',
        });
        return http.Response('{"ok":true}', 200);
      }
      if (request.method == 'DELETE') return http.Response('', 204);
      return http.Response(
        jsonEncode({
          'invitations': [
            for (final (id, name, code) in [
              ('lia', 'Lia', 'ABCD2345'),
              ('nora', 'Nora', 'EFGH2345'),
            ])
              {
                'id': id,
                'roomCode': code,
                'inviter': {'id': id, 'name': name},
                'expiresAtMs': expiration.millisecondsSinceEpoch,
              },
          ],
        }),
        200,
      );
    });
    addTearDown(transport.close);
    final invitations = FriendsClient(account, client: transport);
    final session = _RoomSession();
    addTearDown(session.dispose);
    RoomSession? joined;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                joined = await showJoinRoomDialog(
                  context,
                  authenticatedName: 'Ana',
                  invitations: invitations,
                  join: (name, code) async {
                    attempts.add((name, code));
                    return session;
                  },
                );
              },
              child: const Text('Abrir sala'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir sala'));
    await tester.pumpAndSettle();
    expect(requests, [('GET', '/v1/social/room-invitations')]);
    expect(find.text('Código de la sala'), findsOneWidget);
    RequestCountBadge badge() => tester.widget(find.byType(RequestCountBadge));
    expect(badge().count, 2);
    await tester.tap(find.text('Solicitudes'));
    await tester.pumpAndSettle();
    expect(find.text('Lia'), findsOneWidget);
    expect(find.text('Nora'), findsOneWidget);
    expect(find.textContaining('ABCD2345'), findsNothing);
    await tester.tap(find.text('Rechazar').last);
    await tester.pumpAndSettle();
    expect(find.text('Nora'), findsNothing);
    expect(badge().count, 1);
    await tester.tap(find.text('Unirme'));
    await tester.pumpAndSettle();

    expect(joined, same(session));
    expect(attempts, [('Ana', 'ABCD2345')]);
    await invitations.inviteToRoom('lia', 'ABCD2345');
    expect(requests, [
      ('GET', '/v1/social/room-invitations'),
      ('DELETE', '/v1/social/room-invitations/nora'),
      ('DELETE', '/v1/social/room-invitations/lia'),
      ('POST', '/v1/social/room-invitations'),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the host can ban an account or only kick an anonymous guest', (
    tester,
  ) async {
    final session = _HostingRoomSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomChatPanel(session: session)),
      ),
    );
    await tester.tap(find.byTooltip('Ver todos los participantes (3)'));
    await tester.pumpAndSettle();
    expect(find.text('Invitar amigos'), findsOneWidget);

    Finder menu(String name) => find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: find.byTooltip('Administrar participante'),
    );

    await tester.tap(menu('Sin cuenta'));
    await tester.pumpAndSettle();
    expect(find.text('Expulsar de la sala'), findsOneWidget);
    expect(find.text('Banear de la sala'), findsNothing);
    await tester.tap(find.text('Expulsar de la sala'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expulsar'));
    await tester.pumpAndSettle();

    await tester.tap(menu('Leo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Banear de la sala'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Banear'));
    await tester.pumpAndSettle();

    expect(session.banned, ['leo']);
    expect(session.kicked, ['guest']);
    expect(tester.takeException(), isNull);
  });

  for (final desktop in [true, false]) {
    testWidgets(
      'can reply as a guest using ${desktop ? 'right click' : 'hold'}',
      (tester) async {
        final session = _RoomSession();
        addTearDown(session.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: RoomChatPanel(session: session)),
          ),
        );
        await tester.pumpAndSettle();
        final message = find.text('Mensaje del anfitrión');
        Future<void> selectReply() async {
          if (desktop) {
            await tester.tap(
              message,
              buttons: kSecondaryMouseButton,
              kind: PointerDeviceKind.mouse,
            );
          } else {
            await tester.longPress(message);
          }
          await tester.pumpAndSettle();
          await tester.tap(find.text('Responder'));
          await tester.pumpAndSettle();
        }

        await selectReply();
        expect(find.byTooltip('Cancelar respuesta'), findsOneWidget);
        expect(message, findsNWidgets(2));
        await tester.enterText(find.byType(TextField), 'Entendido');
        await tester.tap(find.byTooltip('Cancelar respuesta'));
        await tester.pumpAndSettle();
        expect(find.text('Entendido'), findsOneWidget);
        expect(message, findsOneWidget);

        await selectReply();
        await tester.tap(find.byTooltip('Enviar mensaje'));
        await tester.pumpAndSettle();
        expect(session.sent, ['Entendido']);
        expect(session.replies, ['1']);
        expect(find.byTooltip('Cancelar respuesta'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _RoomSession extends ChangeNotifier implements RoomSession {
  _RoomSession({
    this.messages = const [
      RoomChatMessage(
        id: '1',
        name: 'Ana',
        text: 'Mensaje del anfitrión',
        sentAtMs: 1000,
        isHost: true,
      ),
    ],
  });

  final List<String> sent = [];
  final List<String?> replies = [];

  @override
  final String code = 'ABCD2345';

  @override
  final int members = 2;

  @override
  final bool hostConnected = true;

  @override
  final bool isHost = false;

  @override
  final bool canInviteFriends = true;

  final visibilityChanges = <bool>[];
  bool _isPublic = false;

  @override
  bool get isPublic => _isPublic;

  @override
  Future<void> setVisibility(bool isPublic) async {
    visibilityChanges.add(isPublic);
    _isPublic = isPublic;
    notifyListeners();
  }

  @override
  final bool connected = true;

  @override
  final RoomConnectionStatus status = RoomConnectionStatus.connected;

  @override
  final String? errorMessage = null;

  @override
  final List<RoomParticipant> participants = const [];

  @override
  final List<RoomChatMessage> messages;

  @override
  void sendChat(String text, {String? replyToId}) {
    sent.add(text);
    replies.add(replyToId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HostingRoomSession extends _RoomSession {
  final banned = <String>[];
  final kicked = <String>[];

  @override
  bool get isHost => true;

  @override
  int get members => 3;

  @override
  final String participantId = 'host';

  @override
  List<RoomParticipant> get participants => const [
    RoomParticipant(id: 'host', name: 'Ana', isHost: true, authenticated: true),
    RoomParticipant(id: 'leo', name: 'Leo', isHost: false, authenticated: true),
    RoomParticipant(id: 'guest', name: 'Sin cuenta', isHost: false),
  ];

  @override
  void banParticipant(String participantId) => banned.add(participantId);

  @override
  void kickParticipant(String participantId) => kicked.add(participantId);
}
