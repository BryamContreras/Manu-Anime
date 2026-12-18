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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 5, 14, 12),
    child: ListenableBuilder(
      listenable: settings,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AppearanceOption(
            label: 'Tema',
            inlineWidth: 330,
            control: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 224),
              child: SegmentedButton<Brightness>(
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
                expandedInsets: EdgeInsets.zero,
                selected: {settings.brightness},
                onSelectionChanged: (selection) => unawaited(
                  _save(
                    context,
                    () => settings.setBrightness(selection.single),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _AppearanceOption(
            label: 'Color de acento',
            inlineWidth: 520,
            control: LayoutBuilder(
              builder: (context, constraints) {
                const columns = 6;
                const spacing = 2.0;
                final cellWidth =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                final swatchSize = cellWidth < 48 ? cellWidth : 48.0;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: 52,
                  ),
                  itemCount: AccentColor.values.length,
                  itemBuilder: (context, index) {
                    final color = AccentColor.values[index];
                    return Center(
                      child: _AccentSwatch(
                        color: color,
                        size: swatchSize,
                        selected: color == settings.accent,
                        onPressed: () {
                          if (color != settings.accent) {
                            unawaited(
                              _save(context, () => settings.setAccent(color)),
                            );
                          }
                        },
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _AppearanceOption extends StatelessWidget {
  const _AppearanceOption({
    required this.label,
    required this.inlineWidth,
    required this.control,
  });

  final String label;
  final double inlineWidth;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: Theme.of(context).textTheme.titleSmall);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth >= inlineWidth * scale
          ? Row(
              children: [
                text,
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: control,
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [text, const SizedBox(height: 4), control],
            ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.color,
    required this.selected,
    required this.onPressed,
    required this.size,
  });

  final AccentColor color;
  final bool selected;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: color.label,
      isSelected: selected,
      onPressed: onPressed,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style:
          IconButton.styleFrom(
            fixedSize: Size.square(size),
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
        width: size - 8,
        height: size - 8,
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
