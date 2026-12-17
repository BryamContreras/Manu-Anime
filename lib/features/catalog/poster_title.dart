import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show MatrixUtils, OverflowBoxFit;

/// Reveals an overflowing title once while it is visible in the active view.
class PosterTitle extends StatefulWidget {
  const PosterTitle({required this.title, required this.style, super.key});

  final String title;
  final TextStyle style;

  @override
  State<PosterTitle> createState() => _PosterTitleState();
}

class _PosterTitleState extends State<PosterTitle> {
  static const _previewDelay = Duration(milliseconds: 450);
  static const _endPause = Duration(milliseconds: 700);
  final _scrollPositions = <ScrollPosition>{};
  Size _viewSize = Size.zero;
  Timer? _previewTimer;
  bool _enabled = false;
  bool _overflowing = false;
  bool _visibilityScheduled = false;
  bool _visible = false;
  bool _preview = false;

  bool get _scrolling =>
      _scrollPositions.any((position) => position.isScrollingNotifier.value);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _viewSize = MediaQuery.sizeOf(context);
    _updateScrollPositions(_enabled ? _ancestorScrollPositions() : {});
    if (!_enabled) _resetPreview(rebuild: false);
  }

  @override
  void didUpdateWidget(PosterTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.title != oldWidget.title) _resetPreview(rebuild: false);
  }

  Set<ScrollPosition> _ancestorScrollPositions() {
    final positions = <ScrollPosition>{};
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      positions.add(scrollable.position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    return positions;
  }

  void _updateScrollPositions(Set<ScrollPosition> positions) {
    for (final position in _scrollPositions.difference(positions)) {
      position.removeListener(_scrollOffsetChanged);
      position.isScrollingNotifier.removeListener(_scheduleVisibilityCheck);
      _scrollPositions.remove(position);
    }
    for (final position in positions.difference(_scrollPositions)) {
      position.addListener(_scrollOffsetChanged);
      position.isScrollingNotifier.addListener(_scheduleVisibilityCheck);
      _scrollPositions.add(position);
    }
  }

  void _scrollOffsetChanged() {
    // User drags and flings are handled at start and end. A programmatic jump
    // can move the viewport without changing its scrolling activity.
    if (!_scrolling) _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityScheduled || (!_overflowing && !_visible)) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (!mounted) return;
      final visible = _canPreview();
      if (visible == _visible) return;
      if (visible) {
        _visible = true;
        _previewTimer = Timer(_previewDelay, () {
          if (_canPreview()) {
            setState(() => _preview = true);
          } else {
            _visible = false;
          }
        });
      } else {
        _resetPreview(rebuild: true);
      }
    });
  }

  bool _canPreview() {
    if (!_enabled || !_overflowing || _scrolling) return false;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;

    var viewport = Offset.zero & _viewSize;
    for (final position in _scrollPositions) {
      final scrollBox = position.context.notificationContext
          ?.findRenderObject();
      if (scrollBox is! RenderBox || !scrollBox.hasSize) return false;
      viewport = viewport.intersect(_globalBounds(scrollBox));
    }
    final bounds = _globalBounds(renderObject);
    final visible = viewport.intersect(bounds);
    return !visible.isEmpty &&
        visible.width >= bounds.width * .85 &&
        visible.height >= bounds.height - .5;
  }

  static Rect _globalBounds(RenderBox box) => MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );

  void _finishPreview() {
    _previewTimer = Timer(_endPause, () => setState(() => _preview = false));
  }

  void _resetPreview({required bool rebuild}) {
    _visible = false;
    _previewTimer?.cancel();
    _previewTimer = null;
    if (_preview) {
      _preview = false;
      if (rebuild) setState(() {});
    }
  }

  @override
  void dispose() {
    _updateScrollPositions({});
    _resetPreview(rebuild: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final style = widget.style;
    final label = Text(
      title,
      style: style,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
    if (!_enabled) return label;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || constraints.maxWidth <= 0) {
          _overflowing = false;
          _scheduleVisibilityCheck();
          return label;
        }
        final direction = Directionality.of(context);
        var measuredStyle = DefaultTextStyle.of(context).style.merge(style);
        if (MediaQuery.boldTextOf(context)) {
          measuredStyle = measuredStyle.copyWith(fontWeight: FontWeight.bold);
        }
        measuredStyle = measuredStyle.copyWith(
          letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
          wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
        );
        final measure = TextPainter(
          text: TextSpan(text: title, style: measuredStyle),
          textDirection: direction,
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: 1,
        )..layout();
        final distance = measure.width - constraints.maxWidth;
        measure.dispose();
        _overflowing = distance > 1;
        _scheduleVisibilityCheck();
        if (!_overflowing || !_preview) return label;

        return Semantics(
          label: title,
          excludeSemantics: true,
          child: RepaintBoundary(
            child: ClipRect(
              child: TweenAnimationBuilder<double>(
                key: ValueKey((title, distance, direction)),
                tween: Tween(begin: 0, end: distance),
                duration: Duration(
                  milliseconds: (distance / 36 * 1000).ceil().clamp(300, 8000),
                ),
                onEnd: _finishPreview,
                builder: (context, offset, child) {
                  // A layout change can move this title without a scroll event.
                  _scheduleVisibilityCheck();
                  return Transform.translate(
                    offset: Offset(
                      direction == TextDirection.ltr ? -offset : offset,
                      0,
                    ),
                    transformHitTests: false,
                    child: child,
                  );
                },
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  fit: OverflowBoxFit.deferToChild,
                  minWidth: 0,
                  maxWidth: double.infinity,
                  child: Text(
                    title,
                    style: style,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
