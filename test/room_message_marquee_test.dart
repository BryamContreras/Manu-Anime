import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/room_message_marquee.dart';
import 'package:manu_anime/features/rooms/room_client.dart';

void main() {
  const first = RoomChatMessage(
    id: 'message-1',
    name: 'Ana',
    text: 'Hola a todos',
    sentAtMs: 1,
    isHost: true,
  );
  const second = RoomChatMessage(
    id: 'message-2',
    name: 'Leo',
    text: 'Hola, Ana',
    sentAtMs: 2,
    isHost: false,
  );
  const third = RoomChatMessage(
    id: 'message-3',
    name: 'Ana',
    text: 'Ya empezó',
    sentAtMs: 3,
    isHost: true,
  );

  Widget view(List<RoomChatMessage> messages, {bool visible = true}) =>
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: RoomMessageMarquee(messages: messages, visible: visible),
          ),
        ),
      );

  testWidgets(
    'queues new chat behind the previous text without cutting it off',
    (tester) async {
      final firstText = find.text('Ana: Hola a todos');
      final secondText = find.text('Leo: Hola, Ana');
      final thirdText = find.text('Ana: Ya empezó');
      await tester.pumpWidget(view([]));
      await tester.pumpWidget(view([first]));
      await tester.pump();
      final startingX = tester.getTopLeft(firstText).dx;

      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.getTopLeft(firstText).dx, closeTo(startingX - 75, 2));
      expect(tester.widget<Text>(firstText).style!.fontSize, 19);

      await tester.pumpWidget(view([first, second, third]));
      expect(firstText, findsOneWidget);
      expect(secondText, findsNothing);

      Duration travel(double pixels) => Duration(
        microseconds: (pixels * Duration.microsecondsPerSecond / 150).ceil(),
      );
      final nextEntrance = tester.getTopRight(firstText).dx + 36;
      await tester.pump(travel(nextEntrance - 360 + 15));
      final firstRight = tester.getTopRight(firstText).dx;
      final secondLeft = tester.getTopLeft(secondText).dx;
      expect(secondLeft - firstRight, greaterThanOrEqualTo(35));
      expect(thirdText, findsNothing);

      final toClearFirst = firstRight + 4;
      final toRevealThird = tester.getTopRight(secondText).dx + 36 - 360 + 15;
      await tester.pump(
        travel(toClearFirst > toRevealThird ? toClearFirst : toRevealThird),
      );
      expect(firstText, findsNothing);
      expect(secondText, findsOneWidget);
      expect(thirdText, findsOneWidget);
      expect(
        tester.getTopLeft(thirdText).dx,
        greaterThan(tester.getTopRight(secondText).dx),
      );

      await tester.pumpAndSettle();
      expect(secondText, findsNothing);
      expect(thirdText, findsNothing);
      expect(tester.getSize(find.byType(RoomMessageMarquee)).height, 0);
    },
  );

  testWidgets('hides the ticker while chat is open and ignores chat history', (
    tester,
  ) async {
    await tester.pumpWidget(view([first]));
    expect(find.text('Ana: Hola a todos'), findsNothing);

    await tester.pumpWidget(view([first, second]));
    expect(find.text('Leo: Hola, Ana'), findsOneWidget);

    await tester.pumpWidget(view([first, second], visible: false));
    expect(find.text('Leo: Hola, Ana'), findsNothing);
    await tester.pumpWidget(view([first, second, third], visible: false));
    await tester.pumpWidget(view([first, second, third]));
    expect(find.text('Ana: Ya empezó'), findsNothing);
    expect(tester.getSize(find.byType(RoomMessageMarquee)).height, 0);
  });
}
