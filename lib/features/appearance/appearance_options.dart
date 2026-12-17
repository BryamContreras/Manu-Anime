import 'dart:async';

import 'package:flutter/material.dart';

import 'appearance_settings.dart';

class AppearanceOptions extends StatelessWidget {
  const AppearanceOptions({
    super.key,
    required this.settings,
    required this.onSaveError,
  });

  final AppearanceSettings settings;
  final VoidCallback onSaveError;

  Future<void> _save(
    BuildContext context,
    Future<void> Function() change,
  ) async {
    try {
      await change();
    } catch (_) {
      if (context.mounted) onSaveError();
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: ListenableBuilder(
          listenable: settings,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Apariencia', style: text.titleLarge),
              const SizedBox(height: 16),
              Text('Tema', style: text.titleSmall),
              const SizedBox(height: 7),
              SegmentedButton<Brightness>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: Brightness.light,
                    icon: Icon(Icons.light_mode_outlined),
                    label: Text('Claro'),
                  ),
                  ButtonSegment(
                    value: Brightness.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    label: Text('Oscuro'),
                  ),
                ],
                selected: {settings.brightness},
                onSelectionChanged: (selection) => unawaited(
                  _save(
                    context,
                    () => settings.setBrightness(selection.single),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text('Color de acento', style: text.titleSmall),
              const SizedBox(height: 7),
              LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 8.0;
                  const compactColumns = 3;
                  final count = AccentColor.values.length;
                  double widthFor(int columns) =>
                      _AccentSwatch.size * columns + spacing * (columns - 1);
                  return ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth >= widthFor(count)
                          ? widthFor(count)
                          : widthFor(compactColumns),
                    ),
                    child: Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (final color in AccentColor.values)
                          _AccentSwatch(
                            color: color,
                            selected: color == settings.accent,
                            onPressed: () {
                              if (color != settings.accent) {
                                unawaited(
                                  _save(
                                    context,
                                    () => settings.setAccent(color),
                                  ),
                                );
                              }
                            },
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.color,
    required this.selected,
    required this.onPressed,
  });

  static const size = 56.0;

  final AccentColor color;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: color.label,
      isSelected: selected,
      onPressed: onPressed,
      style:
          IconButton.styleFrom(
            fixedSize: const Size.square(size),
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
          ).copyWith(
            side: WidgetStateBorderSide.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return BorderSide(color: colors.primary, width: 2);
              }
              return selected
                  ? BorderSide(color: colors.onSurface, width: 2)
                  : BorderSide.none;
            }),
          ),
      icon: Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.swatch,
          shape: BoxShape.circle,
          border: Border.all(color: colors.onSurface.withValues(alpha: .16)),
        ),
        child: selected
            ? const Icon(
                Icons.check_rounded,
                color: Color(0xFF202637),
                size: 24,
              )
            : null,
      ),
    );
  }
}
