import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/anilist_catalog.dart';
import 'data/catalog.dart';
import 'data/episode_sources.dart';
import 'data/synopsis_translator.dart';
import 'features/account/account_presence.dart';
import 'features/account/account_screen.dart';
import 'features/account/account_session.dart';
import 'features/account/friends_client.dart';
import 'features/account/premium_vip_banner.dart';
import 'features/account/request_count_badge.dart';
import 'features/appearance/appearance_options.dart';
import 'features/appearance/appearance_settings.dart';
import 'features/appearance/glass_popups.dart';
import 'features/catalog/anime_details.dart';
import 'features/catalog/catalog_page.dart';
import 'features/catalog/continue_watching.dart';
import 'features/player/downloads_screen.dart';
import 'features/player/episode_download_manager.dart';
import 'features/player/episode_video_source.dart';
import 'features/player/offline_media_store.dart';
import 'features/player/playback_store.dart';
import 'features/player/player_picture_in_picture.dart';
import 'features/player/player_screen.dart';
import 'features/player/player_room_options.dart';
import 'features/player/saved_anime_identity.dart';
import 'features/rooms/room_client.dart';
import 'features/rooms/room_dialogs.dart';
import 'features/rooms/room_service_settings.dart';
import 'features/updates/app_update_prompt.dart';
import 'features/updates/app_update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  AccountPresence.instance.start();
  unawaited(AccountSession.instance.restore());
  final appearance = AppearanceSettings.load();
  runApp(
    ManuAnimeApp(repository: CatalogRepository(), appearance: await appearance),
  );
}

class ManuAnimeApp extends StatelessWidget {
  const ManuAnimeApp({
    super.key,
    required this.repository,
    required this.appearance,
    this.updates,
  });

  final CatalogRepository repository;
  final AppearanceSettings appearance;
  final AppUpdateService? updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appearance,
    child: AppUpdatePrompt(
      service: updates,
      builder: (context, checkForUpdates) => _AppShell(
        repository: repository,
        appearance: appearance,
        checkForUpdates: checkForUpdates,
      ),
    ),
    builder: (context, home) => MaterialApp(
      title: 'Manu Anime',
      debugShowCheckedModeBanner: false,
      locale: const Locale('es'),
      supportedLocales: const [Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _appTheme(appearance.colorsFor(Brightness.light)),
      darkTheme: _appTheme(appearance.colorsFor(Brightness.dark)),
      themeMode: appearance.brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: _systemOverlayStyle(Theme.of(context).brightness),
        child: PlayerPictureInPicture.wrap(child!),
      ),
      home: home,
    ),
  );
}

ThemeData _appTheme(ColorScheme colors) => ThemeData(
  useMaterial3: true,
  colorScheme: colors,
  scaffoldBackgroundColor: colors.surface,
  fontFamily: defaultTargetPlatform == TargetPlatform.windows
      ? 'Segoe UI'
      : null,
  appBarTheme: AppBarTheme(
    backgroundColor: colors.surface,
    surfaceTintColor: Colors.transparent,
    systemOverlayStyle: _systemOverlayStyle(colors.brightness),
  ),
  pageTransitionsTheme: const PageTransitionsTheme(
    builders: {
      TargetPlatform.android: _ManuRouteTransition(),
      TargetPlatform.iOS: _ManuRouteTransition(),
      TargetPlatform.linux: _ManuRouteTransition(),
      TargetPlatform.macOS: _ManuRouteTransition(),
      TargetPlatform.windows: _ManuRouteTransition(),
    },
  ),
  cardTheme: CardThemeData(
    color: colors.surfaceContainer,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: colors.outlineVariant),
    ),
  ),
  navigationBarTheme: NavigationBarThemeData(
    backgroundColor: colors.surfaceContainerLow,
    indicatorColor: colors.primaryContainer,
    elevation: 0,
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: colors.surfaceContainer,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.outline),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 42),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    ),
  ),
  dividerTheme: DividerThemeData(color: colors.outlineVariant),
);

SystemUiOverlayStyle _systemOverlayStyle(Brightness brightness) {
  final light = brightness == Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: brightness,
    statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: light
        ? Brightness.dark
        : Brightness.light,
  );
}

class _ManuRouteTransition extends PageTransitionsBuilder {
  const _ManuRouteTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final enter = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: enter,
      child: SlideTransition(
        position: enter.drive(
          Tween(begin: const Offset(0, .018), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}

enum _Tab {
  home('Inicio', Icons.home_outlined, Icons.home_rounded),
  explore('Explorar', Icons.explore_outlined, Icons.explore_rounded),
  schedule('Calendario', Icons.calendar_today_outlined, Icons.event_rounded),
  downloads('Descargas', Icons.download_outlined, Icons.download_rounded);

  const _Tab(this.label, this.icon, this.activeIcon);
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

final _navigationBlur = ImageFilter.blur(sigmaX: 14, sigmaY: 14);

class _AppShell extends StatefulWidget {
  const _AppShell({
    required this.repository,
    required this.appearance,
    required this.checkForUpdates,
  });

  final CatalogRepository repository;
  final AppearanceSettings appearance;
  final Future<void> Function() checkForUpdates;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  _Tab _tab = _Tab.home;
  final _visited = {_Tab.home};
  final _episodeSources = EpisodeSources();
  final _translator = SynopsisTranslator();
  int _focusRequest = 0;
  bool _joiningRoom = false;
  bool _resumingRecord = false;
  late final AppLifecycleListener _lifecycle;
  late bool _appFocused;
  final _account = AccountSession.instance;
  late final _roomInvitationClient = FriendsClient(_account);
  Timer? _invitationPolling;
  String? _invitationToken;
  bool _invitationsInFlight = false;
  bool _shellVisible = false;
  List<RoomInvitation> _roomInvitations = const [];
  late Future<List<PlaybackRecord>> _recent = PlaybackStore.instance.recent();

  int get _pendingInvitations {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _roomInvitations.where((invite) => invite.expiresAtMs > now).length;
  }

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _appFocused = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final focused = state == AppLifecycleState.resumed;
        if (focused != _appFocused) {
          setState(() => _appFocused = focused);
          _updateInvitationPolling();
        }
      },
    );
    _account.addListener(_updateInvitationPolling);
    unawaited(_migrateSavedAnimeIds());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shellVisible = ModalRoute.isCurrentOf(context) ?? true;
    _updateInvitationPolling();
  }

  void _updateInvitationPolling() {
    final token = _account.tokenForRoomEndpoint(AccountSession.officialOrigin);
    if (token != _invitationToken) {
      _invitationToken = token;
      if (_roomInvitations.isNotEmpty) {
        setState(() => _roomInvitations = const []);
      }
      _invitationPolling?.cancel();
      _invitationPolling = null;
    }
    if (token == null || !_appFocused || !_shellVisible) {
      _invitationPolling?.cancel();
      _invitationPolling = null;
    } else if (_invitationPolling == null) {
      _invitationPolling = Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(_refreshRoomInvitations()),
      );
      unawaited(_refreshRoomInvitations());
    }
  }

  Future<void> _refreshRoomInvitations() async {
    final token = _invitationToken;
    if (token == null || _invitationsInFlight) return;
    _invitationsInFlight = true;
    try {
      final invitations = await _roomInvitationClient.roomInvitations();
      if (mounted && token == _invitationToken) {
        setState(() => _roomInvitations = invitations);
      }
    } on Exception {
      // A temporary failure leaves the last known invitations visible.
      if (mounted && token == _invitationToken && _roomInvitations.isNotEmpty) {
        setState(
          () => _roomInvitations = [
            for (final invitation in _roomInvitations)
              if (invitation.expiresAtMs >
                  DateTime.now().millisecondsSinceEpoch)
                invitation,
          ],
        );
      }
    } finally {
      _invitationsInFlight = false;
      if (mounted && token != _invitationToken && _invitationPolling != null) {
        unawaited(_refreshRoomInvitations());
      }
    }
  }

  Future<void> _migrateSavedAnimeIds() async {
    final playback = PlaybackStore.instance;
    final offline = OfflineMediaStore.instance;
    final repository = widget.repository;
    try {
      final snapshots = await Future.wait([
        playback.storedAnimeIds(),
        offline.storedAnimeIds(),
      ]);
      final ids = snapshots.expand((ids) => ids).toSet()
        ..removeWhere(repository.isAniListAnimeId);
      if (ids.isEmpty || !mounted) return;

      final preferences = SharedPreferencesAsync();
      final now = DateTime.now().millisecondsSinceEpoch;
      const cooldown = Duration(days: 30);
      final markers = {
        for (final id in ids) id: 'manu.catalog.identityMigration.v1.$id',
      };
      final attempts = await preferences.getAll(
        allowList: markers.values.toSet(),
      );
      final identities = <int, SavedAnimeIdentity>{};
      var attemptedLookup = false;
      var consecutiveFailures = 0;
      for (final entry in markers.entries) {
        final lastAttempt = attempts[entry.value];
        if (lastAttempt is int &&
            now >= lastAttempt &&
            now - lastAttempt < cooldown.inMilliseconds) {
          continue;
        }
        if (!mounted) break;
        if (attemptedLookup) {
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        if (!mounted) break;
        attemptedLookup = true;
        try {
          final anime = await repository.detail(entry.key);
          if (repository.isAniListAnimeId(anime.id)) {
            identities[entry.key] = _savedIdentity(anime);
          } else {
            await preferences.setInt(entry.value, now);
          }
          consecutiveFailures = 0;
        } on CatalogException catch (error) {
          if (error.statusCode == 404) {
            await preferences.setInt(entry.value, now);
            consecutiveFailures = 0;
          } else {
            consecutiveFailures++;
          }
        } on Exception {
          consecutiveFailures++;
        }
        // Requests retry on a later launch if the catalog is unavailable.
        if (consecutiveFailures >= 2) break;
      }
      await _applySavedAnimeMigrations(identities);
    } on Exception {
      // Playback and downloads can still be opened if migration is interrupted.
    }
  }

  SavedAnimeIdentity _savedIdentity(Anime anime) =>
      (id: anime.id, title: anime.title, posterUrl: anime.posterUrl);

  Future<void> _applySavedAnimeMigrations(
    Map<int, SavedAnimeIdentity> identities,
  ) async {
    if (identities.isEmpty) return;
    final playback = PlaybackStore.instance;
    try {
      await Future.wait([
        playback.migrateAnimeIds(identities),
        OfflineMediaStore.instance.migrateAnimeIds(identities),
      ]);
    } finally {
      _reloadRecent();
    }
  }

  @override
  void dispose() {
    _account.removeListener(_updateInvitationPolling);
    _invitationPolling?.cancel();
    _roomInvitationClient.close();
    _lifecycle.dispose();
    _episodeSources.close();
    _translator.close();
    super.dispose();
  }

  void _select(_Tab tab, {bool focusSearch = false}) {
    setState(() {
      _tab = tab;
      _visited.add(tab);
      if (focusSearch) _focusRequest++;
    });
  }

  void _search() => _select(_Tab.explore, focusSearch: true);

  Future<void> _details(Anime anime) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => AnimeDetails(
          anime: anime,
          repository: widget.repository,
          translator: _translator,
          onBack: () => Navigator.of(routeContext).pop(),
          onPlay: _playEpisode,
          onDownload: (anime, episode) => unawaited(
            _downloadEpisode(anime, episode.number, metadata: episode),
          ),
        ),
      ),
    );
  }

  Future<void> _playEpisode(
    Anime anime,
    int number, {
    required bool resume,
    required bool startFromBeginning,
  }) {
    return _openPlayer(
      PlayerScreen(
        title: anime.title,
        onRoomEnded: _returnHomeAfterRoom,
        playbackKey: 'anime:${anime.id}:$number',
        episodeLabel: anime.format == AnimeFormat.movie
            ? 'Película'
            : 'Episodio $number',
        posterUrl: anime.posterUrl,
        resumeFromHistory: resume,
        startFromBeginning: startFromBeginning,
        loadSources: () => _episodeSources.find(anime, number),
        roomOptions: _roomOptions(anime, number),
        onRoomDownload: (episode, source) => unawaited(
          _downloadEpisode(anime, episode, preferredSource: source),
        ),
      ),
    );
  }

  Future<void> _resume(PlaybackRecord record) async {
    if (_resumingRecord) return;
    _resumingRecord = true;
    try {
      await _resumeRecord(record);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo abrir la reproducción.')),
        );
      }
    } finally {
      _resumingRecord = false;
    }
  }

  Future<void> _resumeRecord(PlaybackRecord record) async {
    if (record.key.startsWith('offline:')) {
      final current = await PlaybackStore.instance.read(record.key);
      if (!mounted) return;
      if (current == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'El archivo ya no está disponible en este dispositivo.',
            ),
          ),
        );
        return;
      }
      record = current;
    }
    final episode = record.episode;
    final anime = episode == null
        ? null
        : await _loadAnimeForHistory(episode.animeId, record.title);
    final animeId = anime?.id ?? episode?.animeId;
    if (episode != null &&
        anime != null &&
        anime.id != episode.animeId &&
        widget.repository.isAniListAnimeId(anime.id)) {
      try {
        await _applySavedAnimeMigrations({
          episode.animeId: _savedIdentity(anime),
        });
      } on Exception {
        // The verified anime can still open while local migration is pending.
      }
    }
    if (!mounted) return;
    await _openPlayer(
      PlayerScreen(
        title: anime?.title ?? record.title,
        onRoomEnded: _returnHomeAfterRoom,
        playbackKey: episode == null || animeId == episode.animeId
            ? record.key
            : 'anime:$animeId:${episode.number}',
        episodeLabel: record.episodeLabel,
        posterUrl: anime?.posterUrl ?? record.posterUrl,
        initialSource: record.serverId == null ? record.source : null,
        resumeFromHistory: true,
        loadSources: episode == null || anime == null
            ? null
            : () => _episodeSources.find(anime, episode.number),
        roomOptions: episode == null || anime == null
            ? null
            : PlayerRoomOptions(
                animeId: anime.id,
                legacyAnimeId: anime.kitsuId,
                episode: episode.number,
                movie: record.episodeLabel == 'Película',
                endpoint: RoomServiceSettings.accountEndpoint,
                openAccount: _openAccount,
                loadSources: (number) => _episodeSources.find(anime, number),
                hasEpisode: (number) =>
                    widget.repository.hasPublishedEpisode(anime.id, number),
              ),
        onRoomDownload: episode == null || anime == null
            ? null
            : (number, source) =>
                  _downloadEpisode(anime, number, preferredSource: source),
      ),
    );
  }

  Future<Anime> _loadAnimeForHistory(int id, String title) async {
    try {
      return await widget.repository.detail(id);
    } on CatalogException {
      return Anime(id: id, title: title);
    } on AniListCatalogException {
      return Anime(id: id, title: title);
    }
  }

  PlayerRoomOptions _roomOptions(
    Anime anime,
    int episode, {
    RoomSession? room,
  }) => PlayerRoomOptions(
    animeId: anime.id,
    legacyAnimeId: anime.kitsuId,
    episode: episode,
    movie: anime.format == AnimeFormat.movie,
    endpoint: RoomServiceSettings.accountEndpoint,
    openAccount: _openAccount,
    loadSources: (number) => _episodeSources.find(anime, number),
    hasEpisode: (number) =>
        widget.repository.hasPublishedEpisode(anime.id, number),
    session: room,
  );

  Future<void> _joinRoom() async {
    if (_joiningRoom) return;
    _joiningRoom = true;
    try {
      final account = AccountSession.instance;
      await account.restore();
      if (!mounted) return;
      if (account.status != AccountStatus.signedIn) {
        final openAccount = await showGlassDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            icon: const Icon(Icons.groups_outlined),
            title: const Text('Inicia sesión para unirte'),
            content: const Text(
              'Tu cuenta de Manu Anime identifica tu perfil en las salas.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Iniciar sesión'),
              ),
            ],
          ),
        );
        if (!mounted || openAccount != true) return;
        await _openAccount();
        if (!mounted || account.status != AccountStatus.signedIn) return;
      }

      final endpoint = await RoomServiceSettings.accountEndpoint(context);
      final profile = account.profile;
      if (!mounted || endpoint == null || profile == null) return;
      final invitations = FriendsClient(account);
      Anime? anime;
      final room = await showJoinRoomDialog(
        context,
        authenticatedName: profile.name,
        invitations: invitations,
        showRequests: _pendingInvitations > 0,
        join: (name, code) async {
          final token = account.tokenForRoomEndpoint(endpoint);
          if (token == null) {
            throw const RoomException('Inicia sesión para unirte a la sala.');
          }
          final joined = await RoomSession.join(
            endpoint: endpoint,
            code: code,
            name: name,
            sessionToken: token,
          );
          anime = await _loadRoomSeries(joined);
          return joined;
        },
      ).whenComplete(invitations.close);
      final series = anime;
      if (room == null) return;
      if (series == null) {
        await _releaseRoom(room);
        return;
      }
      await _openJoinedRoom(room, series);
    } finally {
      _joiningRoom = false;
    }
  }

  Future<void> _joinFriendRoom(Friend friend, BuildContext origin) async {
    if (_joiningRoom || !origin.mounted) return;
    _joiningRoom = true;
    try {
      final account = AccountSession.instance;
      final endpoint = await RoomServiceSettings.accountEndpoint(origin);
      if (!origin.mounted || endpoint == null) return;
      final name = account.profile?.name;
      final token = account.tokenForRoomEndpoint(endpoint);
      if (name == null || token == null) {
        throw const RoomException('Inicia sesión para unirte a la sala.');
      }
      final room = await RoomSession.joinFriend(
        endpoint: endpoint,
        friendId: friend.profile.id,
        name: name,
        sessionToken: token,
      );
      final series = await _loadRoomSeries(room);
      if (!mounted ||
          !origin.mounted ||
          ModalRoute.of(origin)?.isCurrent != true) {
        await _releaseRoom(room);
        return;
      }
      _returnHomeAfterRoom();
      await _openJoinedRoom(room, series);
    } on RoomException catch (error) {
      if (origin.mounted) {
        ScaffoldMessenger.of(origin)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      _joiningRoom = false;
    }
  }

  Future<Anime> _loadRoomSeries(RoomSession room) async {
    try {
      return await widget.repository
          .detail(room.state.media.animeId)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      await _releaseRoom(room);
      throw const RoomException('No se pudo cargar la serie de la sala.');
    }
  }

  Future<void> _releaseRoom(RoomSession room) async {
    try {
      await room.leave();
    } finally {
      room.dispose();
    }
  }

  Future<void> _openJoinedRoom(RoomSession room, Anime series) async {
    if (!mounted) return _releaseRoom(room);
    if (room.status == RoomConnectionStatus.ended) {
      _returnHomeAfterRoom();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(room.errorMessage ?? 'La sala se cerró.')),
      );
      return _releaseRoom(room);
    }
    final number = room.state.media.episode;
    await _openPlayer(
      PlayerScreen(
        title: series.title,
        onRoomEnded: _returnHomeAfterRoom,
        episodeLabel: series.format == AnimeFormat.movie
            ? 'Película'
            : 'Episodio $number',
        posterUrl: series.posterUrl,
        playbackKey: 'anime:${series.id}:$number',
        loadSources: () => _episodeSources.find(series, number),
        roomOptions: _roomOptions(series, number, room: room),
        onRoomDownload: (episode, source) => unawaited(
          _downloadEpisode(series, episode, preferredSource: source),
        ),
      ),
    );
  }

  Future<void> _downloadEpisode(
    Anime anime,
    int number, {
    Episode? metadata,
    EpisodeVideoSource? preferredSource,
  }) async {
    if (!mounted) return;
    final manager = EpisodeDownloadManager.instance;
    if (manager.isActive(anime.id, number, legacyAnimeId: anime.kitsuId)) {
      _showDownloadMessage('La descarga sigue en curso.', showDownloads: true);
      return;
    }
    final label = anime.format == AnimeFormat.movie
        ? 'Película'
        : 'Episodio $number';
    _showDownloadMessage('Preparando la descarga.', showDownloads: true);
    try {
      await manager.download(
        animeId: anime.id,
        legacyAnimeId: anime.kitsuId,
        episodeNumber: number,
        title: anime.title,
        episodeLabel: label,
        posterUrl: anime.posterUrl,
        loadSources: () => _episodeSources.find(anime, number),
        loadEpisode: () async =>
            metadata ?? await widget.repository.episode(anime.id, number),
        preferredSource: preferredSource,
      );
      if (mounted) {
        _showDownloadMessage(
          'Video guardado sin conexión.',
          showDownloads: true,
        );
      }
    } on OfflineTransferException catch (error) {
      if (mounted) _showDownloadMessage(error.message);
    } on Exception {
      if (mounted) _showDownloadMessage('No se pudo guardar el episodio.');
    }
  }

  void _showDownloadMessage(String message, {bool showDownloads = false}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: showDownloads
            ? SnackBarAction(
                label: 'Descargas',
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => DownloadsScreen(
                      loadEpisode: widget.repository.episode,
                      onHistoryChanged: _reloadRecent,
                    ),
                  ),
                ),
              )
            : null,
      ),
    );
  }

  Future<void> _openPlayer(PlayerScreen screen) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => screen));
    _reloadRecent();
  }

  void _returnHomeAfterRoom() {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(_Tab.home);
  }

  void _reloadRecent() {
    if (!mounted) return;
    setState(() {
      _recent = PlaybackStore.instance.recent();
    });
  }

  Future<void> _removeFromContinueWatching(PlaybackRecord record) async {
    try {
      await PlaybackStore.instance.removeFromContinueWatching(record);
    } finally {
      _reloadRecent();
    }
  }

  void _settings() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _SettingsPage(
        appearance: widget.appearance,
        checkForUpdates: widget.checkForUpdates,
      ),
    ),
  );

  Widget _content(_Tab tab, {required bool active}) {
    if (!_visited.contains(tab)) return const SizedBox.shrink();
    if (tab == _Tab.downloads) {
      return DownloadsScreen(
        embedded: true,
        loadEpisode: widget.repository.episode,
        onHistoryChanged: _reloadRecent,
      );
    }
    final section = switch (tab) {
      _Tab.home => CatalogSection.home,
      _Tab.explore => CatalogSection.explore,
      _Tab.schedule => CatalogSection.schedule,
      _ => throw StateError('Pestaña sin catálogo'),
    };
    return CatalogView(
      key: ValueKey(tab),
      section: section,
      repository: widget.repository,
      checkEpisodeSources: _episodeSources.checkCatalog,
      onOpenAnime: _details,
      active: active,
      searchFocusRequest: tab == _Tab.explore ? _focusRequest : 0,
      homeBanner: tab == _Tab.home
          ? PremiumVipBanner(
              session: AccountSession.instance,
              onOpenProfile: _openAccount,
            )
          : null,
      continueWatching: tab == _Tab.home
          ? ContinueWatching(
              recent: _recent,
              onResume: _resume,
              onRemove: _removeFromContinueWatching,
              loadEpisode: widget.repository.episode,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalogActive =
        _appFocused && (ModalRoute.isCurrentOf(context) ?? true);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _search,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final short = constraints.maxHeight < 500;
            final wide = constraints.maxWidth >= 1024 && !short;
            final hasRail =
                !wide &&
                (constraints.maxWidth >= 600 ||
                    (short && constraints.maxWidth >= 460));
            final hasBottomNav = !wide && !hasRail;
            return Scaffold(
              extendBody: hasBottomNav,
              body: SafeArea(
                bottom: !hasBottomNav,
                child: Row(
                  children: [
                    if (wide) _sidebar(context),
                    if (hasRail) _rail(context),
                    Expanded(
                      key: const ValueKey('tab-content'),
                      child: Column(
                        children: [
                          _topBar(context, wide: wide, short: short),
                          Expanded(
                            child: IndexedStack(
                              index: _tab.index,
                              sizing: StackFit.expand,
                              children: [
                                for (final tab in _Tab.values)
                                  TweenAnimationBuilder<double>(
                                    key: ValueKey(tab),
                                    tween: Tween(
                                      begin: 0,
                                      end: tab == _tab ? 1 : 0,
                                    ),
                                    duration:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : const Duration(milliseconds: 190),
                                    curve: Curves.easeOutCubic,
                                    builder: (_, fade, child) => Opacity(
                                      opacity: fade,
                                      child: Transform.translate(
                                        offset: Offset(0, (1 - fade) * 5),
                                        child: child,
                                      ),
                                    ),
                                    child: ExcludeFocus(
                                      excluding: tab != _tab,
                                      child: TickerMode(
                                        enabled: catalogActive && tab == _tab,
                                        child: _content(
                                          tab,
                                          active: catalogActive && tab == _tab,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              bottomNavigationBar: hasBottomNav
                  ? _bottomNavigation(context)
                  : null,
            );
          },
        ),
      ),
    );
  }

  Widget _bottomNavigation(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRect(
      child: BackdropFilter(
        filter: _navigationBlur,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: colors.outlineVariant.withValues(alpha: .8),
              ),
            ),
          ),
          child: NavigationBar(
            height: 68,
            backgroundColor: colors.surfaceContainerLow.withValues(
              alpha: colors.brightness == Brightness.dark ? .79 : .83,
            ),
            surfaceTintColor: Colors.transparent,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: _tab.index,
            onDestinationSelected: (index) => _select(_Tab.values[index]),
            destinations: [
              for (final tab in _Tab.values)
                NavigationDestination(
                  icon: Icon(tab.icon, size: 22),
                  selectedIcon: Icon(tab.activeIcon, size: 22),
                  label: tab.label,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rail(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(right: 1),
        child: NavigationRail(
          backgroundColor: colors.surfaceContainerLow,
          indicatorColor: colors.primaryContainer,
          minWidth: 68,
          labelType: NavigationRailLabelType.none,
          scrollable: true,
          selectedIndex: _tab.index,
          onDestinationSelected: (index) => _select(_Tab.values[index]),
          destinations: [
            for (final tab in _Tab.values)
              NavigationRailDestination(
                icon: Tooltip(
                  message: tab.label,
                  excludeFromSemantics: true,
                  child: Icon(tab == _tab ? tab.activeIcon : tab.icon),
                ),
                label: Text(tab.label),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sidebar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 210,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(right: BorderSide(color: colors.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 19, 14, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 9, bottom: 24),
            child: _Brand(),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final tab in _Tab.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: _SidebarItem(
                      icon: tab == _tab ? tab.activeIcon : tab.icon,
                      label: tab.label,
                      selected: tab == _tab,
                      onTap: () => _select(tab),
                    ),
                  ),
                _SidebarItem(
                  icon: Icons.groups_outlined,
                  label: 'Unirse a una sala',
                  selected: _pendingInvitations > 0,
                  leading: _joinRoomIcon(),
                  onTap: _joinRoom,
                ),
              ],
            ),
          ),
          const Divider(),
          ListenableBuilder(
            listenable: AccountSession.instance,
            builder: (context, _) {
              final profile = AccountSession.instance.profile;
              return _SidebarItem(
                icon: Icons.account_circle_outlined,
                label: profile?.name ?? 'Iniciar sesión',
                leading: profile == null
                    ? null
                    : AccountAvatar(profile: profile, radius: 10),
                onTap: _openAccount,
              );
            },
          ),
          _SidebarItem(
            icon: Icons.settings_outlined,
            label: 'Ajustes',
            onTap: _settings,
          ),
        ],
      ),
    );
  }

  Future<void> _openAccount() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => AccountScreen(
        onJoinFriend: (friend) => _joinFriendRoom(friend, context),
      ),
    ),
  );

  Widget _topBar(
    BuildContext context, {
    required bool wide,
    required bool short,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: short ? 50 : 65,
      padding: EdgeInsets.symmetric(horizontal: wide ? 30 : 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: wide
                ? Text(
                    _tab.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  )
                : _Brand(compact: true, short: short),
          ),
          if (!wide)
            ListenableBuilder(
              listenable: AccountSession.instance,
              builder: (context, _) {
                final profile = AccountSession.instance.profile;
                return IconButton(
                  tooltip: profile == null ? 'Iniciar sesión' : 'Mi cuenta',
                  onPressed: _openAccount,
                  icon: profile == null
                      ? const Icon(Icons.account_circle_outlined)
                      : AccountAvatar(profile: profile, radius: 13),
                );
              },
            ),
          if (!wide)
            IconButton(
              tooltip: 'Unirse a una sala',
              onPressed: _joinRoom,
              icon: _joinRoomIcon(),
            ),
          if (!wide)
            IconButton(
              tooltip: 'Ajustes',
              onPressed: _settings,
              icon: const Icon(Icons.settings_outlined),
            ),
        ],
      ),
    );
  }

  Widget _joinRoomIcon() {
    final count = _pendingInvitations;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(
          Icons.groups_outlined,
          color: count == 0 ? null : Theme.of(context).colorScheme.primary,
        ),
        if (count > 0)
          PositionedDirectional(
            end: -10,
            top: -9,
            child: RequestCountBadge(count: count),
          ),
      ],
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({this.compact = false, this.short = false});

  final bool compact;
  final bool short;

  @override
  Widget build(BuildContext context) {
    final size = compact ? (short ? 36.0 : 42.0) : 37.0;
    final titleStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: compact ? (short ? 18 : 21) : null,
      fontWeight: FontWeight.w800,
      letterSpacing: -.35,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/art/app_logo.png',
          width: size,
          height: size,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text('Manu Anime', maxLines: 1, style: titleStyle),
          ),
        ),
      ],
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.leading,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
          child: Row(
            children: [
              leading ??
                  Icon(
                    icon,
                    size: 20,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({
    required this.appearance,
    required this.checkForUpdates,
  });

  final AppearanceSettings appearance;
  final Future<void> Function() checkForUpdates;

  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage> {
  final _playbackStore = PlaybackStore.instance;
  bool? _autoResume;
  bool? _autoNextEpisode;
  bool _saving = false;
  bool _checkingForUpdates = false;
  String _appVersion = const String.fromEnvironment(
    'FLUTTER_BUILD_NAME',
    defaultValue: '0.26.1',
  );

  @override
  void initState() {
    super.initState();
    unawaited(_loadPlaybackPreferences());
    unawaited(_loadAppVersion());
  }

  Future<void> _loadAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _appVersion = packageInfo.version);
    } catch (_) {
      // Keep the build name fallback when package metadata is unavailable.
    }
  }

  Future<void> _loadPlaybackPreferences() async {
    try {
      final (resume, next) = await (
        _playbackStore.autoResumeEnabled(),
        _playbackStore.autoNextEpisodeEnabled(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _autoResume = resume;
        _autoNextEpisode = next;
      });
    } catch (_) {
      if (mounted) _showSaveError();
    }
  }

  Future<void> _savePlaybackPreference(
    Future<void> Function() save,
    VoidCallback update,
  ) async {
    setState(() => _saving = true);
    try {
      await save();
      if (mounted) setState(update);
    } catch (_) {
      if (mounted) _showSaveError();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showSaveError() => ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('No se pudo acceder a la preferencia.')),
  );

  Future<void> _checkForUpdates() async {
    setState(() => _checkingForUpdates = true);
    try {
      await widget.checkForUpdates();
    } finally {
      if (mounted) setState(() => _checkingForUpdates = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _SettingsGroup(
      title: 'Apariencia',
      icon: Icons.palette_outlined,
      children: [
        AppearanceOptions(
          settings: widget.appearance,
          onSaveError: _showSaveError,
        ),
      ],
    );
    final playback = _SettingsGroup(
      title: 'Reproducción',
      icon: Icons.play_circle_outline_rounded,
      children: [
        SwitchListTile(
          value: _autoResume ?? true,
          onChanged: _autoResume == null || _saving
              ? null
              : (enabled) => _savePlaybackPreference(
                  () => _playbackStore.setAutoResumeEnabled(enabled),
                  () => _autoResume = enabled,
                ),
          secondary: const Icon(Icons.restart_alt_rounded),
          title: const Text('Reanudar automáticamente'),
          subtitle: const Text(
            'Retoma el video desde la última posición guardada.',
          ),
        ),
        SwitchListTile(
          value: _autoNextEpisode ?? true,
          onChanged: _autoNextEpisode == null || _saving
              ? null
              : (enabled) => _savePlaybackPreference(
                  () => _playbackStore.setAutoNextEpisodeEnabled(enabled),
                  () => _autoNextEpisode = enabled,
                ),
          secondary: const Icon(Icons.skip_next_rounded),
          title: const Text('Siguiente episodio automático'),
          subtitle: const Text(
            'Reproduce el siguiente episodio cuando termina el actual.',
          ),
        ),
      ],
    );
    final rooms = _SettingsGroup(
      title: 'Sala',
      icon: Icons.groups_outlined,
      children: [
        ListTile(
          leading: const Icon(Icons.link_rounded),
          title: const Text('Servicio de salas'),
          subtitle: const Text(
            'Configura la dirección pública compartida por los participantes.',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () =>
              unawaited(RoomServiceSettings.endpoint(context, edit: true)),
        ),
      ],
    );
    final updates = _SettingsGroup(
      title: 'Actualizaciones',
      icon: Icons.system_update_alt_rounded,
      children: [
        ListTile(
          title: const Text('Buscar actualizaciones'),
          subtitle: const Text(
            'Comprueba si hay una nueva versión de Manu Anime.',
          ),
          trailing: _checkingForUpdates
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right_rounded),
          onTap: _checkingForUpdates ? null : _checkForUpdates,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final useColumns = constraints.maxWidth >= 940;
            final inset = constraints.maxWidth < 600 ? 10.0 : 24.0;
            const gap = 12.0;
            return ListView(
              key: const ValueKey('settings-list'),
              padding: EdgeInsets.fromLTRB(inset, 12, inset, 20),
              children: [
                if (useColumns)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: appearance),
                      const SizedBox(width: gap),
                      Expanded(
                        flex: 4,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            playback,
                            const SizedBox(height: gap),
                            rooms,
                            const SizedBox(height: gap),
                            updates,
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  appearance,
                  const SizedBox(height: gap),
                  playback,
                  const SizedBox(height: gap),
                  rooms,
                  const SizedBox(height: gap),
                  updates,
                ],
                const SizedBox(height: 18),
                Center(
                  child: Text(
                    'Versi\u00f3n $_appVersion',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: ListTileTheme(
        data: const ListTileThemeData(
          contentPadding: EdgeInsets.symmetric(horizontal: 14),
          horizontalTitleGap: 12,
          minTileHeight: 56,
          minVerticalPadding: 6,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 7),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: colors.primary),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final (index, child) in children.indexed) ...[
              if (index > 0)
                const Divider(height: 1, indent: 14, endIndent: 14),
              child,
            ],
          ],
        ),
      ),
    );
  }
}
