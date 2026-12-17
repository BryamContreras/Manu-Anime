import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/episode_server_picker.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';

EpisodeVideoSource _source(String id, String? language) => EpisodeVideoSource(
  id: id,
  server: 'Servidor $id',
  url: 'https://example.com/$id.m3u8',
  language: language,
  provider: 'Prueba',
);

void main() {
  for (final (formFactor, size) in [
    ('compact', const Size(360, 680)),
    ('desktop', const Size(1180, 760)),
  ]) {
    testWidgets('server cards group and sort sources on $formFactor', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final failed = _source('a-failed', 'Sub-Español');
      final slow = _source('b-slow', 'Sub. español');
      final unmeasured = _source('c-unmeasured', 'Sub-Español');
      final fast = _source('z-fast', 'Japonés sub español');
      final latin = _source('latino', 'Español Latino');
      final castilian = _source('castellano', 'Castellano');
      final spanish = _source('espanol', 'Español (variante sin confirmar)');
      final dubbed = _source('doblado', 'Doblado');
      final other = _source('otro', 'Japonés');
      final selections = <EpisodeVideoSource>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeServerPicker(
              title: 'Serie de prueba',
              episodeLabel: 'Episodio 3',
              sources: [
                failed,
                latin,
                slow,
                other,
                unmeasured,
                fast,
                castilian,
                spanish,
                dubbed,
              ],
              latencyMs: const {
                'z-fast': 26,
                'b-slow': 192,
                'latino': 18,
                'castellano': 12,
                'espanol': 25,
                'doblado': 90,
              },
              unresponsiveIds: {failed.id},
              onSelect: selections.add,
              onRetry: () {},
            ),
          ),
        ),
      );

      expect(find.text('Sub-Español'), findsOneWidget);
      expect(find.text('Doblado'), findsOneWidget);
      expect(find.text('Español Latino'), findsNothing);
      expect(find.text('Castellano'), findsNothing);
      expect(find.text('Español (doblado)'), findsNothing);
      expect(find.text('Otros idiomas o idioma sin confirmar'), findsOneWidget);
      expect(find.text('26 ms'), findsOneWidget);
      expect(find.text('Sin respuesta'), findsOneWidget);

      bool appearsBefore(EpisodeVideoSource first, EpisodeVideoSource second) {
        final firstPosition = tester.getTopLeft(find.byKey(ValueKey(first.id)));
        final secondPosition = tester.getTopLeft(
          find.byKey(ValueKey(second.id)),
        );
        return firstPosition.dy == secondPosition.dy
            ? firstPosition.dx < secondPosition.dx
            : firstPosition.dy < secondPosition.dy;
      }

      expect(appearsBefore(fast, slow), isTrue);
      expect(appearsBefore(slow, unmeasured), isTrue);
      expect(appearsBefore(unmeasured, failed), isTrue);
      expect(appearsBefore(failed, castilian), isTrue);
      expect(appearsBefore(castilian, latin), isTrue);
      expect(appearsBefore(latin, spanish), isTrue);
      expect(appearsBefore(spanish, dubbed), isTrue);
      expect(appearsBefore(dubbed, other), isTrue);

      final card = find.byKey(ValueKey(latin.id));
      await tester.ensureVisible(card);
      await tester.tap(card);
      expect(selections, [latin]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an unavailable language retains its own heading', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeServerPicker(
            title: 'Serie de prueba',
            sources: [_source('sub', 'Sub-Español')],
            onSelect: (_) {},
            onRetry: () {},
          ),
        ),
      ),
    );

    expect(find.text('Sub-Español'), findsOneWidget);
    expect(find.text('Doblado'), findsOneWidget);
    expect(find.text('Español Latino'), findsNothing);
    expect(
      find.text('Sin servidores disponibles en este idioma.'),
      findsOneWidget,
    );
  });

  testWidgets('an empty lookup keeps retry and manual playback available', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeServerPicker(
            title: 'Serie de prueba',
            sources: const [],
            onSelect: (_) {},
            onRetry: () => actions.add('retry'),
            onOpenFile: () => actions.add('file'),
            onOpenLink: () => actions.add('link'),
          ),
        ),
      ),
    );

    expect(find.textContaining('en las fuentes consultadas'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    await tester.tap(find.text('Abrir archivo'));
    await tester.tap(find.text('Abrir enlace'));
    expect(actions, ['retry', 'file', 'link']);
  });

  testWidgets('a server lookup respects the reduced-motion preference', (
    tester,
  ) async {
    var searching = true;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return EpisodeServerPicker(
                title: 'Serie de prueba',
                loading: searching,
                sources: searching
                    ? const []
                    : [_source('listo', 'Sub-Español')],
                onSelect: (_) {},
                onRetry: () {},
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('Buscando servidores…'), findsOneWidget);
    expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    update(() => searching = false);
    await tester.pumpAndSettle();
    expect(find.text('Buscando servidores…'), findsNothing);
    expect(find.byKey(const ValueKey('listo')), findsOneWidget);
  });

  testWidgets('server response badges show both a status and a signal', (
    tester,
  ) async {
    final measured = [
      ('fast', 499, 'Buena', Icons.signal_cellular_alt_rounded),
      ('slow', 500, 'Lenta', Icons.signal_cellular_alt_2_bar_rounded),
      ('still-slow', 1499, 'Lenta', Icons.signal_cellular_alt_2_bar_rounded),
      ('very-slow', 1500, 'Muy lenta', Icons.signal_cellular_alt_1_bar_rounded),
    ];
    final unavailable = _source('timeout', 'Sub-Español');
    final measuring = _source('measuring', 'Sub-Español');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: EpisodeServerPicker(
            title: 'Serie de prueba',
            sources: [
              for (final (id, _, _, _) in measured) _source(id, 'Sub-Español'),
              unavailable,
              measuring,
            ],
            latencyMs: {for (final (id, ms, _, _) in measured) id: ms},
            unresponsiveIds: {unavailable.id},
            measuringLatency: true,
            onSelect: (_) {},
            onRetry: () {},
          ),
        ),
      ),
    );

    Finder inCard(String id, Finder child) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: child);

    final colors = <Color?>{};
    for (final (id, ms, label, signal) in measured) {
      final status = inCard(id, find.text(label));
      final time = inCard(id, find.text('$ms ms'));
      expect(status, findsOneWidget);
      expect(time, findsOneWidget);
      expect(inCard(id, find.byIcon(signal)), findsOneWidget);
      final labelColor = tester.widget<Text>(status).style?.color;
      expect(tester.widget<Text>(time).style?.color, labelColor);
      colors.add(labelColor);
    }
    expect(colors.length, 3);
    expect(inCard(unavailable.id, find.text('Sin respuesta')), findsOneWidget);
    expect(inCard(measuring.id, find.text('Midiendo…')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
