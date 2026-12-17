import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/catalog/catalog_widgets.dart';

const _title = 'Una serie con un título demasiado largo para la tarjeta';
const _otherTitle = 'Otra tarjeta con un nombre más largo que su portada';
const _previewDelay = Duration(milliseconds: 460);

Widget _card(String title) => SizedBox(
  width: 130,
  child: CatalogPosterCard(
    title: title,
    posterUrl: null,
    subtitle: 'Episodio 1',
    compact: true,
  ),
);

TextOverflow? _overflow(WidgetTester tester, String title) =>
    tester.widget<Text>(find.text(title)).overflow;

Widget _titleView({
  required Widget child,
  bool disableAnimations = false,
  bool tickerEnabled = true,
}) => MaterialApp(
  builder: (context, route) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
    child: route!,
  ),
  home: TickerMode(
    enabled: tickerEnabled,
    child: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('reveals a visible title without hover then rests at ellipsis', (
    tester,
  ) async {
    final title = find.text(_title);
    await tester.pumpWidget(_titleView(child: _card(_title)));
    final initialX = tester.getTopLeft(title).dx;
    expect(_overflow(tester, _title), TextOverflow.ellipsis);

    await tester.pump(_previewDelay);
    await tester.pump(const Duration(seconds: 1));
    expect(_overflow(tester, _title), TextOverflow.visible);
    expect(tester.getTopLeft(title).dx, lessThan(initialX));

    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_overflow(tester, _title), TextOverflow.ellipsis);
    expect(tester.getTopLeft(title).dx, initialX);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('keeps short titles and disabled views static', (tester) async {
    for (final view in [
      _titleView(child: _card('Anime')),
      _titleView(child: _card(_title), disableAnimations: true),
      _titleView(child: _card(_title), tickerEnabled: false),
    ]) {
      await tester.pumpWidget(view);
      await tester.pump(_previewDelay);
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('moves all the long titles in the visible section together', (
    tester,
  ) async {
    await tester.pumpWidget(
      _titleView(child: Row(children: [_card(_title), _card(_otherTitle)])),
    );
    await tester.pump(_previewDelay);
    expect(_overflow(tester, _title), TextOverflow.visible);
    expect(_overflow(tester, _otherTitle), TextOverflow.visible);

    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_overflow(tester, _title), TextOverflow.ellipsis);
    expect(_overflow(tester, _otherTitle), TextOverflow.ellipsis);
  });

  testWidgets('stops titles outside either axis of a nested viewport', (
    tester,
  ) async {
    final horizontal = ScrollController();
    final vertical = ScrollController();
    await tester.pumpWidget(
      _titleView(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 130,
            height: 250,
            child: SingleChildScrollView(
              controller: vertical,
              child: Column(
                children: [
                  SingleChildScrollView(
                    controller: horizontal,
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [_card(_title), _card(_otherTitle)]),
                  ),
                  const SizedBox(height: 300),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(_previewDelay);
    expect(_overflow(tester, _title), TextOverflow.visible);
    expect(_overflow(tester, _otherTitle), TextOverflow.ellipsis);

    horizontal.jumpTo(130);
    await tester.pump();
    await tester.pump(_previewDelay);
    expect(_overflow(tester, _title), TextOverflow.ellipsis);
    expect(_overflow(tester, _otherTitle), TextOverflow.visible);

    vertical.jumpTo(250);
    await tester.pump();
    await tester.pump(_previewDelay);
    await tester.pumpAndSettle();
    expect(_overflow(tester, _otherTitle), TextOverflow.ellipsis);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    horizontal.dispose();
    vertical.dispose();
  });

  testWidgets('tracks the page behind a non-scrolling results grid', (
    tester,
  ) async {
    final page = ScrollController();
    await tester.pumpWidget(
      _titleView(
        child: SizedBox(
          width: 130,
          height: 260,
          child: SingleChildScrollView(
            controller: page,
            child: Column(
              children: [
                const SizedBox(height: 300),
                GridView.count(
                  primary: false,
                  crossAxisCount: 1,
                  childAspectRatio: .54,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [_card(_title)],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(_previewDelay);
    expect(_overflow(tester, _title), TextOverflow.ellipsis);

    page.jumpTo(page.position.maxScrollExtent);
    await tester.pump();
    await tester.pump(_previewDelay);
    expect(_overflow(tester, _title), TextOverflow.visible);

    page.jumpTo(0);
    await tester.pumpAndSettle();
    expect(_overflow(tester, _title), TextOverflow.ellipsis);

    await tester.pumpWidget(const SizedBox.shrink());
    page.dispose();
  });

  testWidgets(
    'resets motion on an inactive tab and resumes when it is active',
    (tester) async {
      await tester.pumpWidget(_titleView(child: _card(_title)));
      await tester.pump(_previewDelay);
      expect(_overflow(tester, _title), TextOverflow.visible);

      await tester.pumpWidget(
        _titleView(child: _card(_title), tickerEnabled: false),
      );
      await tester.pump(_previewDelay);
      expect(_overflow(tester, _title), TextOverflow.ellipsis);

      await tester.pumpWidget(_titleView(child: _card(_title)));
      await tester.pump(_previewDelay);
      expect(_overflow(tester, _title), TextOverflow.visible);
    },
  );
}
