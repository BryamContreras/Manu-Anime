import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class PosterCarousel extends StatefulWidget {
  const PosterCarousel({
    required this.height,
    required this.itemWidth,
    required this.itemCount,
    required this.itemBuilder,
    super.key,
  });

  final double height;
  final double itemWidth;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<PosterCarousel> createState() => _PosterCarouselState();
}

class _PosterCarouselState extends State<PosterCarousel> {
  static const _spacing = 12.0;
  static const _scrollbarSpace = 10.0;
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    final list = ScrollConfiguration(
      behavior: behavior.copyWith(
        scrollbars: false,
        dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: ListView.separated(
        controller: _controller,
        primary: false,
        padding: EdgeInsets.zero,
        scrollDirection: Axis.horizontal,
        itemCount: widget.itemCount,
        separatorBuilder: (_, _) => const SizedBox(width: _spacing),
        itemBuilder: (context, index) => SizedBox(
          width: widget.itemWidth,
          child: widget.itemBuilder(context, index),
        ),
      ),
    );
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    return SizedBox(
      height: widget.height + (desktop ? _scrollbarSpace : 0),
      child: desktop
          ? Scrollbar(
              controller: _controller,
              thumbVisibility: true,
              thickness: 5,
              scrollbarOrientation: ScrollbarOrientation.bottom,
              child: Padding(
                padding: const EdgeInsets.only(bottom: _scrollbarSpace),
                child: list,
              ),
            )
          : list,
    );
  }
}
