import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/appearance/glass_popups.dart';

void main() {
  testWidgets('blurs the dialog backdrop and keeps outside dismissal', (
    tester,
  ) async {
    Color? tint;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showGlassDialog<void>(
                context: context,
                builder: (context) {
                  tint = Theme.of(context).dialogTheme.backgroundColor;
                  return const AlertDialog(title: Text('Ventana'));
                },
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(tint?.a, lessThan(1));
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.tapAt(const Offset(16, 110));
    await tester.pumpAndSettle();
    expect(find.text('Ventana'), findsNothing);
  });

  testWidgets('selects a value in a blurred compact menu and can clear it', (
    tester,
  ) async {
    int? selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 210,
              child: GlassSelect<int>(
                label: 'Género',
                value: selected,
                onChanged: (value) => setState(() => selected = value),
                options: const [(null, 'Todos'), (1, 'Acción'), (2, 'Comedia')],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Género'));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<(int?,)>, 'Comedia'));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.tap(find.byTooltip('Género'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<(int?,)>, 'Todos'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
  });

  testWidgets('displays a blurred bottom sheet with standard modal dismissal', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showGlassBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (context) => ListTile(
                  title: const Text('Cerrar panel'),
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              child: const Text('Abrir panel'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir panel'));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(find.text('Cerrar panel'));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
