part of 'player_screen.dart';

extension _RoomControls on _PlayerScreenState {
  Future<bool> _ensurePremiumRoomCreation() async {
    final account = AccountSession.instance;
    await account.restore();
    if (!mounted) return false;
    if (account.status == AccountStatus.signedIn &&
        account.profile?.tier == AccountTier.premium) {
      return true;
    }

    final signedIn = account.status == AccountStatus.signedIn;
    final openAccount = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.workspace_premium_rounded),
        title: const Text('Crear una sala requiere Premium'),
        content: Text(
          signedIn
              ? 'Tu cuenta es Estándar. Puedes unirte a salas existentes; para crear una, necesitas una cuenta Premium.'
              : 'Inicia sesión con una cuenta Premium desde Mi cuenta para crear salas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Ahora no'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.person_outline_rounded),
            label: const Text('Mi cuenta'),
          ),
        ],
      ),
    );
    if (openAccount == true && mounted) {
      if (_roomOptions?.openAccount case final open?) {
        await open();
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
        );
      }
    }
    return false;
  }

  Future<bool> _confirmExitRoom() async {
    final room = _room;
    if (room == null ||
        !room.isHost ||
        room.status == RoomConnectionStatus.ended) {
      return true;
    }
    if (_confirmingRoomExit) return false;
    _confirmingRoomExit = true;
    try {
      return await showGlassDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('¿Cerrar la sala?'),
              content: const Text('Los participantes saldrán de la sala.'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Cerrar sala'),
                ),
              ],
            ),
          ) ??
          false;
    } finally {
      _confirmingRoomExit = false;
    }
  }

  bool get _canControlRoomPlayback {
    final room = _room;
    return room == null ||
        (room.isHost &&
            room.connected &&
            _error == null &&
            _loadedRoomMedia == room.state.media);
  }

  void _attachRoom(RoomSession room) {
    _room = room;
    _roomAnimeId = room.state.media.animeId;
    _roomRevision = null;
    _roomPlaybackSnapshot = _playbackSnapshot(room);
    room.addListener(_roomListener);
    AccountPresence.instance.trackRoom(room);
    _roomClock?.cancel();
    _roomClock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _room != room || !room.connected) return;
      if (!room.isHost) {
        unawaited(_syncRoom());
        return;
      }
      final player = _player;
      final lastCommand = _lastRoomCommand;
      if (player == null ||
          _syncingRoom ||
          !_canControlRoomPlayback ||
          !room.state.playing ||
          !player.state.playing ||
          (lastCommand != null &&
              DateTime.now().difference(lastCommand) <
                  const Duration(seconds: 2))) {
        return;
      }
      final difference = player.state.position - room.estimatedPosition();
      if (difference.inMilliseconds.abs() > 1000) {
        _publishRoom(position: player.state.position, playing: true);
      }
    });
  }

  Future<void> _closeRoom(RoomSession room) async {
    try {
      await room.leave();
    } finally {
      room.dispose();
    }
  }

  Future<void> _detachRoom() async {
    final room = _room;
    if (room == null) return;
    room.removeListener(_roomListener);
    AccountPresence.instance.forgetRoom(room);
    _roomClock?.cancel();
    _updateRoomView(() {
      _room = null;
      _roomAnimeId = null;
      _roomPlaybackSnapshot = null;
      _roomNotice = null;
      _roomPrefetch = null;
      _roomAutoplay = null;
      _loadedRoomMedia = null;
      _failedRoomMedia = null;
    });
    await _closeRoom(room);
  }

  void _leaveRoomFromPanel() {
    unawaited(
      _usesMobilePlayer ? _stopPlayback(returnHome: true) : _detachRoom(),
    );
  }

  bool _leaveEndedRoom(RoomSession room) {
    if (room.status != RoomConnectionStatus.ended) return false;
    unawaited(
      _stopPlayback(
        returnHome: true,
        message: room.errorMessage ?? 'La sala se cerró.',
      ),
    );
    return true;
  }

  Future<void> _openRoomPanel() async {
    var room = _room;
    var createdRoom = false;
    final options = _roomOptions;
    final player = _player;
    final source = _activeServer;
    final episode = _episodeNumber;
    if (room == null) {
      if (options == null ||
          player == null ||
          source == null ||
          episode == null) {
        return;
      }
      if (!await _ensurePremiumRoomCreation() || !mounted) return;
      final endpoint = await options.endpoint(context);
      if (!mounted || endpoint == null) return;
      final account = AccountSession.instance;
      final token = account.tokenForRoomEndpoint(endpoint);
      final media = roomMediaFor(options.animeId, episode, source);
      room = await showCreateRoomDialog(
        context,
        authenticatedName: account.profile?.name,
        create: (name) async {
          if (_speed != 1) await _setSpeed(1);
          return RoomSession.create(
            endpoint: endpoint,
            name: name,
            sessionToken: token,
            media: media,
            position: player.state.position,
            playing: player.state.playing,
          );
        },
      );
      if (room == null) return;
      if (!mounted || !_fullscreen) {
        await _closeRoom(room);
        return;
      }
      final created = room;
      _updateRoomView(() {
        _loadedRoomMedia = media;
        _attachRoom(created);
        _roomRevision = created.state.revision;
      });
      createdRoom = true;
      _publishRoom(
        position: player.state.position,
        playing: player.state.playing,
      );
    }
    if (!mounted) return;
    if (createdRoom && _showChatBelow(context)) {
      if (_immersive) await _setImmersive(false);
      return;
    }
    _updateRoomView(() => _roomPanelOpen = true);
    try {
      await showRoomPanel(
        context,
        room,
        onLeave: _leaveRoomFromPanel,
        onChangeEpisode: options != null && !options.movie
            ? () => unawaited(_changeRoomEpisode())
            : null,
      );
    } finally {
      if (mounted) _updateRoomView(() => _roomPanelOpen = false);
    }
  }

  _RoomPlaybackSnapshot _playbackSnapshot(RoomSession room) => (
    playback: room.state,
    status: room.status,
    hostConnected: room.hostConnected,
    isHost: room.isHost,
  );

  void _roomChanged() {
    final room = _room;
    if (!mounted || room == null) return;
    if (_leaveEndedRoom(room)) return;
    final playback = _playbackSnapshot(room);
    // Chat messages and participant changes can update independently of playback.
    if (playback == _roomPlaybackSnapshot) return;
    _updateRoomView(() => _roomPlaybackSnapshot = playback);
    unawaited(_syncRoom());
  }

  void _publishRoom({Duration? position, bool? playing}) {
    final room = _room;
    final player = _player;
    if (room == null || player == null || !_canControlRoomPlayback) return;
    _lastRoomCommand = DateTime.now();
    room.publishPlayback(
      media: room.state.media,
      position: position ?? player.state.position,
      playing: playing ?? room.state.playing,
    );
  }

  Future<void> _toggleRoomPlayback() async {
    final room = _room;
    if (room == null) return;
    final play = !room.state.playing;
    _publishRoom(
      position: play && _player?.state.completed == true ? Duration.zero : null,
      playing: play,
    );
  }

  Future<void> _seekTogether(Duration position) async =>
      _publishRoom(position: position);

  void _finishRoomEpisode(Duration duration) {
    if (_room?.state.playing == true && !_syncingRoom) {
      _publishRoom(position: duration, playing: false);
    }
  }

  Future<void> _syncRoom() async {
    final currentRoom = _room;
    if (!mounted ||
        currentRoom == null ||
        _leaveEndedRoom(currentRoom) ||
        !_androidPlaybackVisible ||
        _initializing) {
      return;
    }
    if (_syncingRoom) {
      _roomSyncPending = true;
      return;
    }
    _syncingRoom = true;
    try {
      do {
        _roomSyncPending = false;
        final room = _room;
        if (room == null || !mounted || !_androidPlaybackVisible) return;
        await _applyRoomState(room);
      } while (_roomSyncPending);
    } catch (_) {
      if (mounted && _room != null && _fullscreen) {
        _updateRoomView(() => _error = 'No se pudo sincronizar el video.');
      }
    } finally {
      _syncingRoom = false;
    }
  }

  Future<void> _applyRoomState(RoomSession room) async {
    if (!room.connected || !room.hostConnected) {
      if (_player?.state.playing == true) await _player?.pause();
      return;
    }
    final media = room.state.media;
    if (_loadedRoomMedia != media) {
      if (_failedRoomMedia == media) return;
      await _loadRoomVideo(room, media);
    }
    if (!mounted || _room != room || _loadedRoomMedia != room.state.media) {
      return;
    }
    final player = _player;
    if (player == null || _opening || _error != null) return;
    final state = room.state;
    final fresh = _roomRevision != state.revision;
    if (!fresh && room.isHost) return;
    _roomRevision = state.revision;
    final duration = player.state.duration;
    var target = room.estimatedPosition();
    if (duration > Duration.zero && target > duration) target = duration;
    final play =
        state.playing &&
        room.connected &&
        room.hostConnected &&
        (duration <= Duration.zero || target < duration);
    bool stillCurrent() =>
        mounted &&
        _androidPlaybackVisible &&
        _fullscreen &&
        _room == room &&
        room.connected &&
        room.hostConnected &&
        room.state.revision == state.revision;
    if (!play && player.state.playing) await player.pause();
    if (!stillCurrent()) return;
    final difference = player.state.position - target;
    if (difference.inMilliseconds.abs() > (fresh ? 200 : 1000)) {
      if (!play &&
          !room.isHost &&
          defaultTargetPlatform == TargetPlatform.android &&
          (duration <= Duration.zero || target < duration)) {
        await _preparePausedRoomSeek(player, target, stillCurrent);
      } else {
        await player.seek(target);
      }
    }
    if (play && !player.state.playing && stillCurrent()) await player.play();
  }

  Future<void> _preparePausedRoomSeek(
    Player player,
    Duration target,
    bool Function() stillCurrent,
  ) async {
    final volume = player.state.volume;
    try {
      await player.setVolume(0);
      if (!stillCurrent()) return;
      await player.seek(target);
      if (!stillCurrent()) return;
      await player.play();
      await _warmAndroidRoomFrame(player, stillCurrent, target: target);
    } finally {
      if (mounted && _player == player) {
        try {
          await player.pause();
        } finally {
          await player.setVolume(volume);
        }
      }
    }
  }

  Future<void> _loadRoomVideo(RoomSession room, RoomMedia media) async {
    final options = _roomOptions;
    if (options == null || _roomAnimeId != media.animeId) {
      _failedRoomMedia = media;
      _updateRoomView(() => _error = 'La sala eligió una serie distinta.');
      return;
    }
    await _startPlayback();
    if (!mounted || _room != room) return;
    _updateRoomView(() {
      _roomNotice = 'Buscando el episodio ${media.episode}…';
      _error = null;
    });
    try {
      if (_player?.state.playing == true) await _player?.pause();
      final prefetched = _roomPrefetch;
      final sources = prefetched?.episode == media.episode
          ? prefetched!.sources
          : _nativeSources(
              await options
                  .loadSources(media.episode)
                  .timeout(const Duration(seconds: 30)),
            );
      if (!mounted || _room != room || media != room.state.media) {
        return;
      }
      final chosen = roomSourceFor(sources, media);
      if (chosen == null) {
        _failedRoomMedia = media;
        _updateRoomView(
          () => _error = 'No se encontró una fuente compatible con la sala.',
        );
        return;
      }
      await _saveProgress();
      if (!mounted || _room != room || media != room.state.media) {
        return;
      }
      await _player?.stop();
      if (!mounted || _room != room || media != room.state.media) {
        return;
      }
      _updateRoomView(() {
        _setEpisode(media.episode, sources);
        _roomPrefetch = null;
        _roomRevision = null;
      });
      await _playServer(chosen, startPaused: true);
      if (!mounted || _room != room || media != room.state.media) {
        return;
      }
      final server = _activeServer;
      if (_error != null || _source == null || server == null) {
        _failedRoomMedia = media;
        return;
      }
      final announceSource = room.isHost && room.connected;
      final loaded = announceSource
          ? roomMediaFor(media.animeId, media.episode, server)
          : media;
      _updateRoomView(() => _loadedRoomMedia = loaded);
      final autoplay = _roomAutoplay == media;
      if (autoplay) _roomAutoplay = null;
      if (announceSource && (autoplay || loaded != media)) {
        _lastRoomCommand = DateTime.now();
        room.publishPlayback(
          media: loaded,
          position: autoplay ? Duration.zero : room.estimatedPosition(),
          playing: autoplay || room.state.playing,
        );
      }
    } catch (_) {
      if (mounted && _room == room) {
        _failedRoomMedia = media;
        _updateRoomView(
          () => _error = 'No se pudo cargar el episodio de la sala.',
        );
      }
    } finally {
      if (mounted && _room == room) _updateRoomView(() => _roomNotice = null);
    }
  }

  Future<void> _changeRoomEpisode() async {
    final room = _room;
    final options = _roomOptions;
    if (room == null ||
        options == null ||
        options.movie ||
        !_canChangeEpisode) {
      return;
    }
    final current = room.state.media;
    final form = GlobalKey<FormState>();
    var input = '${current.episode + 1}';
    final chosen = await showGlassDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cambiar episodio'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: input,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Número de episodio'),
            onChanged: (value) => input = value.trim(),
            validator: (value) => (int.tryParse(value?.trim() ?? '') ?? 0) > 0
                ? null
                : 'Escribe un número de episodio válido.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() == true) {
                Navigator.pop(context, int.parse(input));
              }
            },
            child: const Text('Cambiar para todos'),
          ),
        ],
      ),
    );
    if (chosen == null ||
        !mounted ||
        _room != room ||
        room.state.media != current) {
      return;
    }
    await _switchEpisode(chosen);
  }

  void _publishEpisodeChange(
    RoomSession room,
    RoomMedia current,
    int episode,
    List<EpisodeVideoSource> sources,
  ) {
    final target = RoomMedia(
      animeId: current.animeId,
      episode: episode,
      sourceId: '',
      language: current.language,
    );
    final next =
        roomSourceFor(sources, target) ??
        (current.language == 'other' ? sources.firstOrNull : null);
    if (next == null) {
      _showMessage('No hay una fuente compatible para ese episodio.');
      return;
    }
    final media = roomMediaFor(current.animeId, episode, next);
    _roomPrefetch = (episode: episode, sources: sources);
    _roomAutoplay = media;
    _lastRoomCommand = DateTime.now();
    room.publishPlayback(media: media, position: Duration.zero, playing: false);
  }
}
