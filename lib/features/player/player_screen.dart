import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../data/catalog.dart';
import '../account/account_presence.dart';
import '../account/account_session.dart';
import '../account/account_screen.dart';
import '../appearance/glass_popups.dart';
import '../rooms/room_client.dart';
import '../rooms/room_dialogs.dart';
import 'episode_rewarded_ads.dart';
import 'episode_server_picker.dart';
import 'episode_video_source.dart';
import 'fullscreen_video.dart';
import 'media_source_picker.dart';
import 'playback_store.dart';
import 'player_fullscreen_mode.dart';
import 'player_picture_in_picture.dart';
import 'player_room_options.dart';
import 'server_latency.dart';

part 'player_room_controls.dart';

typedef OfflinePlayerEpisode = ({
  int number,
  String playbackKey,
  Future<String?> Function() source,
});

typedef _RoomPlaybackSnapshot = ({
  RoomPlaybackState playback,
  RoomConnectionStatus status,
  bool hostConnected,
  bool isHost,
});

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    this.title = 'Reproductor',
    this.episodeLabel,
    this.posterUrl,
    this.playbackKey,
    this.initialSource,
    this.resumeFromHistory = false,
    this.startFromBeginning = false,
    this.loadSources,
    this.onDownload,
    this.roomOptions,
    this.onRoomDownload,
    this.onRoomEnded,
    this.offlineEpisodes = const [],
  });

  final String title;
  final String? episodeLabel;
  final String? posterUrl;
  final String? playbackKey;
  final String? initialSource;
  final bool resumeFromHistory;
  final bool startFromBeginning;
  final Future<List<EpisodeVideoSource>> Function()? loadSources;
  final ValueChanged<EpisodeVideoSource?>? onDownload;
  final PlayerRoomOptions? roomOptions;
  final void Function(int episode, EpisodeVideoSource? source)? onRoomDownload;
  final VoidCallback? onRoomEnded;
  final List<OfflinePlayerEpisode> offlineEpisodes;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final _store = PlaybackStore.instance;
  Player? _player;
  VideoController? _controller;
  StreamSubscription<String>? _errorSubscription;
  StreamSubscription<bool>? _completionSubscription;
  StreamSubscription<VideoParams>? _videoSubscription;
  StreamSubscription<bool>? _pictureInPicturePlayback;
  PlayerPictureInPicture? _pictureInPicture;
  bool _androidPlaybackVisible = true;
  Timer? _checkpoint;
  AppLifecycleListener? _lifecycle;
  PlaybackRecord? _previous;
  String? _source;
  String? _error;
  String? _lookupError;
  List<EpisodeVideoSource> _sources = [];
  ServerLatency _latency = const ServerLatency();
  http.Client? _probeClient;
  EpisodeVideoSource? _activeServer;
  EpisodeVideoSource? _pendingServer;
  Completer<bool>? _startup;
  final _attemptedServers = <String>{};
  int _selection = 0;
  bool _loadingSources = false;
  bool _initializing = true;
  bool _opening = false;
  bool _autoResume = true;
  bool _autoNextEpisode = true;
  bool _checkingEpisodeAd = false;
  bool _loadingEpisodeAd = false;
  final _episodesAllowedByAds = <int>{};
  int? _completedSelection;
  late bool _startFromBeginningPending = widget.startFromBeginning;
  bool _fullscreen = false;
  bool _immersive = false;
  bool _roomPanelOpen = false;
  bool _leavingFullscreen = false;
  double _windowBrightness = .5;
  Future<void> _windowTransition = Future<void>.value();
  double _speed = 1;
  Duration? _savedPosition;
  bool _savedCompleted = false;
  bool _timelineObserved = false;

  RoomSession? _room;
  int? _roomAnimeId;
  late final VoidCallback _roomListener = _roomChanged;
  _RoomPlaybackSnapshot? _roomPlaybackSnapshot;
  Timer? _roomClock;
  RoomMedia? _loadedRoomMedia;
  RoomMedia? _failedRoomMedia;
  RoomMedia? _roomAutoplay;
  ({int episode, List<EpisodeVideoSource> sources})? _roomPrefetch;
  bool _syncingRoom = false;
  bool _roomSyncPending = false;
  bool _changingEpisode = false;
  bool _openingDismissed = false;
  bool _confirmingRoomExit = false;
  int? _roomRevision;
  DateTime? _lastRoomCommand;
  String? _roomNotice;
  late int? _episodeNumber =
      widget.roomOptions?.episode ??
      widget.offlineEpisodes
          .where((episode) => episode.playbackKey == widget.playbackKey)
          .firstOrNull
          ?.number;

  PlayerRoomOptions? get _roomOptions => widget.roomOptions;
  String get _key {
    final number = _episodeNumber;
    final options = _roomOptions;
    if (number != null) {
      if (options != null) return 'anime:${options.animeId}:$number';
      if (_offlineEpisode(number) case final offline?) {
        return offline.playbackKey;
      }
    }
    return widget.playbackKey ?? 'manual';
  }

  String? get _episodeLabel {
    final number = _episodeNumber;
    return number == null ||
            number == _roomOptions?.episode ||
            _key == widget.playbackKey
        ? widget.episodeLabel
        : 'Episodio $number';
  }

  OfflinePlayerEpisode? _offlineEpisode(int number) => widget.offlineEpisodes
      .where((entry) => entry.number == number)
      .firstOrNull;

  bool get _canChangeEpisode =>
      _fullscreen &&
      _canChangeRoomEpisode &&
      !_changingEpisode &&
      !_checkingEpisodeAd &&
      !_opening &&
      _pendingServer == null &&
      _roomNotice == null;

  bool get _canChangeRoomEpisode {
    final room = _room;
    return room == null || (room.isHost && room.connected);
  }

  bool get _hasEpisodeNavigation =>
      _episodeNumber != null &&
      (_roomOptions?.movie == false || widget.offlineEpisodes.isNotEmpty);

  int? _adjacentEpisode(int direction) {
    final current = _episodeNumber;
    if (current == null || !_hasEpisodeNavigation) return null;
    if (_roomOptions != null) {
      final target = current + direction;
      return target > 0 ? target : null;
    }
    final downloads = widget.offlineEpisodes;
    final index = downloads.indexWhere((episode) => episode.number == current);
    final target = index + direction;
    return index >= 0 && target >= 0 && target < downloads.length
        ? downloads[target].number
        : null;
  }

  VoidCallback? _episodeButton(int direction) {
    final target = _adjacentEpisode(direction);
    final choseAd = _needsEpisodeAd(target);
    return !_canChangeEpisode || target == null
        ? null
        : () => unawaited(_switchEpisode(target, choseAd: choseAd));
  }

  ValueChanged<EpisodeVideoSource?>? get _onDownload {
    final number = _episodeNumber;
    final download = widget.onRoomDownload;
    return download != null && number != null
        ? (source) => download(number, source)
        : widget.onDownload;
  }

  @override
  void initState() {
    super.initState();
    if (PlayerPictureInPicture.usesAndroidLifecycle) {
      _pictureInPicture = PlayerPictureInPicture(_androidVisibilityChanged);
    }
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(_saveProgress()),
      onPause: () => unawaited(_saveProgress()),
    );
    if (_roomOptions?.session case final session?) _attachRoom(session);
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      _previous = await _store.read(
        _key,
        legacyAnimeId: _roomOptions?.legacyAnimeId,
      );
      final (resume, next) = await (
        _store.autoResumeEnabled(),
        _store.autoNextEpisodeEnabled(),
      ).wait;
      _autoResume = resume;
      _autoNextEpisode = next;
    } catch (_) {
      // Opening new media is still possible if preferences cannot be read.
    }
    if (!mounted) return;
    setState(() => _initializing = false);
    if (_room != null) {
      unawaited(_syncRoom());
      return;
    }
    final initial = widget.initialSource?.trim();
    if (widget.loadSources != null) {
      unawaited(
        _findSources(
          restoreSavedServer:
              widget.resumeFromHistory &&
              !widget.startFromBeginning &&
              (initial == null || initial.isEmpty),
        ),
      );
    }
    if (initial != null && initial.isNotEmpty) {
      await _openManual(initial, catalogEpisode: true);
    }
  }

  Future<void> _findSources({bool restoreSavedServer = false}) async {
    final episode = _episodeNumber;
    final options = _roomOptions;
    final load =
        options != null && episode != null && episode != options.episode
        ? () => options.loadSources(episode)
        : widget.loadSources;
    if (load == null || _loadingSources) return;
    final selectionBeforeLookup = _selection;
    _probeClient?.close();
    _probeClient = null;
    setState(() {
      _loadingSources = true;
      _lookupError = null;
      _latency = const ServerLatency();
    });
    try {
      final found = await load().timeout(const Duration(seconds: 30));
      if (!mounted || episode != _episodeNumber) return;
      setState(() {
        _sources = _nativeSources(found);
      });
      if (_sources.isNotEmpty) unawaited(_measureSources(_sources));
    } catch (error) {
      if (!mounted || episode != _episodeNumber) return;
      setState(() {
        _lookupError = switch (error) {
          CatalogException(:final message) => message,
          _ => 'No se pudo consultar el catálogo de fuentes.',
        };
      });
    } finally {
      if (mounted && episode == _episodeNumber) {
        setState(() => _loadingSources = false);
      }
    }
    final savedServer = restoreSavedServer ? _previous?.serverId : null;
    if (mounted &&
        _lookupError == null &&
        _selection == selectionBeforeLookup &&
        savedServer != null) {
      final source = _sources
          .where((item) => item.id == savedServer)
          .firstOrNull;
      if (source != null) await _chooseServer(source);
    }
  }

  List<EpisodeVideoSource> _nativeSources(List<EpisodeVideoSource> found) {
    final ids = <String>{};
    return [
      for (final source in found)
        if (parseVideoUrl(source.url) case final uri?
            when (source.resolve != null || isAdvertisedVideoFile(uri)) &&
                ids.add(source.id))
          source,
    ];
  }

  Future<void> _measureSources(List<EpisodeVideoSource> sources) async {
    final client = http.Client();
    setState(() => _probeClient = client);
    try {
      final latency = await measureServerLatency(client, sources);
      if (mounted && identical(_probeClient, client)) {
        setState(() => _latency = latency);
      }
    } finally {
      client.close();
      if (mounted && identical(_probeClient, client)) {
        setState(() => _probeClient = null);
      }
    }
  }

  Future<void> _chooseServer(
    EpisodeVideoSource source, {
    bool choseAd = false,
  }) async {
    if (_opening || _leavingFullscreen || _fullscreen || _checkingEpisodeAd) {
      return;
    }
    final selection = ++_selection;
    if (!await _allowEpisodePlayback(_episodeNumber, choseAd: choseAd) ||
        !mounted ||
        selection != _selection) {
      return;
    }
    await _startPlayback();
    if (mounted && _fullscreen && selection == _selection) {
      await _playServer(source);
    }
  }

  bool _canOfferEpisodeAd(int? episode) =>
      EpisodeRewardedAds.enabled &&
      _roomOptions != null &&
      episode != null &&
      _room == null &&
      !_episodesAllowedByAds.contains(episode);

  bool _needsEpisodeAd(int? episode) {
    if (!_canOfferEpisodeAd(episode)) return false;
    final account = AccountSession.instance;
    return account.isGuest || account.profile?.tier == AccountTier.standard;
  }

  Future<bool> _allowEpisodePlayback(
    int? episode, {
    required bool choseAd,
  }) async {
    if (episode == null || !_canOfferEpisodeAd(episode)) return true;
    if (_checkingEpisodeAd) return false;
    _checkingEpisodeAd = true;
    final selection = _selection;
    bool stillCurrent() =>
        mounted &&
        _selection == selection &&
        _room == null &&
        ModalRoute.of(context)?.isCurrent == true;

    final account = AccountSession.instance;
    final player = _player;
    var resumeOnCancel = false;
    var allowed = false;
    try {
      await account.restore();
      if (!stillCurrent()) return false;
      if (!_needsEpisodeAd(episode)) return true;
      if (!choseAd) return false;

      if (player != null && player.state.playing && !player.state.completed) {
        await player.pause();
        resumeOnCancel = true;
      }
      if (!mounted || !stillCurrent()) return false;
      setState(() => _loadingEpisodeAd = true);
      allowed = await EpisodeRewardedAds.present(context);
      if (!stillCurrent()) return false;
      if (allowed) _episodesAllowedByAds.add(episode);
      return allowed;
    } finally {
      _checkingEpisodeAd = false;
      if (mounted && _loadingEpisodeAd) {
        setState(() => _loadingEpisodeAd = false);
      }
      if (!allowed &&
          resumeOnCancel &&
          _androidPlaybackVisible &&
          stillCurrent()) {
        await player?.play();
      }
    }
  }

  Future<void> _startPlayback() {
    if (_fullscreen) return _windowTransition;
    if (_player == null) _createPlayer();
    final immersive = _usesMobilePlayer && _room == null;
    setState(() {
      _fullscreen = true;
      _immersive = immersive;
      _error = null;
    });
    return immersive ? _changeWindowMode(true) : _windowTransition;
  }

  Future<void> _setImmersive(bool immersive) async {
    if (!_fullscreen || _leavingFullscreen || _immersive == immersive) return;
    setState(() => _immersive = immersive);
    await _changeWindowMode(immersive);
  }

  Future<void> _toggleImmersive() => _setImmersive(!_immersive);

  bool get _usesDesktopPlayer => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };

  bool get _usesMobilePlayer =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool _showChatBelow(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return !_usesDesktopPlayer && _room != null && size.shortestSide < 600;
  }

  Future<void> _changeWindowMode(bool fullscreen) {
    return _windowTransition = _windowTransition.then((_) async {
      try {
        if (fullscreen) {
          await PlayerFullscreenMode.enter();
          if (PlayerFullscreenMode.supportsWindowBrightness) {
            final brightness = await PlayerFullscreenMode.currentBrightness();
            if (mounted && _immersive) {
              setState(() => _windowBrightness = brightness);
            }
          }
        } else {
          await PlayerFullscreenMode.exit();
        }
      } catch (_) {
        // The video still fills the Flutter view if native mode is unavailable.
      }
    });
  }

  Future<void> _leaveFullscreen() async {
    if ((!_fullscreen && _room == null) || _leavingFullscreen) return;
    if (!await _confirmExitRoom() ||
        !mounted ||
        (!_fullscreen && _room == null) ||
        _leavingFullscreen) {
      return;
    }
    await _stopPlayback(returnHome: _usesMobilePlayer && _room != null);
  }

  Future<void> _stopPlayback({bool returnHome = false, String? message}) async {
    if (!mounted || _leavingFullscreen) return;
    ++_selection;
    if (_loadingEpisodeAd) unawaited(EpisodeRewardedAds.cancel());
    _finishStartup(false);
    final wasImmersive = _immersive;
    setState(() {
      _fullscreen = false;
      _immersive = false;
      _leavingFullscreen = true;
      _pendingServer = null;
    });
    _updatePictureInPicture();
    final exit = wasImmersive ? _changeWindowMode(false) : Future<void>.value();
    try {
      await Future.wait([
        _detachRoom(),
        if (_player case final player?)
          player.pause().timeout(const Duration(seconds: 2)),
      ]);
      await _saveProgress();
    } catch (_) {
      // Returning to the picker is available even if a source stopped responding.
    } finally {
      await exit;
      if (mounted) {
        setState(() => _leavingFullscreen = false);
        if (returnHome) {
          final messenger = ScaffoldMessenger.maybeOf(context);
          if (widget.onRoomEnded case final goHome?) {
            goHome();
          } else {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
          if (message != null && message.isNotEmpty) {
            messenger?.showSnackBar(SnackBar(content: Text(message)));
          }
        }
      }
    }
  }

  Future<void> _playServer(
    EpisodeVideoSource first, {
    bool resetAttempts = true,
    bool startPaused = false,
  }) async {
    if (_opening || _initializing || !_fullscreen) return;

    final selection = ++_selection;
    _finishStartup(false);
    if (resetAttempts) _attemptedServers.clear();
    final initialPlayback = _source;
    final resume =
        widget.resumeFromHistory || _autoResume || _activeServer != null;
    EpisodeVideoSource? candidate = first;
    while (mounted && candidate != null) {
      final server = candidate;
      _attemptedServers.add(server.id);
      setState(() => _pendingServer = server);
      ResolvedEpisodeVideo? video;
      try {
        final resolve = server.resolve;
        video = resolve == null
            ? ResolvedEpisodeVideo(url: server.url)
            : await resolve().timeout(const Duration(seconds: 15));
      } catch (_) {
        // Try the next source in the selected language.
      }
      if (!mounted || selection != _selection) return;
      if (video != null && isRemoteVideo(video.url)) {
        final opened = await _open(
          video.url,
          server: server,
          selection: selection,
          headers: {...server.headers, ...video.headers},
          resume: resume,
          startPaused: startPaused,
        );
        if (!mounted || selection != _selection) return;
        if (opened) {
          setState(() => _pendingServer = null);
          return;
        }
      }
      candidate = _nextServer(first.language);
    }
    if (!mounted || selection != _selection) return;
    const message =
        'Las fuentes de este idioma no iniciaron la reproducción. '
        'Vuelve al selector para buscar servidores otra vez.';
    if (initialPlayback != null &&
        initialPlayback == _source &&
        _player?.state.playing == true) {
      setState(() => _pendingServer = null);
      _showMessage(message);
      return;
    }
    setState(() {
      _pendingServer = null;
      _error = message;
    });
  }

  EpisodeVideoSource? _nextServer(String? language) {
    final group = ServerLanguage.from(language);
    final remaining = _sources.where((source) {
      if (_attemptedServers.contains(source.id)) {
        return false;
      }
      if (group == ServerLanguage.other) return source.language == language;
      return ServerLanguage.from(source.language) == group;
    }).toList();
    remaining.sort((left, right) {
      final times = _latency.milliseconds;
      final response = (times[left.id] ?? 1 << 30).compareTo(
        times[right.id] ?? 1 << 30,
      );
      return response != 0
          ? response
          : _sources.indexOf(left).compareTo(_sources.indexOf(right));
    });
    return remaining.firstOrNull;
  }

  Future<void> _openManual(
    String source, {
    bool catalogEpisode = false,
    bool choseAd = false,
  }) async {
    if (_opening || _initializing || _leavingFullscreen || _checkingEpisodeAd) {
      return;
    }
    final selection = ++_selection;
    if (catalogEpisode &&
        isRemoteVideo(source) &&
        (!await _allowEpisodePlayback(_episodeNumber, choseAd: choseAd) ||
            !mounted ||
            selection != _selection)) {
      return;
    }
    _finishStartup(false);
    setState(() => _pendingServer = null);
    await _startPlayback();
    if (mounted && _fullscreen && selection == _selection) {
      await _open(
        source,
        resume: widget.resumeFromHistory || _autoResume,
        selection: selection,
      );
    }
  }

  void _setEpisode(int episode, List<EpisodeVideoSource> sources) {
    _probeClient?.close();
    _probeClient = null;
    if (_episodeNumber != episode) _openingDismissed = false;
    _episodeNumber = episode;
    _sources = sources;
    _loadingSources = false;
    _latency = const ServerLatency();
    _lookupError = null;
    _previous = null;
    _source = null;
    _activeServer = null;
  }

  Future<void> _switchEpisode(
    int chosen, {
    bool automatic = false,
    bool choseAd = false,
  }) async {
    if (!_canChangeEpisode || chosen < 1 || chosen == _episodeNumber) return;
    final room = _room;
    final options = _roomOptions;
    final offline = _offlineEpisode(chosen);
    if ((options == null || options.movie) && offline == null) return;

    final selection = _selection;
    final initialMedia = room?.state.media;
    final lastRoomCommand = _lastRoomCommand;
    final currentServer = _activeServer;
    bool stillCurrent() =>
        mounted &&
        _fullscreen &&
        _selection == selection &&
        _room == room &&
        room?.state.media == initialMedia &&
        _canChangeRoomEpisode &&
        (!automatic ||
            (room == null
                ? _player?.state.completed == true
                : _lastRoomCommand == lastRoomCommand));

    setState(() => _changingEpisode = true);
    try {
      if (offline != null) {
        final source = await offline.source();
        if (!stillCurrent()) return;
        if (source == null) {
          _showMessage('El archivo ya no está disponible en este dispositivo.');
          return;
        }
        await _saveProgress();
        if (!stillCurrent()) return;
        setState(() => _setEpisode(chosen, []));
        await _openManual(source);
        return;
      }

      if (!await options!
          .hasEpisode(chosen)
          .timeout(const Duration(seconds: 20))) {
        if (!automatic && stillCurrent()) {
          _showMessage('Ese episodio todavía no está disponible.');
        }
        return;
      }
      if (!stillCurrent()) return;
      final sources = _nativeSources(
        await options.loadSources(chosen).timeout(const Duration(seconds: 30)),
      );
      if (!stillCurrent()) return;

      if (room != null && initialMedia != null) {
        _publishEpisodeChange(room, initialMedia, chosen, sources);
        return;
      }
      final next = preferredEpisodeSource(sources, currentServer);
      if (next == null) {
        _showMessage('No se encontraron servidores para ese episodio.');
        return;
      }
      if (!automatic &&
          !await _allowEpisodePlayback(chosen, choseAd: choseAd)) {
        return;
      }
      if (!stillCurrent()) return;
      await _saveProgress();
      if (!stillCurrent()) return;
      setState(() => _setEpisode(chosen, sources));
      unawaited(_measureSources(sources));
      await _playServer(next);
    } catch (_) {
      if (stillCurrent()) _showMessage('No se pudo abrir ese episodio.');
    } finally {
      if (mounted) setState(() => _changingEpisode = false);
    }
  }

  void _finishStartup(bool success) {
    final startup = _startup;
    _startup = null;
    if (startup != null && !startup.isCompleted) startup.complete(success);
  }

  void _onPlaybackError(Player player) {
    if (!mounted || !_fullscreen || _source == null || player.state.completed) {
      return;
    }
    if (_startup != null) {
      _finishStartup(false);
      return;
    }
    if (_opening ||
        _pendingServer != null ||
        _error != null ||
        (player.state.playing && !player.state.buffering)) {
      return;
    }
    if (_room case final room?) {
      _loadedRoomMedia = null;
      _failedRoomMedia = room.state.media;
      if (room.isHost && room.connected) {
        room.publishPlayback(
          media: room.state.media,
          position: player.state.position,
          playing: false,
        );
      }
      setState(() => _error = 'La fuente se interrumpió. Puedes reintentar.');
      return;
    }
    final server = _activeServer;
    final alternative = server == null ? null : _nextServer(server.language);
    if (alternative != null) {
      unawaited(_playServer(alternative, resetAttempts: false));
    } else {
      setState(
        () => _error = server == null
            ? _sourceError(_source!)
            : 'El servidor dejó de responder. Prueba otra fuente.',
      );
    }
  }

  void _retryCurrent() {
    if (_room != null) {
      _failedRoomMedia = null;
      _loadedRoomMedia = null;
      unawaited(_syncRoom());
      return;
    }
    final server = _activeServer;
    if (server != null) {
      unawaited(_playServer(server));
    } else if (_source case final source?) {
      unawaited(_openManual(source));
    }
  }

  void _createPlayer() {
    final player = Player();
    _player = player;
    _controller = VideoController(player);
    _errorSubscription = player.stream.error.listen(
      (_) => _onPlaybackError(player),
    );
    _videoSubscription = player.stream.videoParams.listen((video) {
      if ((video.w ?? 0) > 0 && (video.h ?? 0) > 0) _finishStartup(true);
      _updatePictureInPicture();
    });
    if (_pictureInPicture != null) {
      _pictureInPicturePlayback = player.stream.playing.distinct().listen((
        playing,
      ) {
        _updatePictureInPicture();
        if (playing && !_androidPlaybackVisible) unawaited(_pauseHiddenVideo());
      });
    }
    _completionSubscription = player.stream.completed.distinct().listen((
      completed,
    ) {
      _updatePictureInPicture();
      if (completed) _onPlaybackCompleted(player);
    });
    _checkpoint = Timer.periodic(
      const Duration(seconds: 6),
      (_) => unawaited(_saveProgress()),
    );
  }

  void _updatePictureInPicture() {
    final pictureInPicture = _pictureInPicture;
    final state = _player?.state;
    if (pictureInPicture == null || state == null) return;
    final video = state.videoParams;
    final width = video.dw ?? video.w ?? 0;
    final height = video.dh ?? video.h ?? 0;
    final rotated = video.rotate == 90 || video.rotate == 270;
    final eligible =
        _androidPlaybackVisible &&
        _fullscreen &&
        !_opening &&
        _error == null &&
        state.playing &&
        (_room?.state.playing ?? true) &&
        !state.completed &&
        width > 0 &&
        height > 0;
    pictureInPicture.update(
      _controller,
      eligible ? (rotated ? height / width : width / height) : null,
    );
  }

  void _androidVisibilityChanged(bool visible) {
    if (!mounted || _androidPlaybackVisible == visible) return;
    _androidPlaybackVisible = visible;
    _updatePictureInPicture();
    if (visible) {
      if (_room != null) unawaited(_syncRoom());
    } else {
      unawaited(_pauseHiddenVideo());
    }
  }

  Future<void> _pauseHiddenVideo() async {
    final player = _player;
    if (_androidPlaybackVisible || player == null || !player.state.playing) {
      return;
    }
    try {
      await player.pause();
      if (mounted && !_androidPlaybackVisible && _player == player) {
        if (_room?.state.playing == true) _publishRoom(playing: false);
        await _saveProgress();
      }
    } catch (_) {
      // The player can be disposed as the app stops.
    }
  }

  void _onPlaybackCompleted(Player player) {
    if (!mounted ||
        !_fullscreen ||
        _source == null ||
        _opening ||
        _startup != null ||
        _error != null ||
        !player.state.completed ||
        player.state.duration <= Duration.zero) {
      return;
    }
    unawaited(_saveProgress());
    _finishRoomEpisode(player.state.duration);
    if (!_autoNextEpisode ||
        !_canChangeEpisode ||
        !_canControlRoomPlayback ||
        _completedSelection == _selection) {
      return;
    }
    final next = _adjacentEpisode(1);
    final current = _episodeNumber;
    if (next == null || current == null || next != current + 1) return;

    _completedSelection = _selection;
    unawaited(_switchEpisode(next, automatic: true));
  }

  String _sourceError(String source) => isRemoteVideo(source)
      ? 'No se pudo cargar el video. Comprueba que el enlace sea directo y siga disponible.'
      : 'No se pudo abrir el archivo. Comprueba que siga disponible.';

  Future<bool> _open(
    String source, {
    bool? resume,
    EpisodeVideoSource? server,
    required int selection,
    Map<String, String>? headers,
    bool startPaused = false,
  }) async {
    if (_opening || _initializing) return false;
    await _saveProgress();
    if (!mounted || _opening || selection != _selection) {
      return false;
    }
    final previous = _previous;
    // MediaKit on Android needs a decoded frame to attach its video surface.
    // Open muted, then pause before applying the authoritative room state.
    final primeAndroidRoom =
        startPaused && defaultTargetPlatform == TargetPlatform.android;
    final start = primeAndroidRoom
        ? _room?.estimatedPosition() ?? Duration.zero
        : !startPaused &&
              !_startFromBeginningPending &&
              (resume ?? _autoResume) &&
              previous != null &&
              !previous.completed &&
              (server != null || previous.source == source)
        ? previous.position
        : Duration.zero;
    final startup = server == null ? null : Completer<bool>();
    setState(() {
      _opening = true;
      _source = source;
      _activeServer = server;
      _error = null;
      _savedPosition = null;
      _savedCompleted = false;
      _timelineObserved = false;
    });
    _updatePictureInPicture();
    Player? mutedPlayer;
    double? previousVolume;
    try {
      if (_player case final player?) {
        await player.stop();
      } else {
        _createPlayer();
      }
      if (!mounted || !_fullscreen || selection != _selection) return false;
      final player = _player!;
      if (primeAndroidRoom) {
        previousVolume = player.state.volume;
        mutedPlayer = player;
        await player.setVolume(0);
      }
      if (!mounted || !_fullscreen || selection != _selection) return false;
      _startup = startup;
      await player.open(
        Media(source, start: start, httpHeaders: headers),
        play: !startPaused || primeAndroidRoom,
      );
      if (!mounted) return false;
      if (!_fullscreen || selection != _selection) {
        await player.pause();
        return false;
      }
      await player.setRate(_speed);
      final opened =
          startup == null ||
          await startup.future.timeout(
            const Duration(seconds: 16),
            onTimeout: () => false,
          );
      if (startup != null && identical(_startup, startup)) {
        _finishStartup(opened);
      }
      if (!mounted || !_fullscreen || selection != _selection) return false;
      if (opened) {
        if (primeAndroidRoom) {
          await _warmAndroidRoomFrame(
            player,
            () => mounted && _fullscreen && selection == _selection,
            target: start,
          );
          if (!mounted || !_fullscreen || selection != _selection) {
            return false;
          }
          await player.pause();
        }
        if (_startFromBeginningPending) {
          _startFromBeginningPending = false;
          if (identical(previous, _previous)) _previous = null;
        }
      } else {
        try {
          await player.stop();
        } catch (_) {
          // The next server can still be attempted after a failed stop.
        }
      }
      return opened;
    } catch (_) {
      _finishStartup(false);
      if (mounted && server == null) {
        setState(() => _error = _sourceError(source));
      }
      return false;
    } finally {
      if (mutedPlayer != null &&
          previousVolume != null &&
          _player == mutedPlayer) {
        try {
          await mutedPlayer.setVolume(previousVolume);
        } catch (_) {
          // The player may have been disposed while opening the source.
        }
      }
      if (mounted) {
        setState(() => _opening = false);
        _updatePictureInPicture();
      }
    }
  }

  Future<void> _warmAndroidRoomFrame(
    Player player,
    bool Function() stillCurrent, {
    required Duration target,
  }) async {
    final controller = _controller;
    if (controller == null) return;
    final timeout = Stopwatch()..start();
    Duration? firstOutputPosition;
    // Give the registered texture time to receive frames after decoder setup
    // or a seek. A slow texture must not invalidate a source that opened.
    while (stillCurrent() && timeout.elapsed < const Duration(seconds: 3)) {
      final state = player.state;
      final position = state.position;
      if (controller.id.value != null &&
          !state.buffering &&
          (position - target).abs() < const Duration(seconds: 1)) {
        firstOutputPosition ??= position;
        if (position - firstOutputPosition >=
            const Duration(milliseconds: 140)) {
          final native = player.platform;
          if (native is! NativePlayer ||
              await native.getProperty('seeking') != 'yes') {
            return;
          }
        }
      } else {
        firstOutputPosition = null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  Future<void> _saveProgress() async {
    final player = _player;
    final source = _source;
    if (player == null ||
        source == null ||
        _opening ||
        _startup != null ||
        _error != null) {
      return;
    }
    final completed = player.state.completed;
    final duration = player.state.duration;
    final position = completed && duration > Duration.zero
        ? duration
        : player.state.position;
    if (duration <= Duration.zero) return;
    if (position > Duration.zero) _timelineObserved = true;
    if (!_timelineObserved ||
        (position == _savedPosition && completed == _savedCompleted)) {
      return;
    }
    final record = PlaybackRecord(
      key: _key,
      title: widget.title,
      episodeLabel: _episodeLabel,
      posterUrl: widget.posterUrl,
      source: _activeServer?.url ?? source,
      serverId: _activeServer?.id,
      position: position,
      duration: duration,
      updatedAt: DateTime.now(),
      completed: completed,
    );
    _savedPosition = position;
    _savedCompleted = completed;
    _previous = record;
    try {
      await _store.save(record);
    } catch (_) {
      if (_savedPosition == position && _source == source) {
        _savedPosition = null;
      }
    }
  }

  Future<void> _pickFile() async {
    try {
      final file = await openFile(acceptedTypeGroups: [videoTypes]);
      if (mounted && file != null) await _openManual(file.path);
    } catch (_) {
      if (mounted) _showMessage('No se pudo seleccionar el archivo.');
    }
  }

  Future<void> _pickUrl() async {
    final url = await showVideoUrlDialog(context);
    if (mounted && url != null) await _openManual(url.toString());
  }

  Future<void> _pickSubtitles() async {
    try {
      final file = await openFile(acceptedTypeGroups: [subtitleTypes]);
      if (!mounted || file == null) return;
      final uri = Uri.tryParse(file.path);
      final source = uri?.scheme == 'content'
          ? uri.toString()
          : Uri.file(file.path).toString();
      await _player?.setSubtitleTrack(
        SubtitleTrack.uri(source, title: file.name),
      );
    } catch (_) {
      if (mounted) _showMessage('No se pudieron cargar los subtítulos.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    if (_loadingEpisodeAd) unawaited(EpisodeRewardedAds.cancel());
    _roomClock?.cancel();
    final room = _room;
    if (room != null) {
      room.removeListener(_roomListener);
      AccountPresence.instance.forgetRoom(room);
      _room = null;
      unawaited(_closeRoom(room));
    }
    _checkpoint?.cancel();
    _lifecycle?.dispose();
    _pictureInPicture?.dispose();
    _pictureInPicture = null;
    _probeClient?.close();
    _probeClient = null;
    if (_immersive) unawaited(_changeWindowMode(false));
    unawaited(_saveProgress());
    _finishStartup(false);
    unawaited(_errorSubscription?.cancel());
    unawaited(_completionSubscription?.cancel());
    unawaited(_videoSubscription?.cancel());
    unawaited(_pictureInPicturePlayback?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EpisodeRewardedAds.enabled
      ? ListenableBuilder(
          listenable: AccountSession.instance,
          builder: (context, _) => _buildScreen(context),
        )
      : _buildScreen(context);

  Widget _buildScreen(BuildContext context) {
    final player = _player;
    final controller = _controller;
    final previous = _previous;
    final canResumeFile = previous != null && previous.serverId == null;
    final playWithAd = _needsEpisodeAd(_episodeNumber);
    final resumeWithAd =
        canResumeFile && playWithAd && isRemoteVideo(previous.source);
    return PopScope<void>(
      canPop: !_fullscreen && !(_usesMobilePlayer && _room != null),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_saveProgress());
        } else if (_fullscreen || _room != null) {
          unawaited(_exitPlayerView());
        }
      },
      child: _fullscreen && player != null && controller != null
          ? _immersive
                ? Scaffold(
                    backgroundColor: Colors.black,
                    body: _videoSurface(
                      context,
                      player,
                      controller,
                      showHeader: true,
                    ),
                  )
                : _inlinePlayer(context, player, controller)
          : Scaffold(
              appBar: AppBar(
                leading: _usesMobilePlayer && _room != null
                    ? BackButton(onPressed: _leaveFullscreen)
                    : null,
                title: Text(
                  widget.loadSources == null ? 'Reproductor' : 'Servidores',
                ),
                actions: [
                  if (_room != null && !_usesMobilePlayer)
                    IconButton(
                      tooltip: 'Sala y chat',
                      icon: const Icon(Icons.groups_outlined),
                      onPressed: _openRoomPanel,
                    ),
                  if (!_loadingEpisodeAd &&
                      (!_usesMobilePlayer || _room == null))
                    if (_onDownload case final download?)
                      IconButton(
                        tooltip: 'Descargar episodio',
                        onPressed: () => download(null),
                        icon: const Icon(Icons.download_for_offline_outlined),
                      ),
                  if (canResumeFile && !resumeWithAd)
                    IconButton(
                      tooltip: 'Reanudar video anterior',
                      onPressed: _initializing || _opening || _loadingEpisodeAd
                          ? null
                          : () => _openManual(
                              previous.source,
                              catalogEpisode: true,
                            ),
                      icon: const Icon(Icons.history_rounded),
                    ),
                ],
              ),
              body: _room != null
                  ? _roomWaiting()
                  : widget.loadSources == null
                  ? _manualSetup(context)
                  : EpisodeServerPicker(
                      title: widget.title,
                      episodeLabel: _episodeLabel,
                      posterUrl: widget.posterUrl,
                      sources: _sources,
                      latencyMs: _latency.milliseconds,
                      unresponsiveIds: _latency.unresponsiveIds,
                      measuringLatency: _probeClient != null,
                      loading: _initializing || _loadingSources,
                      playWithAd: playWithAd,
                      loadingAd: _loadingEpisodeAd,
                      onResumeWithAd: resumeWithAd
                          ? () => _openManual(
                              previous.source,
                              catalogEpisode: true,
                              choseAd: true,
                            )
                          : null,
                      error: _lookupError,
                      selectedSourceId: _activeServer?.id ?? previous?.serverId,
                      onSelect: (source) =>
                          _chooseServer(source, choseAd: playWithAd),
                      onRetry: _findSources,
                      onOpenFile: _pickFile,
                      onOpenLink: _pickUrl,
                    ),
            ),
    );
  }

  Future<void> _exitPlayerView() =>
      _immersive && !(_usesMobilePlayer && _room != null)
      ? _setImmersive(false)
      : _leaveFullscreen();

  Widget _videoSurface(
    BuildContext context,
    Player player,
    VideoController controller, {
    required bool showHeader,
  }) {
    return FullscreenVideo(
      player: player,
      controller: controller,
      title: widget.title,
      episodeLabel: _playingLabel,
      onExit: _exitPlayerView,
      backLabel: _usesMobilePlayer && _room != null
          ? 'Salir de la sala'
          : 'Volver al video',
      showHeader: showHeader,
      initialBrightness: _windowBrightness,
      onBrightnessChanged: PlayerFullscreenMode.supportsWindowBrightness
          ? PlayerFullscreenMode.setBrightness
          : null,
      statusMessage: _playbackStatus,
      hasError: _error != null,
      actions: _playbackActions,
      canControlPlayback: _canControlRoomPlayback && !_loadingEpisodeAd,
      onTogglePlayback: _room == null ? null : _toggleRoomPlayback,
      onSeek: _room == null ? null : _seekTogether,
      showEpisodeNavigation: _hasEpisodeNavigation,
      onPreviousEpisode: _episodeButton(-1),
      onNextEpisode: _episodeButton(1),
      previousEpisodeWithAd: _needsEpisodeAd(_adjacentEpisode(-1)),
      nextEpisodeWithAd: _needsEpisodeAd(_adjacentEpisode(1)),
      showOpeningSkip:
          !_openingDismissed &&
          _episodeLabel != null &&
          _episodeLabel != 'Película' &&
          _roomOptions?.movie != true,
      onOpeningDismissed: () => setState(() => _openingDismissed = true),
      isFullscreen: _immersive,
      onToggleFullscreen: _toggleImmersive,
      room: _room,
      showRoomMessages: !_roomPanelOpen && (_usesDesktopPlayer || _immersive),
    );
  }

  Widget _inlinePlayer(
    BuildContext context,
    Player player,
    VideoController controller,
  ) {
    if (_usesDesktopPlayer) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: _videoSurface(context, player, controller, showHeader: true),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: _room == null ? 'Volver a servidores' : 'Salir de la sala',
          onPressed: _leaveFullscreen,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final inlineChat = _showChatBelow(context);
          final video = _videoSurface(
            context,
            player,
            controller,
            showHeader: false,
          );
          if (!inlineChat) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: AspectRatio(aspectRatio: 16 / 9, child: video),
              ),
            );
          }

          final panel = RoomChatPanel(
            session: _room!,
            onLeave: _leaveRoomFromPanel,
            onChangeEpisode: _roomOptions != null && !_roomOptions!.movie
                ? () => unawaited(_changeRoomEpisode())
                : null,
          );
          final sideBySide =
              MediaQuery.orientationOf(context) == Orientation.landscape &&
              constraints.maxHeight < 480;
          return Flex(
            direction: sideBySide ? Axis.horizontal : Axis.vertical,
            children: [
              Flexible(
                flex: sideBySide ? 5 : 1,
                fit: sideBySide ? FlexFit.tight : FlexFit.loose,
                child: Center(
                  heightFactor: sideBySide ? null : 1,
                  child: AspectRatio(aspectRatio: 16 / 9, child: video),
                ),
              ),
              Expanded(flex: sideBySide ? 4 : 2, child: panel),
            ],
          );
        },
      ),
    );
  }

  String? get _playingLabel {
    final parts = [?_episodeLabel, ?(_pendingServer ?? _activeServer)?.server];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  String? get _playbackStatus {
    if (_loadingEpisodeAd) return 'Preparando anuncio…';
    if (_error != null) return _error;
    if (_pendingServer case final server?) {
      return 'Conectando con ${server.server}…';
    }
    if (_roomNotice != null) return _roomNotice;
    if (_changingEpisode) return 'Buscando episodio…';
    if (_room case final room?) {
      if (room.status == RoomConnectionStatus.ended) {
        return room.errorMessage ?? 'La sala se cerró.';
      }
      if (!room.connected) return 'Reconectando con la sala…';
      if (!room.hostConnected) return 'Esperando al anfitrión…';
    }
    return _opening || _source == null ? 'Preparando el video…' : null;
  }

  Widget _roomWaiting() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error == null && _room?.status != RoomConnectionStatus.ended)
            const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(
            _playbackStatus ?? 'Preparando la sala…',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            icon: const Icon(Icons.groups_outlined),
            label: const Text('Sala y chat'),
            onPressed: _openRoomPanel,
          ),
        ],
      ),
    ),
  );

  List<Widget> get _playbackActions => [
    if (_room != null ||
        (_roomOptions != null &&
            _activeServer != null &&
            _pendingServer == null &&
            _error == null))
      IconButton(
        tooltip: _room == null ? 'Crear sala Premium' : 'Sala y chat',
        onPressed: _opening || _changingEpisode ? null : _openRoomPanel,
        icon: Icon(Icons.groups_outlined),
      ),
    if (_error != null)
      IconButton(
        tooltip: 'Reintentar reproducción',
        onPressed: _retryCurrent,
        icon: const Icon(Icons.refresh_rounded),
      ),
    if (_source != null && _error == null)
      IconButton(
        tooltip: 'Cargar subtítulos',
        onPressed: _opening ? null : _pickSubtitles,
        icon: const Icon(Icons.subtitles_outlined),
      ),
    if (_onDownload case final download?)
      IconButton(
        tooltip: 'Descargar episodio',
        onPressed: _opening ? null : () => download(_activeServer),
        icon: const Icon(Icons.download_for_offline_outlined),
      ),
    if (_player case final player? when _source != null && _error == null)
      _audioTracks(player),
    if (_room == null)
      GlassPopupMenuButton<double>(
        tooltip: 'Velocidad de reproducción',
        enabled: !_opening && _source != null && _error == null,
        icon: const Icon(Icons.speed_rounded),
        onSelected: _setSpeed,
        itemBuilder: (context) => [
          for (final rate in const [.5, .75, 1.0, 1.25, 1.5, 2.0])
            CheckedPopupMenuItem(
              value: rate,
              checked: _speed == rate,
              child: Text(
                '${rate.toString().replaceFirst(RegExp(r'\.0$'), '')}×',
              ),
            ),
        ],
      ),
  ];

  void _updateRoomView(VoidCallback update) {
    if (mounted) setState(update);
  }

  Widget _audioTracks(Player player) => StreamBuilder<Tracks>(
    stream: player.stream.tracks,
    initialData: player.state.tracks,
    builder: (context, snapshot) {
      final tracks = [
        for (final track in snapshot.data?.audio ?? const <AudioTrack>[])
          if (track.id != 'auto' && track.id != 'no') track,
      ];
      if (tracks.length < 2) return const SizedBox.shrink();
      return GlassPopupMenuButton<AudioTrack>(
        tooltip: 'Pista de audio',
        enabled: !_opening,
        icon: const Icon(Icons.audiotrack_rounded),
        onSelected: (track) async {
          try {
            await player.setAudioTrack(track);
          } catch (_) {
            if (mounted) _showMessage('No se pudo cambiar la pista de audio.');
          }
        },
        itemBuilder: (context) => [
          for (final track in tracks)
            CheckedPopupMenuItem(
              value: track,
              checked: player.state.track.audio == track,
              child: Text(_audioTrackLabel(track)),
            ),
        ],
      );
    },
  );

  String _audioTrackLabel(AudioTrack track) {
    final tag = track.language?.trim().toLowerCase().replaceAll('_', '-');
    final title = track.title?.trim();
    if (tag == 'es' ||
        tag == 'spa' ||
        (tag?.startsWith('es-') ?? false) ||
        ServerLanguage.from(title).displayGroup == ServerLanguage.dubbed) {
      return 'Doblado · Pista ${track.id}';
    }
    final language = switch (tag) {
      'ja' || 'jpn' => 'Japonés',
      'en' || 'eng' => 'Inglés',
      null || '' || 'und' => null,
      _ => track.language!.trim(),
    };
    return [
      language ?? 'Audio ${track.id}',
      if (title != null && title.isNotEmpty && title != language) title,
    ].join(' · ');
  }

  Future<void> _setSpeed(double rate) async {
    try {
      await _player?.setRate(rate);
      if (mounted) setState(() => _speed = rate);
    } catch (_) {
      if (mounted) _showMessage('No se pudo cambiar la velocidad.');
    }
  }

  Widget _manualSetup(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 470),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.play_circle_outline_rounded,
                    size: 34,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Elige una fuente de video',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _initializing ? null : _pickFile,
                        icon: const Icon(Icons.folder_open_rounded),
                        label: const Text('Abrir archivo'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _initializing ? null : _pickUrl,
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Abrir enlace'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
