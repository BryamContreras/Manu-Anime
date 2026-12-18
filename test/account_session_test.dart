import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/account/account_avatar_image.dart';
import 'package:manu_anime/features/account/account_screen.dart';
import 'package:manu_anime/features/account/account_session.dart';

const _avatar = 'https://lh3.googleusercontent.com/a/example';
const _profile = {'id': 'profile-1', 'name': 'María', 'avatarUrl': _avatar};
const _browserUrl =
    'https://accounts.google.com/o/oauth2/v2/auth?state=attempt';
const _start = {
  'attemptId': 'attempt',
  'pollToken': 'proof-of-attempt',
  'authorizationUrl': _browserUrl,
  'expiresInSeconds': 90,
};
const _loggedIn = {
  'status': 'authenticated',
  'sessionToken': 'official-session',
  'profile': _profile,
};

http.Response _response(Object payload, [int status = 200]) => http.Response(
  jsonEncode(payload),
  status,
  headers: {'Content-Type': 'application/json; charset=utf-8'},
);

void main() {
  test(
    'uses the browser and gives an app session only to the official room',
    () async {
      var polls = 0;
      String? stored;
      Uri? browser;
      final calls = <String>[];
      final account = AccountSession(
        client: MockClient((request) async {
          expect(request.url.host, AccountSession.officialOrigin.host);
          expect(request.followRedirects, isFalse);
          calls.add(request.url.path);
          switch (request.url.path) {
            case '/v1/auth/status':
              return _response({'available': true});
            case '/v1/auth/start':
              expect(request.method, 'POST');
              return _response(_start);
            case '/v1/auth/poll':
              expect(
                request.headers['authorization'],
                'Bearer proof-of-attempt',
              );
              expect(jsonDecode(request.body), {'attemptId': 'attempt'});
              return ++polls == 1
                  ? _response({'status': 'pending'}, 202)
                  : _response(_loggedIn);
            case '/v1/account':
              expect(request.method, 'PATCH');
              expect(
                request.headers['authorization'],
                'Bearer official-session',
              );
              expect(jsonDecode(request.body), {'name': 'Clara'});
              return _response({
                'profile': {..._profile, 'name': 'Clara', 'tier': 'premium'},
              });
            case '/v1/auth/session':
              expect(request.method, 'DELETE');
              expect(
                request.headers['authorization'],
                'Bearer official-session',
              );
              return http.Response('', 204);
            default:
              fail('Ruta inesperada ${request.url.path}');
          }
        }),
        openBrowser: (uri) async {
          browser = uri;
          return true;
        },
        readToken: () async => stored,
        writeToken: (token) async => stored = token,
        deleteToken: () async => stored = null,
        pollInterval: Duration.zero,
      );
      addTearDown(account.dispose);

      await account.signIn();
      expect(browser.toString(), _browserUrl);
      expect(account.status, AccountStatus.signedIn);
      expect(account.profile?.name, 'María');
      expect(account.profile?.avatarUrl, _avatar);
      expect(account.profile?.tier, AccountTier.standard);
      expect(stored, 'official-session');
      final host = AccountSession.officialOrigin.host;
      expect(
        account.tokenForRoomEndpoint(Uri.parse('wss://$host/v1/rooms')),
        stored,
      );
      expect(
        account.tokenForRoomEndpoint(Uri.parse('wss://$host:443/v1/rooms')),
        stored,
      );
      for (final other in [
        'ws://$host/v1/rooms',
        'wss://elsewhere.workers.dev/v1/rooms',
        'wss://$host:444/v1/rooms',
        'wss://$host/v1/account',
        'wss://$host/v1/rooms?other=true',
      ]) {
        expect(account.tokenForRoomEndpoint(Uri.parse(other)), isNull);
      }
      await account.updateName('  Clara  ');
      expect(account.profile?.name, 'Clara');
      expect(account.profile?.tier, AccountTier.premium);
      await account.signOut();
      expect(account.status, AccountStatus.signedOut);
      expect(account.isGuest, isTrue);
      expect(stored, isNull);
      expect(calls.last, '/v1/auth/session');
    },
  );

  test('unknown account tiers use the standard display', () {
    final profile = AccountProfile.fromJson({..._profile, 'tier': 'unknown'});
    expect(profile.tier, AccountTier.standard);
  });

  test('recognizes a guest after checking local session storage', () async {
    final account = AccountSession(
      client: MockClient(
        (_) async => fail('A guest needs no account request.'),
      ),
      readToken: () async => null,
    );
    addTearDown(account.dispose);

    expect(account.isGuest, isFalse);
    await account.restore();
    expect(account.isGuest, isTrue);
  });

  test('does not treat a failed session check as a guest', () async {
    var unavailable = true;
    final account = AccountSession(
      client: MockClient((_) async {
        if (unavailable) return _response({}, 503);
        return _response({
          'profile': {..._profile, 'tier': 'premium'},
        });
      }),
      readToken: () async => 'official-session',
    );
    addTearDown(account.dispose);

    await account.restore();
    expect(account.isGuest, isFalse);
    unavailable = false;
    await account.restore();
    expect(account.profile?.tier, AccountTier.premium);
    expect(account.isGuest, isFalse);
  });

  testWidgets('displays the server account tier in Mi cuenta', (tester) async {
    final account = AccountSession(
      client: MockClient((request) async {
        expect(request.url.path, '/v1/account');
        expect(request.headers['authorization'], 'Bearer official-session');
        return _response({
          'profile': {..._profile, 'avatarUrl': null, 'tier': 'premium'},
        });
      }),
      readToken: () async => 'official-session',
    );
    addTearDown(account.dispose);

    await tester.pumpWidget(MaterialApp(home: AccountScreen(session: account)));
    await tester.pumpAndSettle();

    expect(find.text('Mi cuenta'), findsOneWidget);
    expect(find.text('Plan Premium'), findsOneWidget);
    expect(find.text('Obtener Premium VIP'), findsNothing);
  });

  test('clears an expired session on restore', () async {
    String? stored = 'expired';
    final account = AccountSession(
      client: MockClient((request) async {
        expect(request.url.path, '/v1/account');
        expect(request.headers['authorization'], 'Bearer expired');
        return _response({'message': 'Sesión caducada.'}, 401);
      }),
      readToken: () async => stored,
      deleteToken: () async => stored = null,
    );
    addTearDown(account.dispose);

    await account.restore();
    expect(account.status, AccountStatus.signedOut);
    expect(account.isGuest, isTrue);
    expect(account.profile, isNull);
    expect(account.message, contains('caducó'));
    expect(stored, isNull);
  });

  test(
    'cancellation rejects and revokes a session that arrives late',
    () async {
      final polling = Completer<void>();
      final completePoll = Completer<http.Response>();
      final revoked = Completer<void>();
      final account = AccountSession(
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/v1/auth/status':
              return _response({'available': true});
            case '/v1/auth/start':
              return _response(_start);
            case '/v1/auth/poll':
              polling.complete();
              return completePoll.future;
            case '/v1/auth/session':
              expect(
                request.headers['authorization'],
                'Bearer official-session',
              );
              revoked.complete();
              return http.Response('', 204);
            default:
              fail('Ruta inesperada ${request.url.path}');
          }
        }),
        openBrowser: (_) async => true,
        writeToken: (_) async => fail('La sesión cancelada no debe guardarse.'),
      );
      addTearDown(account.dispose);

      final signedIn = account.signIn();
      await polling.future;
      account.cancelSignIn();
      completePoll.complete(_response(_loggedIn));
      await signedIn;
      await revoked.future;
      expect(account.status, AccountStatus.signedOut);
      expect(account.profile, isNull);
    },
  );

  test('reencodes a photo as a small 8-bit PNG', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff126394), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(360, 240);
    final source = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    picture.dispose();
    final result = await prepareAccountAvatar(
      source.buffer.asUint8List(source.offsetInBytes, source.lengthInBytes),
    );
    final header = ByteData.sublistView(result);
    expect(result.take(8), orderedEquals([137, 80, 78, 71, 13, 10, 26, 10]));
    expect(header.getUint32(16), 160);
    expect(header.getUint32(20), 160);
    expect(header.getUint8(24), 8);
    expect(header.getUint8(25), anyOf(2, 6));
    expect(header.getUint8(28), 0);
    expect(result.length, lessThanOrEqualTo(accountAvatarLimit));
  });
}
