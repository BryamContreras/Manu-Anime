import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

final _blur = ImageFilter.blur(sigmaX: 12, sigmaY: 12);
const _menuRadius = BorderRadius.all(Radius.circular(12));
const _sheetRadius = BorderRadius.vertical(top: Radius.circular(22));

Color _tint(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return colors.surfaceContainerHigh.withValues(
    alpha: colors.brightness == Brightness.dark ? .84 : .87,
  );
}

Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  barrierColor: Colors.black26,
  builder: (context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: ClipRect(
            child: BackdropFilter(
              filter: _blur,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        Theme(
          data: theme.copyWith(
            dialogTheme: theme.dialogTheme.copyWith(
              backgroundColor: _tint(context),
              surfaceTintColor: Colors.transparent,
            ),
          ),
          child: Builder(builder: builder),
        ),
      ],
    );
  },
);

Future<T?> showGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool showDragHandle = false,
  Clip clipBehavior = Clip.antiAlias,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: isScrollControlled,
  useSafeArea: useSafeArea,
  clipBehavior: clipBehavior,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black26,
  shape: const RoundedRectangleBorder(borderRadius: _sheetRadius),
  showDragHandle: false,
  builder: (context) => _GlassSurface(
    radius: _sheetRadius,
    child: showDragHandle
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Flexible(child: Builder(builder: builder)),
            ],
          )
        : Builder(builder: builder),
  ),
);

Future<T?> showGlassMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  PopupMenuPositionBuilder? positionBuilder,
  BoxConstraints? constraints,
}) {
  if (items.isEmpty) return Future.value();
  return showMenu<T>(
    context: context,
    position: position,
    positionBuilder: positionBuilder,
    constraints: constraints,
    color: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(borderRadius: _menuRadius),
    menuPadding: EdgeInsets.zero,
    items: [_GlassMenuEntries(items: items)],
  );
}

class GlassPopupMenuButton<T> extends StatefulWidget {
  const GlassPopupMenuButton({
    required this.itemBuilder,
    required this.onSelected,
    this.icon,
    this.child,
    this.tooltip,
    this.enabled = true,
    this.constraints,
    super.key,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final Widget? icon;
  final Widget? child;
  final String? tooltip;
  final bool enabled;
  final BoxConstraints? constraints;

  @override
  State<GlassPopupMenuButton<T>> createState() =>
      _GlassPopupMenuButtonState<T>();
}

class _GlassPopupMenuButtonState<T> extends State<GlassPopupMenuButton<T>> {
  bool _expanded = false;

  Future<void> _open() async {
    if (_expanded) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    var position = RelativeRect.fill;
    setState(() => _expanded = true);
    final value = await showGlassMenu<T>(
      context: context,
      positionBuilder: (_, _) {
        if (!button.attached || !overlay.attached) return position;
        final origin = button.localToGlobal(Offset.zero, ancestor: overlay);
        return position = RelativeRect.fromRect(
          origin & button.size,
          Offset.zero & overlay.size,
        );
      },
      constraints: widget.constraints,
      items: items,
    );
    if (!mounted) return;
    setState(() => _expanded = false);
    if (value != null) widget.onSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final tooltip =
        widget.tooltip ?? MaterialLocalizations.of(context).showMenuTooltip;
    final onPressed = widget.enabled ? _open : null;
    final child = widget.child;
    return Semantics(
      expanded: _expanded,
      child: child != null
          ? Tooltip(
              message: tooltip,
              child: InkWell(
                onTap: onPressed,
                borderRadius: _menuRadius,
                child: child,
              ),
            )
          : IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              icon: widget.icon ?? Icon(Icons.adaptive.more),
            ),
    );
  }
}

class GlassSelect<T> extends StatelessWidget {
  const GlassSelect({
    required this.value,
    required this.label,
    required this.options,
    required this.onChanged,
    this.decoration = const InputDecoration(),
    super.key,
  });

  final T? value;
  final String label;
  final List<(T?, String)> options;
  final ValueChanged<T?>? onChanged;
  final InputDecoration decoration;

  @override
  Widget build(BuildContext context) {
    final selected = options.where((option) => option.$1 == value).firstOrNull;
    return GlassPopupMenuButton<(T?,)>(
      tooltip: label,
      enabled: onChanged != null,
      onSelected: (selection) => onChanged?.call(selection.$1),
      itemBuilder: (context) => [
        for (final (key, title) in options)
          CheckedPopupMenuItem<(T?,)>(
            value: (key,),
            checked: key == value,
            child: Text(title),
          ),
      ],
      child: InputDecorator(
        decoration: decoration.copyWith(enabled: onChanged != null),
        child: Row(
          children: [
            Expanded(
              child: Text(
                selected?.$2 ?? label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.arrow_drop_down_rounded),
          ],
        ),
      ),
    );
  }
}

class _GlassMenuEntries<T> extends PopupMenuEntry<T> {
  const _GlassMenuEntries({required this.items});

  final List<PopupMenuEntry<T>> items;

  @override
  double get height => items.fold(16, (height, item) => height + item.height);

  @override
  bool represents(T? value) => items.any((item) => item.represents(value));

  @override
  State<_GlassMenuEntries<T>> createState() => _GlassMenuEntriesState<T>();
}

class _GlassMenuEntriesState<T> extends State<_GlassMenuEntries<T>> {
  @override
  Widget build(BuildContext context) => _GlassSurface(
    radius: _menuRadius,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.items,
      ),
    ),
  );
}

class _GlassSurface extends StatelessWidget {
  const _GlassSurface({required this.radius, required this.child});

  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: radius,
    child: BackdropFilter(
      filter: _blur,
      child: Material(color: _tint(context), child: child),
    ),
  );
}
