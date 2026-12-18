import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/account/account_screen.dart';
import 'package:manu_anime/features/account/account_session.dart';
import 'package:manu_anime/features/account/friends_client.dart';
import 'package:manu_anime/features/account/request_count_badge.dart';

const _me = {'id': 'me', 'name': 'Luna'};
const _ana = {'id': 'ana', 'name': 'Ana'};
const _leo = {'id': 'leo', 'name': 'Leo'};
const _lia = {'id': 'lia', 'name': 'Lía'};
const _nora = {'id': 'nora', 'name': 'Nora'};
const _luis = {'id': 'luis', 'name': 'Luis'};

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'Content-Type': 'application/json; charset=utf-8'},
);

void main() {
  testWidgets('fills the profile tab bar and opens the Standard VIP offer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final account = AccountSession(
      readToken: () async => 'demo-session',
      client: MockClient((_) async => _json({'profile': _me})),
    );
    addTearDown(account.dispose);
    final transport = MockClient(
      (_) async => _json({
        'incoming': [_ana],
        'outgoing': [],
      }),
    );
    addTearDown(transport.close);

    const launchChannel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final launches = <MethodCall>[];
    messenger.setMockMethodCallHandler(launchChannel, (call) async {
      launches.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launchChannel, null));

    await tester.pumpWidget(
      MaterialApp(
        home: AccountScreen(
          session: account,
          friendsClient: FriendsClient(account, client: transport),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tabs = find.descendant(
      of: find.byType(TabBar),
      matching: find.byType(InkWell),
    );
    expect(tabs, findsNWidgets(3));
    expect(find.byType(RequestCountBadge), findsOneWidget);
    final profileCard = find.ancestor(
      of: find.text('Plan Estándar'),
      matching: find.byType(Card),
    );
    for (final width in [320.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 760);
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(tabs.at(i)).width, closeTo(width / 3, 0.1));
      }
      final gutter = width < 720 ? 12 : 20;
      expect(tester.getRect(profileCard).left, gutter);
      expect(tester.getSize(profileCard).width, width - 2 * gutter);
    }
    tester.view.physicalSize = const Size(320, 760);
    await tester.pumpAndSettle();

    expect(find.text('Plan Estándar'), findsOneWidget);
    final offer = find.text('Obtener Premium VIP');
    expect(
      tester.getTopLeft(offer).dy,
      greaterThan(tester.getBottomLeft(find.text('Plan Estándar')).dy),
    );
    await tester.tap(offer);
    await tester.pumpAndSettle();
    expect(find.text('Cuenta Verificada'), findsOneWidget);
    expect(find.text('Ver sin anuncios'), findsOneWidget);
    expect(find.text('Crear salas personalizadas'), findsOneWidget);
    expect(find.textContaining('el correo de tu cuenta'), findsOneWidget);
    expect(launches, isEmpty);

    await tester.tap(find.text('Obtener VIP'));
    await tester.pumpAndSettle();
    final launch = launches.single;
    expect(launch.method, 'launch');
    expect(launch.arguments['url'], 'https://ko-fi.com/soybryam06c');
    expect(launch.arguments['useWebView'], isFalse);
    expect(find.text('Plan Estándar'), findsOneWidget);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows all account tabs to guests and returns to Perfil', (
    tester,
  ) async {
    final session = AccountSession(readToken: () async => null);
    addTearDown(session.dispose);
    await tester.pumpWidget(MaterialApp(home: AccountScreen(session: session)));
    await tester.pumpAndSettle();
    expect(find.text('Perfil'), findsOneWidget);
    expect(find.text('Amigos'), findsOneWidget);
    expect(find.text('Solicitudes'), findsOneWidget);
    expect(find.text('Continuar con Google'), findsOneWidget);
    expect(find.text('Obtener Premium VIP'), findsNothing);

    await tester.tap(find.text('Solicitudes'));
    await tester.pumpAndSettle();
    expect(
      find.text('Inicia sesión para agregar amigos y ver tus solicitudes.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ir a Perfil'));
    await tester.pumpAndSettle();
    expect(find.text('Continuar con Google'), findsOneWidget);
  });

  testWidgets('searches and sends requests, then accepts and cancels them', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(350, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final session = AccountSession(
      readToken: () async => 'demo-session',
      client: MockClient((request) async => _json({'profile': _me})),
    );
    addTearDown(session.dispose);
    final outgoing = <Map<String, String>>[];
    final incoming = <Map<String, String>>[_leo, _luis];
    final friends = <Map<String, String>>[
      {..._ana, 'presence': 'online'},
      {..._lia, 'presence': 'in_room'},
      {'id': 'kai', 'name': 'Kai', 'presence': 'offline'},
    ];
    final changes = <String>[];
    final joinedFriends = <String>[];
    var friendLoads = 0;
    var searches = 0;
    final transport = MockClient((request) async {
      expect(request.url.host, AccountSession.officialOrigin.host);
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer demo-session');
      switch ((request.method, request.url.path)) {
        case ('GET', '/v1/social/friends'):
          friendLoads++;
          return _json({'friends': friends});
        case ('DELETE', '/v1/social/friends/ana'):
          friends.removeWhere((profile) => profile['id'] == 'ana');
          return http.Response('', 204);
        case ('GET', '/v1/social/search'):
          expect(request.url.queryParameters['q'], 'No');
          searches++;
          return _json({
            'results': [
              {..._nora, 'relation': 'none'},
            ],
          });
        case ('GET', '/v1/social/requests'):
          return _json({'incoming': incoming, 'outgoing': outgoing});
        case ('POST', '/v1/social/requests'):
          expect(jsonDecode(request.body), {'accountId': 'nora'});
          outgoing.add(_nora);
          changes.add('send nora');
          return http.Response('', 204);
        case ('PATCH', '/v1/social/requests/leo'):
          expect(jsonDecode(request.body), {'action': 'accept'});
          incoming.remove(_leo);
          friends.add({..._leo, 'presence': 'online'});
          changes.add('accept leo');
          return http.Response('', 204);
        case ('PATCH', '/v1/social/requests/luis'):
          expect(jsonDecode(request.body), {'action': 'decline'});
          incoming.remove(_luis);
          changes.add('decline luis');
          return http.Response('', 204);
        case ('PATCH', '/v1/social/requests/nora'):
          expect(jsonDecode(request.body), {'action': 'cancel'});
          outgoing.clear();
          changes.add('cancel nora');
          return http.Response('', 204);
      }
      fail('Unexpected social request ${request.method} ${request.url.path}');
    });
    addTearDown(transport.close);
    await tester.pumpWidget(
      MaterialApp(
        home: AccountScreen(
          session: session,
          friendsClient: FriendsClient(session, client: transport),
          onJoinFriend: (friend) async => joinedFriends.add(friend.profile.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(friendLoads, 0);
    final badge = find.byType(RequestCountBadge);
    expect(tester.widget<RequestCountBadge>(badge).count, 2);

    await tester.tap(find.text('Amigos'));
    await tester.pumpAndSettle();
    expect(friendLoads, 1);
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('En sala'), findsOneWidget);
    expect(find.text('Desconectado'), findsOneWidget);
    final friendCard = find.ancestor(
      of: find.text('Ana'),
      matching: find.byType(Card),
    );
    expect(tester.getSize(friendCard).width, 326);
    tester.view.physicalSize = const Size(1280, 760);
    await tester.pumpAndSettle();
    expect(tester.getRect(friendCard).left, 20);
    expect(tester.getSize(friendCard).width, 1240);
    tester.view.physicalSize = const Size(350, 760);
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Lía'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('Eliminar amigo'), findsOneWidget);
    await tester.tap(find.text('Unirse a la sala'));
    await tester.pumpAndSettle();
    expect(joinedFriends, ['lia']);
    await tester.pump(const Duration(seconds: 55));
    await tester.pumpAndSettle();
    expect(friendLoads, 2);

    await tester.tap(find.text('Agregar amigos'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'N');
    await tester.pump(const Duration(milliseconds: 400));
    expect(searches, 0);
    await tester.enterText(find.byType(TextField), 'No');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(searches, 1);
    await tester.tap(find.byTooltip('Enviar solicitud a Nora'));
    await tester.pumpAndSettle();
    expect(find.text('Solicitud enviada a Nora.'), findsOneWidget);
    expect(find.byTooltip('Enviar solicitud a Nora'), findsNothing);
    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Solicitudes'));
    await tester.pumpAndSettle();
    expect(find.text('Recibidas'), findsOneWidget);
    expect(find.text('Enviadas'), findsOneWidget);
    final leoCard = find.ancestor(
      of: find.text('Leo'),
      matching: find.byType(Card),
    );
    final accept = find.descendant(of: leoCard, matching: find.text('Aceptar'));
    expect(tester.getSize(leoCard).width, 326);
    expect(
      tester.getCenter(accept).dy,
      greaterThan(tester.getCenter(find.text('Leo')).dy),
    );
    tester.view.physicalSize = const Size(1280, 760);
    await tester.pumpAndSettle();
    expect(tester.getSize(leoCard).width, 1240);
    expect(
      tester.getCenter(accept).dy,
      closeTo(tester.getCenter(find.text('Leo')).dy, 1),
    );
    tester.view.physicalSize = const Size(350, 760);
    await tester.pumpAndSettle();
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(tester.widget<RequestCountBadge>(badge).count, 1);
    await tester.tap(find.text('Rechazar'));
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    await tester.tap(find.text('Cancelar solicitud'));
    await tester.pumpAndSettle();
    expect(find.text('No tienes solicitudes pendientes.'), findsOneWidget);
    expect(changes, ['send nora', 'accept leo', 'decline luis', 'cancel nora']);
    await tester.pump(const Duration(seconds: 55));
    await tester.pumpAndSettle();
    expect(friendLoads, 2);

    await tester.tap(find.text('Amigos'));
    await tester.pumpAndSettle();
    expect(find.text('Leo'), findsOneWidget);
    expect(friendLoads, 3);
    await tester.longPress(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar amigo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();
    expect(find.text('Ana'), findsNothing);
    expect(friendLoads, 4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'does not follow redirects or use credentials outside the official service',
    () async {
      final session = AccountSession(
        readToken: () async => 'demo-session',
        client: MockClient((request) async => _json({'profile': _me})),
      );
      addTearDown(session.dispose);
      await session.restore();
      final transport = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.url.host, AccountSession.officialOrigin.host);
        return http.Response(
          '',
          302,
          headers: {'Location': 'https://elsewhere.example/collect'},
        );
      });
      addTearDown(transport.close);
      final friends = FriendsClient(session, client: transport);
      await expectLater(
        friends.friends(),
        throwsA(
          isA<FriendsException>().having((e) => e.statusCode, 'status', 302),
        ),
      );
    },
  );
}
