import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:url_launcher/url_launcher.dart';

/// A first-party promotion or a directly sponsored clip. No ad network is
/// contacted and no reward or paid impression is reported to Unity.
class SponsorAd extends StatefulWidget {
  const SponsorAd({super.key, this.video});

  final Uri? video;

  static Uri? videoUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  @override
  State<SponsorAd> createState() => _SponsorAdState();
}

class _SponsorAdState extends State<SponsorAd> {
  Player? _player;
  VideoController? _controller;
  Timer? _timer;
  StreamSubscription<bool>? _completed;
  StreamSubscription<String>? _errors;
  StreamSubscription<Duration>? _progress;
  bool _closed = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    final video = widget.video;
    if (video == null) {
      _timer = Timer(const Duration(seconds: 5), _finish);
    } else {
      unawaited(_play(video));
    }
  }

  Future<void> _play(Uri uri) async {
    try {
      final player = _player = Player();
      _controller = VideoController(player);
      _timer = Timer(const Duration(seconds: 8), _finish);
      _errors = player.stream.error.listen((_) => _finish());
      _completed = player.stream.completed.listen((done) {
        if (done) _finish();
      });
      _progress = player.stream.position.listen((position) {
        if (_started || _closed || position <= Duration.zero) return;
        _started = true;
        _timer?.cancel();
        _timer = Timer(const Duration(seconds: 45), _finish);
      });
      await player.open(Media(uri.toString()));
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    }
  }

  void _finish() {
    if (_closed || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _closed = true;
    Navigator.of(context).pop(true);
  }

  Future<void> _support() async {
    try {
      await launchUrl(
        Uri.https('ko-fi.com', '/soybryam06c'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // A missing browser must not block playback.
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    unawaited(_completed?.cancel());
    unawaited(_errors?.cancel());
    unawaited(_progress?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Publicidad',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _finish,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    label: const Text('Omitir'),
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _controller != null
                  ? Video(controller: _controller!, controls: NoVideoControls)
                  : Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Image.asset('assets/art/app_logo.png', width: 80),
                            const SizedBox(height: 16),
                            const Text(
                              'Manu Anime Premium VIP',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Ve anime sin anuncios y crea tus propias salas.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white70),
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              onPressed: _support,
                              icon: const Icon(Icons.favorite_rounded),
                              label: const Text('Apoyar en Ko-fi'),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            if (widget.video == null)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(seconds: 5),
                builder: (_, value, _) =>
                    LinearProgressIndicator(value: value, color: accent),
              ),
          ],
        ),
      ),
    );
  }
}
