import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/catalog/poster_carousel.dart';

void main() {
  testWidgets(
    'scrolls lazily with mouse, trackpad, keyboard and Shift+wheel',
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
    (tester) async {
      await tester.pumpWidget(_app());
      final carousel = find.byType(PosterCarousel);
      final horizontal = tester
          .widget<ListView>(
            find.descendant(of: carousel, matching: find.byType(ListView)),
          )
          .controller!;
      final vertical = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(find.text('Tarjeta 39'), findsNothing);
      expect(
        find.descendant(of: carousel, matching: find.byType(Scrollbar)),
        findsOneWidget,
      );

      await tester.drag(
        carousel,
        const Offset(-160, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(horizontal.offset, greaterThan(0));
      expect(vertical.pixels, 0);

      horizontal.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.trackpadFling(carousel, const Offset(-150, 0), 300);
      await tester.pumpAndSettle();
      expect(horizontal.offset, greaterThan(0));

      horizontal.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(carousel),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(horizontal.offset, 120);
      expect(vertical.pixels, 0);

      horizontal.jumpTo(0);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Tarjeta 0'))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(horizontal.offset, greaterThan(0));
    },
  );

  testWidgets('touch can swipe the carousel or scroll its parent', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    final carousel = find.byType(PosterCarousel);
    final positions = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .map((scrollable) => scrollable.position)
        .toList();
    final vertical = positions.first;
    final horizontal = positions.last;

    await tester.drag(carousel, const Offset(-165, 0));
    await tester.pumpAndSettle();
    expect(horizontal.pixels, greaterThan(0));
    expect(vertical.pixels, 0);

    final offset = horizontal.pixels;
    await tester.drag(carousel, const Offset(0, -140));
    await tester.pumpAndSettle();
    expect(vertical.pixels, greaterThan(0));
    expect(horizontal.pixels, offset);
  });
}

Widget _app() => MaterialApp(
  home: Scaffold(
    body: ListView(
      children: [
        const SizedBox(height: 40),
        PosterCarousel(
          height: 150,
          itemWidth: 120,
          itemCount: 40,
          itemBuilder: (context, index) =>
              TextButton(onPressed: () {}, child: Text('Tarjeta $index')),
        ),
        const SizedBox(height: 800),
      ],
    ),
  ),
);
