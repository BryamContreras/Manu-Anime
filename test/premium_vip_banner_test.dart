import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:manu_anime/features/account/account_session.dart';
import 'package:manu_anime/features/account/premium_vip_banner.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('guests and Standard accounts can dismiss the VIP invitation', (
    tester,
  ) async {
    final originalPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance = originalPreferences;
    });

    AccountSession account(String id, String tier, {bool signedIn = true}) {
      final session = AccountSession(
        readToken: () async => signedIn ? 'fixture-token' : null,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'profile': {'id': id, 'name': 'Luna', 'tier': tier},
            }),
            200,
          ),
        ),
      );
      addTearDown(session.dispose);
      return session;
    }

    var profileOpens = 0;
    Future<void> show(AccountSession session) async {
      await session.restore();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PremiumVipBanner(
              session: session,
              onOpenProfile: () => profileOpens++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final title = find.text('¿Te gustaría apoyar el proyecto?');
    final standard = account('standard-account', 'standard');
    final guest = account('guest', 'standard', signedIn: false);
    await show(guest);
    expect(title, findsOneWidget);
    expect(find.text('Conviértete en VIP'), findsOneWidget);
    await tester.tap(title);
    expect(profileOpens, 1);
    await tester.tap(find.byTooltip('Cerrar invitación a VIP'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    await show(account('premium-account', 'premium'));
    expect(title, findsNothing);
    await show(guest);
    expect(title, findsNothing);
    await show(standard);
    expect(title, findsOneWidget);
    await tester.tap(title);
    expect(profileOpens, 2);
    await tester.tap(find.byTooltip('Cerrar invitación a VIP'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(profileOpens, 2);

    // Recreating the banner reads the dismissal for this account.
    await tester.pumpWidget(const SizedBox.shrink());
    await show(standard);
    expect(title, findsNothing);
    await show(account('another-account', 'standard'));
    expect(title, findsOneWidget);
  });
}
