import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../rooms/room_chat_text.dart';
import '../rooms/room_client.dart';

class RoomMessageMarquee extends StatelessWidget {
  const RoomMessageMarquee({
    super.key,
    required this.messages,
    required this.visible,
  });

  final List<RoomChatMessage> messages;
  final bool visible;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 720;
      return _MarqueeTrack(
        messages: messages,
        visible: visible,
        width: constraints.maxWidth,
        speed: wide ? 188 : 150,
        style: Theme.of(context).textTheme.titleMedium!.copyWith(
          color: Colors.white,
          fontSize: wide ? 22 : 19,
          fontWeight: FontWeight.w700,
          shadows: const [Shadow(color: Colors.black, blurRadius: 5)],
        ),
      );
    },
  );
}

class _MarqueeTrack extends StatefulWidget {
  const _MarqueeTrack({
    required this.messages,
    required this.visible,
    required this.width,
    required this.speed,
    required this.style,
  });

  final List<RoomChatMessage> messages;
  final bool visible;
  final double width;
  final double speed;
  final TextStyle style;

  @override
  State<_MarqueeTrack> createState() => _MarqueeTrackState();
}

typedef _MovingMessage = ({
  double start,
  double width,
  double height,
  Text label,
});

class _MarqueeTrackState extends State<_MarqueeTrack>
    with SingleTickerProviderStateMixin {
  static const _gap = 36.0;
  final _messages = Queue<_MovingMessage>();
  final _distance = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker(_onTick);
  String? _lastSeen;
  Duration _lastFrame = Duration.zero;

  @override
  void initState() {
    super.initState();
    _lastSeen = widget.messages.lastOrNull?.id;
  }

  @override
  void didUpdateWidget(_MarqueeTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final latest = widget.messages.lastOrNull?.id;
    if (!widget.visible || !oldWidget.visible) {
      _lastSeen = latest;
      _messages.clear();
      _stop();
      return;
    }
    if (latest == null || latest == _lastSeen) return;

    final previous = widget.messages.lastIndexWhere(
      (item) => item.id == _lastSeen,
    );
    _lastSeen = latest;
    for (final message in widget.messages.skip(previous + 1)) {
      _append(message);
    }
    if (_messages.isNotEmpty && !_ticker.isActive) _ticker.start();
  }

  void _append(RoomChatMessage message) {
    final span = roomChatSpan(
      message.text,
      widget.style,
      prefix: '${message.name}: ',
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: span,
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final last = _messages.lastOrNull;
    // Move a single lane at one speed. New text enters behind the previous
    // message's trailing edge, even while that message is still on screen.
    final entry = widget.width + _distance.value;
    _messages.add((
      start: last == null
          ? entry
          : math.max(entry, last.start + last.width + _gap),
      width: painter.width.ceilToDouble() + 1,
      height: painter.height,
      label: Text.rich(
        span,
        key: ValueKey(message.id),
        style: widget.style,
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
        softWrap: false,
      ),
    ));
    painter.dispose();
  }

  Iterable<_MovingMessage> _visibleAt(double distance) =>
      _messages.takeWhile((item) => item.start - distance <= widget.width);

  void _onTick(Duration elapsed) {
    final current = _distance.value;
    final next =
        current +
        (elapsed - _lastFrame).inMicroseconds *
            widget.speed /
            Duration.microsecondsPerSecond;
    final before = _visibleAt(current).length;
    _lastFrame = elapsed;
    var removed = false;
    while (_messages.isNotEmpty &&
        _messages.first.start + _messages.first.width <= next) {
      _messages.removeFirst();
      removed = true;
    }
    // Only entry or exit changes the widget tree. Movement repaints the lane.
    if (removed || _visibleAt(next).length != before) setState(() {});
    if (_messages.isEmpty) {
      _stop();
    } else {
      _distance.value = next;
    }
  }

  void _stop() {
    _ticker.stop();
    _lastFrame = Duration.zero;
    _distance.value = 0;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _distance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onscreen = _visibleAt(_distance.value).toList(growable: false);
    if (onscreen.isEmpty) return const SizedBox.shrink();
    final height = onscreen.fold(
      46.0,
      (value, item) => math.max(value, item.height + 14),
    );
    return RepaintBoundary(
      child: ColoredBox(
        color: const Color(0x52000000),
        child: SizedBox(
          height: height,
          child: Flow(
            delegate: _MarqueeFlowDelegate(onscreen, _distance),
            children: [
              for (final item in onscreen)
                Align(
                  key: item.label.key,
                  alignment: Alignment.centerLeft,
                  child: item.label,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MarqueeFlowDelegate extends FlowDelegate {
  _MarqueeFlowDelegate(this.messages, this.distance) : super(repaint: distance);

  final List<_MovingMessage> messages;
  final ValueNotifier<double> distance;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(
        width: messages[i].width,
        height: constraints.maxHeight,
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    final offset = distance.value;
    for (var i = 0; i < messages.length; i++) {
      context.paintChild(
        i,
        transform: Matrix4.translationValues(messages[i].start - offset, 0, 0),
      );
    }
  }

  @override
  bool shouldRelayout(_MarqueeFlowDelegate oldDelegate) =>
      messages != oldDelegate.messages;

  @override
  bool shouldRepaint(_MarqueeFlowDelegate oldDelegate) =>
      messages != oldDelegate.messages;
}
