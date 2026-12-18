import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../appearance/glass_popups.dart';
import '../media_colors.dart';
import '../rooms/room_client.dart';
import 'player_picture_in_picture.dart';
import 'room_message_marquee.dart';

class FullscreenVideo extends StatefulWidget {
  const FullscreenVideo({
    super.key,
    required this.player,
    required this.controller,
    required this.title,
    required this.onExit,
    this.episodeLabel,
    this.statusMessage,
    this.hasError = false,
    this.backLabel = 'Volver',
    this.actions = const [],
    this.initialBrightness = .5,
    this.onBrightnessChanged,
    this.canControlPlayback = true,
    this.onTogglePlayback,
    this.onSeek,
    this.showEpisodeNavigation = false,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.previousEpisodeWithAd = false,
    this.nextEpisodeWithAd = false,
    this.showOpeningSkip = false,
    this.onOpeningDismissed,
    this.isFullscreen = true,
    this.onToggleFullscreen,
    this.room,
    this.showRoomMessages = false,
    this.showHeader = true,
  });

  final Player player;
  final VideoController controller;
  final String title;
  final VoidCallback onExit;
  final String? episodeLabel;
  final String? statusMessage;
  final bool hasError;
  final String backLabel;
  final List<Widget> actions;
  final double initialBrightness;
  final Future<void> Function(double level)? onBrightnessChanged;
  final bool canControlPlayback;
  final Future<void> Function()? onTogglePlayback;
  final Future<void> Function(Duration position)? onSeek;
  final bool showEpisodeNavigation;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final bool previousEpisodeWithAd;
  final bool nextEpisodeWithAd;
  final bool showOpeningSkip;
  final VoidCallback? onOpeningDismissed;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;
  final RoomSession? room;
  final bool showRoomMessages;
  final bool showHeader;

  @override
  State<FullscreenVideo> createState() => _FullscreenVideoState();
}

class _FullscreenVideoState extends State<FullscreenVideo> {
  static const _seekSeconds = 10;

  final _focusNode = FocusNode(debugLabel: 'Fullscreen video');
  late double _brightness = widget.initialBrightness.clamp(0.0, 1.0);
  late double _volume = widget.player.state.volume.clamp(0.0, 100.0);
  late bool _playing = widget.player.state.playing;
  late bool _buffering = widget.player.state.buffering;
  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<bool>? _bufferingSubscription;
  Timer? _controlsTimer;
  Timer? _noticeTimer;
  bool _controlsVisible = true;
  bool _isScrubbing = false;
  bool _brightnessAdjusted = false;
  bool _showingOptions = false;
  ({IconData icon, String text, Alignment alignment, double? level})? _notice;

  bool get _touchControls =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
    _playingSubscription = widget.player.stream.playing.listen((playing) {
      if (!mounted || playing == _playing) return;
      setState(() => _playing = playing);
      if (playing) {
        _scheduleHide();
      } else {
        _showControls();
      }
    });
    _bufferingSubscription = widget.player.stream.buffering.listen((buffering) {
      if (mounted && buffering != _buffering) {
        setState(() => _buffering = buffering);
        if (buffering) {
          _showControls();
        } else {
          _scheduleHide();
        }
      }
    });
    _scheduleHide();
  }

  @override
  void didUpdateWidget(FullscreenVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canControlPlayback) _isScrubbing = false;
    if (!_brightnessAdjusted &&
        oldWidget.initialBrightness != widget.initialBrightness) {
      _brightness = widget.initialBrightness.clamp(0.0, 1.0);
    }
    if (oldWidget.statusMessage != widget.statusMessage) {
      if (widget.statusMessage != null) _controlsVisible = true;
      _scheduleHide();
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controlsTimer?.cancel();
    _noticeTimer?.cancel();
    unawaited(_playingSubscription?.cancel());
    unawaited(_bufferingSubscription?.cancel());
    super.dispose();
  }

  void _scheduleHide() {
    _controlsTimer?.cancel();
    if (!_playing ||
        _isScrubbing ||
        _showingOptions ||
        _buffering ||
        widget.statusMessage != null) {
      return;
    }
    _controlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  void _tapVideo() {
    if (!_touchControls || !_controlsVisible) {
      _showControls();
      return;
    }
    _controlsTimer?.cancel();
    setState(() => _controlsVisible = false);
  }

  void _togglePlayback() {
    _showControls();
    if (!widget.canControlPlayback) return;
    unawaited(_command(widget.onTogglePlayback ?? widget.player.playOrPause));
  }

  void _skip(int seconds) {
    if (!widget.canControlPlayback) return;
    if (_controlsVisible) _scheduleHide();
    final state = widget.player.state;
    final proposed = state.position + Duration(seconds: seconds);
    _seek(proposed);
    final back = seconds < 0;
    _showNotice(
      back ? Icons.replay_10_rounded : Icons.forward_10_rounded,
      back ? '−10 s' : '+10 s',
      back ? const Alignment(-.62, 0) : const Alignment(.62, 0),
    );
  }

  void _seek(Duration requested) {
    if (!widget.canControlPlayback) return;
    final duration = widget.player.state.duration;
    var position = requested < Duration.zero ? Duration.zero : requested;
    if (duration > Duration.zero && position > duration) position = duration;
    final seek = widget.onSeek ?? widget.player.seek;
    unawaited(_command(() => seek(position)));
  }

  void _skipOpening() {
    if (!widget.canControlPlayback) return;
    final playback = widget.player.state;
    if (playback.duration <= Duration.zero) return;
    _seek(playback.position + const Duration(seconds: 85));
    widget.onOpeningDismissed?.call();
  }

  Future<void> _command(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        _showNotice(
          Icons.error_outline_rounded,
          'El reproductor no respondió',
          Alignment.center,
        );
      }
    }
  }

  void _changeBrightness(double delta) {
    final next = (_brightness + delta).clamp(0.0, 1.0);
    setState(() {
      _brightness = next;
      _brightnessAdjusted = true;
    });
    final brightnessChanged = widget.onBrightnessChanged;
    if (brightnessChanged != null) {
      unawaited(_command(() => brightnessChanged(next)));
    }
    _showNotice(
      Icons.brightness_6_rounded,
      'Brillo ${(next * 100).round()} %',
      const Alignment(-.62, 0),
      level: next,
    );
  }

  void _changeVolume(double delta) {
    _volume = (_volume + delta * 100).clamp(0.0, 100.0);
    final volume = _volume;
    unawaited(_command(() => widget.player.setVolume(volume)));
    _showNotice(
      volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      'Volumen ${volume.round()} %',
      const Alignment(.62, 0),
      level: volume / 100,
    );
  }

  void _showNotice(
    IconData icon,
    String text,
    Alignment alignment, {
    double? level,
  }) {
    _noticeTimer?.cancel();
    setState(
      () => _notice = (
        icon: icon,
        text: text,
        alignment: alignment,
        level: level,
      ),
    );
    _noticeTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _scroll(PointerSignalEvent event, ValueChanged<double> onAdjustment) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      onAdjustment((-event.scrollDelta.dy / 700).clamp(-.16, .16));
    });
  }

  Widget _side({required bool left, required double height}) {
    final adjust = left ? _changeBrightness : _changeVolume;
    final jump = left ? -_seekSeconds : _seekSeconds;
    return Expanded(
      flex: 2,
      child: Semantics(
        button: !_touchControls && widget.canControlPlayback,
        label: !_touchControls && widget.canControlPlayback
            ? (left ? 'Retroceder 10 segundos' : 'Avanzar 10 segundos')
            : (left ? 'Brillo' : 'Volumen'),
        hint: left
            ? 'Desliza hacia arriba o abajo para ajustar el brillo'
            : 'Desliza hacia arriba o abajo para ajustar el volumen',
        onTap: !_touchControls && widget.canControlPlayback
            ? () => _skip(jump)
            : null,
        child: Listener(
          onPointerSignal: (signal) => _scroll(signal, adjust),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _tapVideo,
            onDoubleTap: widget.canControlPlayback ? () => _skip(jump) : null,
            onVerticalDragStart: left
                ? null
                : (_) => _volume = widget.player.state.volume,
            onVerticalDragUpdate: (details) {
              adjust(-details.delta.dy / height.clamp(280.0, 620.0));
            },
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  Widget _video() {
    final video = Video(
      controller: widget.controller,
      controls: NoVideoControls,
      fit: BoxFit.contain,
      pauseUponEnteringBackgroundMode:
          !PlayerPictureInPicture.usesAndroidLifecycle,
    );
    if (widget.onBrightnessChanged != null) return video;
    final gain = .2 + _brightness * 1.6;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix([
        gain,
        0,
        0,
        0,
        0,
        0,
        gain,
        0,
        0,
        0,
        0,
        0,
        gain,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      child: video,
    );
  }

  @override
  Widget build(BuildContext context) {
    final centerLabel = _playing ? 'Pausar' : 'Reproducir';
    final status =
        widget.statusMessage ?? (_buffering ? 'Cargando video…' : null);
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onExit,
        const SingleActivator(LogicalKeyboardKey.f11): () =>
            (widget.onToggleFullscreen ?? widget.onExit)(),
        const SingleActivator(LogicalKeyboardKey.space): _togglePlayback,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _skip(-_seekSeconds),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _skip(_seekSeconds),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _changeVolume(.05),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _changeVolume(-.05),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            _changeBrightness(.05),
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _changeBrightness(-.05),
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        child: MouseRegion(
          cursor: _controlsVisible
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          onHover: (_) => _showControls(),
          child: Material(
            color: Colors.black,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compactVideo =
                    _touchControls &&
                    !widget.showHeader &&
                    constraints.maxHeight < 240;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    _video(),
                    Row(
                      children: [
                        _side(left: true, height: constraints.maxHeight),
                        if (_touchControls)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _tapVideo,
                              child: const SizedBox.expand(),
                            ),
                          )
                        else
                          Expanded(
                            child: Semantics(
                              button: widget.canControlPlayback,
                              label: widget.canControlPlayback
                                  ? centerLabel
                                  : null,
                              onTap: widget.canControlPlayback
                                  ? _togglePlayback
                                  : null,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                excludeFromSemantics: true,
                                onTap: _togglePlayback,
                                child: Center(
                                  child: AnimatedSwitcher(
                                    duration: transitionDuration,
                                    child:
                                        widget.canControlPlayback &&
                                            !_playing &&
                                            status == null
                                        ? const _PlayerCenterIcon(
                                            icon: Icons.play_arrow_rounded,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        _side(left: false, height: constraints.maxHeight),
                      ],
                    ),
                    if (_touchControls &&
                        widget.canControlPlayback &&
                        status == null)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: compactVideo
                              ? 88 + MediaQuery.paddingOf(context).bottom
                              : 0,
                        ),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _controls(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _touchButton(
                                    'Retroceder 10 segundos',
                                    Icons.replay_10_rounded,
                                    () => _skip(-_seekSeconds),
                                  ),
                                  const SizedBox(width: 14),
                                  _touchButton(
                                    centerLabel,
                                    _playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    _togglePlayback,
                                    size: 60,
                                  ),
                                  const SizedBox(width: 14),
                                  _touchButton(
                                    'Avanzar 10 segundos',
                                    Icons.forward_10_rounded,
                                    () => _skip(_seekSeconds),
                                  ),
                                ],
                              ),
                              transitionDuration,
                            ),
                          ),
                        ),
                      ),
                    Center(
                      child: IgnorePointer(
                        child: AnimatedSwitcher(
                          duration: transitionDuration,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: Tween(
                                    begin: .96,
                                    end: 1.0,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: status == null
                              ? const SizedBox.shrink()
                              : _PlaybackStatus(
                                  key: ValueKey(widget.hasError),
                                  message: status,
                                  hasError: widget.hasError,
                                ),
                        ),
                      ),
                    ),
                    if (_notice case final notice?)
                      Align(
                        alignment:
                            status == null ||
                                notice.alignment != Alignment.center
                            ? notice.alignment
                            : const Alignment(0, .6),
                        child: IgnorePointer(
                          child: _PlayerNotice(
                            icon: notice.icon,
                            text: notice.text,
                            level: notice.level,
                          ),
                        ),
                      ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _controls(
                        widget.showHeader
                            ? _header(context, constraints.maxWidth)
                            : const SizedBox.shrink(),
                        transitionDuration,
                      ),
                    ),
                    if (widget.room case final room?
                        when widget.showRoomMessages)
                      Positioned(
                        top: MediaQuery.paddingOf(context).top + 66,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: ListenableBuilder(
                            key: ObjectKey(room),
                            listenable: room,
                            builder: (context, _) => RoomMessageMarquee(
                              messages: room.messages,
                              visible: true,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: _controls(
                        _footer(context, status, compactVideo: compactVideo),
                        transitionDuration,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _touchButton(
    String label,
    IconData icon,
    VoidCallback onPressed, {
    double size = 48,
  }) => IconButton.filled(
    tooltip: label,
    onPressed: onPressed,
    iconSize: size / 2,
    style: IconButton.styleFrom(
      backgroundColor: Colors.black54,
      foregroundColor: Colors.white,
      fixedSize: Size.square(size),
    ),
    icon: Icon(icon),
  );

  Widget _controls(Widget child, Duration duration) => IgnorePointer(
    ignoring: !_controlsVisible,
    child: ExcludeFocus(
      excluding: !_controlsVisible,
      child: ExcludeSemantics(
        excluding: !_controlsVisible,
        child: AnimatedOpacity(
          opacity: _controlsVisible ? 1 : 0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: child,
        ),
      ),
    ),
  );

  Widget _header(BuildContext context, double width) {
    final theme = Theme.of(context);
    final horizontal = width >= 900 ? 28.0 : 12.0;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xE6000000), Colors.transparent],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 28),
          child: IconTheme(
            data: const IconThemeData(color: Colors.white),
            child: Row(
              children: [
                IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: widget.backLabel,
                  onPressed: widget.onExit,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.episodeLabel case final episode?)
                        Text(
                          episode,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.accentOnDark,
                          ),
                        ),
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(
    BuildContext context,
    String? status, {
    required bool compactVideo,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = constraints.maxWidth >= 900 ? 28.0 : 12.0;
        final playWidth = _touchControls && widget.canControlPlayback ? 0 : 48;
        final transportWidth = widget.showEpisodeNavigation
            ? playWidth +
                  96 +
                  (widget.previousEpisodeWithAd ? 22 : 0) +
                  (widget.nextEpisodeWithAd ? 22 : 0)
            : playWidth;
        final canSkipOpening =
            widget.showOpeningSkip &&
            widget.canControlPlayback &&
            status == null;
        final compact =
            constraints.maxWidth <
            horizontal * 2 +
                transportWidth +
                widget.actions.length * 48 +
                (compactVideo && canSkipOpening ? 48 : 0) +
                48 +
                24;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compactVideo && canSkipOpening)
              _OpeningSkipAfterStart(
                key: ValueKey(widget.episodeLabel),
                player: widget.player,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.only(right: horizontal),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _OpeningSkip(
                        onSkip: _skipOpening,
                        onDismiss: widget.onOpeningDismissed,
                      ),
                    ),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xEE000000)],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 4, horizontal, 5),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: compactVideo ? 30 : null,
                        child: _PlaybackTimeline(
                          key: ValueKey((
                            widget.episodeLabel,
                            widget.canControlPlayback,
                          )),
                          player: widget.player,
                          visible: _controlsVisible,
                          seek: widget.canControlPlayback ? _seek : null,
                          onScrubbing: (scrubbing) {
                            _isScrubbing = scrubbing;
                            _showControls();
                          },
                        ),
                      ),
                      IconButtonTheme(
                        data: IconButtonThemeData(
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                            disabledForegroundColor: Colors.white38,
                          ),
                        ),
                        child: Row(
                          children: [
                            if (widget.showEpisodeNavigation)
                              _episodeControl(
                                label: 'Episodio anterior',
                                onPressed: widget.onPreviousEpisode,
                                icon: Icons.skip_previous_rounded,
                                withAd: widget.previousEpisodeWithAd,
                              ),
                            if (!_touchControls || !widget.canControlPlayback)
                              IconButton(
                                tooltip: _playing ? 'Pausar' : 'Reproducir',
                                onPressed: widget.canControlPlayback
                                    ? _togglePlayback
                                    : null,
                                icon: Icon(
                                  _playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 28,
                                  color: widget.canControlPlayback
                                      ? Theme.of(context)
                                            .colorScheme
                                            .accentOnDark
                                      : null,
                                ),
                              ),
                            if (widget.showEpisodeNavigation)
                              _episodeControl(
                                label: 'Episodio siguiente',
                                onPressed: widget.onNextEpisode,
                                icon: Icons.skip_next_rounded,
                                withAd: widget.nextEpisodeWithAd,
                              ),
                            const Spacer(),
                            if (compactVideo && canSkipOpening)
                              _OpeningSkipAfterStart(
                                key: ValueKey(widget.episodeLabel),
                                player: widget.player,
                                child: IconButton(
                                  tooltip: 'Saltar OP',
                                  onPressed: _skipOpening,
                                  icon: const Icon(Icons.fast_forward_rounded),
                                ),
                              ),
                            if (widget.actions.isNotEmpty)
                              if (compact)
                                IconButton(
                                  tooltip: 'Más opciones de reproducción',
                                  onPressed: _openActions,
                                  icon: const Icon(Icons.more_horiz_rounded),
                                )
                              else
                                IconTheme(
                                  data: const IconThemeData(
                                    color: Colors.white,
                                  ),
                                  child: Row(children: widget.actions),
                                ),
                            if (widget.onToggleFullscreen case final toggle?)
                              IconButton(
                                tooltip: widget.isFullscreen
                                    ? 'Salir de pantalla completa'
                                    : 'Pantalla completa',
                                onPressed: toggle,
                                icon: Icon(
                                  widget.isFullscreen
                                      ? Icons.fullscreen_exit_rounded
                                      : Icons.fullscreen_rounded,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openActions() async {
    _showingOptions = true;
    _showControls();
    try {
      await showGlassBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Wrap(
              alignment: WrapAlignment.center,
              runSpacing: 4,
              spacing: 8,
              children: widget.actions,
            ),
          ),
        ),
      );
    } finally {
      _showingOptions = false;
      if (mounted) _scheduleHide();
    }
  }

  Widget _episodeControl({
    required String label,
    required VoidCallback? onPressed,
    required IconData icon,
    required bool withAd,
  }) {
    if (!withAd) {
      return IconButton(tooltip: label, onPressed: onPressed, icon: Icon(icon));
    }
    return Tooltip(
      message: '$label con anuncio',
      child: SizedBox(
        width: 70,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white38,
            padding: EdgeInsets.zero,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22),
              const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Con anuncio', style: TextStyle(fontSize: 10)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpeningSkipAfterStart extends StatefulWidget {
  const _OpeningSkipAfterStart({
    required this.player,
    required this.child,
    super.key,
  });

  final Player player;
  final Widget child;

  @override
  State<_OpeningSkipAfterStart> createState() => _OpeningSkipAfterStartState();
}

class _OpeningSkipAfterStartState extends State<_OpeningSkipAfterStart> {
  static const _delay = Duration(seconds: 5);
  late final _ready = widget.player.stream.position
      .where((position) => position >= _delay)
      .take(1);

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
    stream: _ready,
    initialData: widget.player.state.position,
    builder: (context, snapshot) => (snapshot.data ?? Duration.zero) >= _delay
        ? widget.child
        : const SizedBox.shrink(),
  );
}

class _OpeningSkip extends StatelessWidget {
  const _OpeningSkip({required this.onSkip, required this.onDismiss});

  final VoidCallback onSkip;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xEB20202A),
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton.icon(
          onPressed: onSkip,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.accentOnDark,
            padding: const EdgeInsets.symmetric(horizontal: 13),
          ),
          icon: const Icon(Icons.fast_forward_rounded, size: 20),
          label: const Text('Saltar OP'),
        ),
        if (onDismiss != null)
          IconButton(
            tooltip: 'Ocultar Saltar OP',
            color: Colors.white70,
            iconSize: 18,
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    ),
  );
}

class _PlaybackTimeline extends StatefulWidget {
  const _PlaybackTimeline({
    super.key,
    required this.player,
    required this.visible,
    required this.seek,
    required this.onScrubbing,
  });

  final Player player;
  final bool visible;
  final ValueChanged<Duration>? seek;
  final ValueChanged<bool> onScrubbing;

  @override
  State<_PlaybackTimeline> createState() => _PlaybackTimelineState();
}

class _PlaybackTimelineState extends State<_PlaybackTimeline> {
  double? _target;

  String _timestamp(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (value.inHours > 0) return '${value.inHours}:$minutes:$seconds';
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    const labelStyle = TextStyle(color: Colors.white, fontSize: 12);
    return StreamBuilder<Duration>(
      stream: widget.player.stream.duration,
      initialData: widget.player.state.duration,
      builder: (context, durationSnapshot) {
        final duration = durationSnapshot.data ?? Duration.zero;
        final max = duration > Duration.zero
            ? duration.inMilliseconds.toDouble()
            : 1.0;
        return StreamBuilder<Duration>(
          stream: widget.visible ? widget.player.stream.position : null,
          initialData: widget.player.state.position,
          builder: (context, positionSnapshot) {
            final seek = widget.seek;
            final canSeek = duration > Duration.zero && seek != null;
            final position = widget.visible
                ? widget.player.state.position
                : (positionSnapshot.data ?? Duration.zero);
            final value = (_target ?? position.inMilliseconds.toDouble()).clamp(
              0.0,
              max,
            );
            final displayed = Duration(milliseconds: value.round());
            return Row(
              children: [
                Text(_timestamp(displayed), style: labelStyle),
                Expanded(
                  child: Slider(
                    value: value,
                    max: max,
                    activeColor: Theme.of(context).colorScheme.accentOnDark,
                    inactiveColor: Colors.white30,
                    semanticFormatterCallback: (value) =>
                        _timestamp(Duration(milliseconds: value.round())),
                    onChangeStart: canSeek
                        ? (_) => widget.onScrubbing(true)
                        : null,
                    onChanged: canSeek
                        ? (value) => setState(() => _target = value)
                        : null,
                    onChangeEnd: canSeek
                        ? (value) {
                            setState(() => _target = null);
                            seek(Duration(milliseconds: value.round()));
                            widget.onScrubbing(false);
                          }
                        : null,
                  ),
                ),
                Text(_timestamp(duration), style: labelStyle),
              ],
            );
          },
        );
      },
    );
  }
}

class _PlayerCenterIcon extends StatelessWidget {
  const _PlayerCenterIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: const BoxDecoration(
      color: Color(0xAA0C0C0E),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, color: Colors.white, size: 36),
  );
}

class _PlaybackStatus extends StatelessWidget {
  const _PlaybackStatus({
    super.key,
    required this.message,
    required this.hasError,
  });

  final String message;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.accentOnDark;
    final tint = hasError ? const Color(0xFFFFB4AE) : accent;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 18),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: const Color(0xF018181B),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: tint.withValues(alpha: .38)),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 26)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: hasError || reduceMotion
                    ? Icon(
                        hasError
                            ? Icons.error_outline_rounded
                            : Icons.hourglass_top_rounded,
                        size: 20,
                        color: tint,
                      )
                    : SizedBox.square(
                        dimension: 19,
                        child: CircularProgressIndicator(
                          color: accent,
                          strokeWidth: 2,
                          strokeCap: StrokeCap.round,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerNotice extends StatelessWidget {
  const _PlayerNotice({required this.icon, required this.text, this.level});

  final IconData icon;
  final String text;
  final double? level;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 300),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xE80C0C0E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: Theme.of(context).colorScheme.accentOnDark,
              size: 26,
            ),
            const SizedBox(height: 5),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            if (level case final value?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: 92,
                  child: LinearProgressIndicator(
                    value: value,
                    color: Theme.of(context).colorScheme.accentOnDark,
                    backgroundColor: Colors.white24,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
