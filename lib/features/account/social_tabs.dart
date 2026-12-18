import 'dart:async';

import 'package:flutter/material.dart';

import '../appearance/glass_popups.dart';
import 'account_avatar.dart';
import 'account_session.dart';
import 'friends_client.dart';

EdgeInsets accountContentPadding(BuildContext context) {
  final gutters = MediaQuery.sizeOf(context).width >= 720 ? 20.0 : 12.0;
  final safe = MediaQuery.paddingOf(context);
  return EdgeInsets.fromLTRB(
    gutters + safe.left,
    12,
    gutters + safe.right,
    16 + safe.bottom,
  );
}

class SocialAccessRequired extends StatelessWidget {
  const SocialAccessRequired({
    required this.restoring,
    required this.openProfile,
    super.key,
  });

  final bool restoring;
  final VoidCallback openProfile;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: accountContentPadding(context),
    child: restoring
        ? const LinearProgressIndicator(semanticsLabel: 'Cargando la cuenta')
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.group_outlined,
                size: 28,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Inicia sesión para agregar amigos y ver tus solicitudes.',
                    ),
                    const SizedBox(height: 6),
                    FilledButton(
                      onPressed: openProfile,
                      child: const Text('Ir a Perfil'),
                    ),
                  ],
                ),
              ),
            ],
          ),
  );
}

class FriendsTab extends StatefulWidget {
  const FriendsTab({
    required this.client,
    required this.active,
    this.onJoinRoom,
    super.key,
  });

  final FriendsClient client;
  final bool active;
  final Future<void> Function(Friend friend)? onJoinRoom;

  @override
  State<FriendsTab> createState() => _FriendsTabState();
}

class _FriendsTabState extends State<FriendsTab> {
  String? _joiningFriend;

  Future<void> _openFriendMenu(
    BuildContext context,
    Friend friend,
    Offset globalPosition,
    Future<void> Function() reload,
  ) async {
    final overlay = Navigator.of(context).overlay;
    final box = overlay?.context.findRenderObject();
    if (box is! RenderBox) return;
    final position = box.globalToLocal(globalPosition);
    final action = await showGlassMenu<_FriendAction>(
      context: context,
      position: RelativeRect.fromSize(position & Size.zero, box.size),
      items: [
        if (widget.onJoinRoom != null)
          PopupMenuItem(
            value: _FriendAction.joinRoom,
            enabled: _joiningFriend == null,
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.meeting_room_outlined),
              title: Text('Unirse a la sala'),
            ),
          ),
        const PopupMenuItem(
          value: _FriendAction.remove,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.person_remove_outlined),
            title: Text('Eliminar amigo'),
          ),
        ),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case _FriendAction.joinRoom:
        final join = widget.onJoinRoom;
        if (join == null || _joiningFriend != null) return;
        setState(() => _joiningFriend = friend.profile.id);
        try {
          await join(friend);
        } finally {
          if (mounted) setState(() => _joiningFriend = null);
        }
      case _FriendAction.remove:
        await _removeFriend(context, friend.profile, reload);
      case null:
        break;
    }
  }

  Future<void> _removeFriend(
    BuildContext context,
    AccountProfile profile,
    Future<void> Function() reload,
  ) async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar amigo'),
        content: Text('¿Quieres quitar a ${profile.name} de tus amigos?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return;
    try {
      await widget.client.removeFriend(profile.id);
      if (context.mounted) await reload();
    } on Exception catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_errorText(error, 'No se pudo eliminar al amigo.')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => _SocialList<List<Friend>>(
    active: widget.active,
    fetch: widget.client.friends,
    refreshInterval: const Duration(seconds: 55),
    loadError: 'No se pudieron cargar tus amigos.',
    refreshLabel: 'Actualizar amigos',
    header: FilledButton.tonalIcon(
      onPressed: () => showGlassDialog<void>(
        context: context,
        builder: (_) => _FindFriendDialog(client: widget.client),
      ),
      icon: const Icon(Icons.person_add_alt_1_rounded),
      label: const Text('Agregar amigos'),
    ),
    items: (context, friends, reload) {
      if (friends.isEmpty) {
        return const [
          _SocialEmpty(
            icon: Icons.group_outlined,
            text: 'Aún no tienes amigos. Usa Agregar amigos para empezar.',
          ),
        ];
      }
      return [
        for (final friend in friends) ...[
          GestureDetector(
            onSecondaryTapUp: (details) => unawaited(
              _openFriendMenu(context, friend, details.globalPosition, reload),
            ),
            onLongPressStart: (details) => unawaited(
              _openFriendMenu(context, friend, details.globalPosition, reload),
            ),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                minTileHeight: 54,
                minVerticalPadding: 6,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: AccountAvatar(profile: friend.profile, radius: 18),
                title: _AccountName(profile: friend.profile),
                subtitle: _Presence(presence: friend.presence),
                trailing: _joiningFriend == friend.profile.id
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: 'Conectando con la sala',
                        ),
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
      ];
    },
  );
}

enum _FriendAction { joinRoom, remove }

class FriendRequestsTab extends StatefulWidget {
  const FriendRequestsTab({
    required this.client,
    required this.active,
    required this.fetch,
    super.key,
  });

  final FriendsClient client;
  final bool active;
  final Future<FriendRequests> Function() fetch;

  @override
  State<FriendRequestsTab> createState() => _FriendRequestsTabState();
}

class _FriendRequestsTabState extends State<FriendRequestsTab> {
  final _pending = <String>{};
  final _handled = <String>{};
  int _changeVersion = 0;

  Future<FriendRequests> _fetch() async {
    final version = _changeVersion;
    final data = await widget.fetch();
    if (mounted && version == _changeVersion) _handled.clear();
    return data;
  }

  Future<void> _respond(
    AccountProfile person,
    FriendRequestAction action,
    Future<void> Function() reload,
  ) async {
    if (_pending.contains(person.id) || _handled.contains(person.id)) return;
    setState(() => _pending.add(person.id));
    try {
      await widget.client.respond(person.id, action);
      if (!mounted) return;
      setState(() {
        _changeVersion++;
        _handled.add(person.id);
      });
      final message = switch (action) {
        FriendRequestAction.accept => 'Ahora eres amigo de ${person.name}.',
        FriendRequestAction.decline => 'Solicitud rechazada.',
        FriendRequestAction.cancel => 'Solicitud cancelada.',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      await reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _errorText(error, 'No se pudo actualizar la solicitud.'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _pending.remove(person.id));
    }
  }

  @override
  Widget build(BuildContext context) => _SocialList<FriendRequests>(
    active: widget.active,
    fetch: _fetch,
    refreshInterval: const Duration(seconds: 55),
    loadError: 'No se pudieron cargar las solicitudes.',
    refreshLabel: 'Actualizar solicitudes',
    items: (context, requests, reload) {
      final incoming = requests.incoming.where((p) => !_handled.contains(p.id));
      final outgoing = requests.outgoing.where((p) => !_handled.contains(p.id));
      if (incoming.isEmpty && outgoing.isEmpty) {
        return const [
          _SocialEmpty(
            icon: Icons.inbox_outlined,
            text: 'No tienes solicitudes pendientes.',
          ),
        ];
      }
      return [
        if (incoming.isNotEmpty) ...[
          Text('Recibidas', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final person in incoming) ...[
            _RequestTile(
              profile: person,
              pending: _pending.contains(person.id),
              actions: [
                FilledButton(
                  onPressed: _pending.contains(person.id)
                      ? null
                      : () => unawaited(
                          _respond(person, FriendRequestAction.accept, reload),
                        ),
                  child: const Text('Aceptar'),
                ),
                TextButton(
                  onPressed: _pending.contains(person.id)
                      ? null
                      : () => unawaited(
                          _respond(person, FriendRequestAction.decline, reload),
                        ),
                  child: const Text('Rechazar'),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          if (outgoing.isNotEmpty) const SizedBox(height: 10),
        ],
        if (outgoing.isNotEmpty) ...[
          Text('Enviadas', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final person in outgoing) ...[
            _RequestTile(
              profile: person,
              pending: _pending.contains(person.id),
              actions: [
                TextButton(
                  onPressed: _pending.contains(person.id)
                      ? null
                      : () => unawaited(
                          _respond(person, FriendRequestAction.cancel, reload),
                        ),
                  child: const Text('Cancelar solicitud'),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
        ],
      ];
    },
  );
}

class _SocialList<T> extends StatefulWidget {
  const _SocialList({
    required this.active,
    required this.fetch,
    required this.loadError,
    required this.refreshLabel,
    required this.items,
    this.header,
    this.refreshInterval,
  });

  final bool active;
  final Future<T> Function() fetch;
  final String loadError;
  final String refreshLabel;
  final List<Widget> Function(BuildContext, T, Future<void> Function() reload)
  items;
  final Widget? header;
  final Duration? refreshInterval;

  @override
  State<_SocialList<T>> createState() => _SocialListState<T>();
}

class _SocialListState<T> extends State<_SocialList<T>>
    with WidgetsBindingObserver {
  Timer? _timer;
  Future<void>? _inFlight;
  T? _data;
  String? _error;
  bool _loading = false;

  bool get _foreground => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activate();
  }

  @override
  void didUpdateWidget(_SocialList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _activate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) _activate();
  }

  void _activate() {
    _timer?.cancel();
    _timer = null;
    if (!widget.active || !_foreground) return;
    unawaited(_reload());
    if (widget.refreshInterval case final interval?) {
      _timer = Timer.periodic(interval, (_) {
        if (ModalRoute.of(context)?.isCurrent ?? true) {
          unawaited(_reload(quiet: true));
        }
      });
    }
  }

  Future<void> _reload({bool quiet = false}) =>
      _inFlight ??= _load(quiet: quiet).whenComplete(() => _inFlight = null);

  Future<void> _reloadAfterChange() async {
    // A refresh that began before the write may still return the old list.
    await _inFlight;
    if (mounted) await _reload();
  }

  Future<void> _load({required bool quiet}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final loaded = await widget.fetch();
      if (mounted) {
        setState(() {
          _data = loaded;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && (!quiet || _data == null)) {
        setState(() => _error = _errorText(error, widget.loadError));
      }
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _reload,
    child: ListView(
      padding: accountContentPadding(context),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: widget.header ?? const SizedBox.shrink(),
              ),
            ),
            IconButton(
              onPressed: _loading ? null : () => unawaited(_reload()),
              tooltip: widget.refreshLabel,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_loading) ...[
          const LinearProgressIndicator(semanticsLabel: 'Actualizando'),
          const SizedBox(height: 6),
        ],
        if (_error case final message?)
          _SocialError(message: message, retry: _reload)
        else if (_data case final data?)
          ...widget.items(context, data, _reloadAfterChange),
      ],
    ),
  );
}

class _FindFriendDialog extends StatefulWidget {
  const _FindFriendDialog({required this.client});

  final FriendsClient client;

  @override
  State<_FindFriendDialog> createState() => _FindFriendDialogState();
}

class _FindFriendDialogState extends State<_FindFriendDialog> {
  static const _searchDelay = Duration(milliseconds: 350);
  Timer? _debounce;
  int _revision = 0;
  String _query = '';
  bool _searching = false;
  String? _error;
  String? _notice;
  List<FriendSearchResult> _results = const [];
  final _sending = <String>{};
  final _sent = <String>{};

  void _changeQuery(String raw) {
    _debounce?.cancel();
    final revision = ++_revision;
    final query = raw.trim();
    setState(() {
      _query = query;
      _error = null;
      _notice = null;
      _results = const [];
      _searching = query.runes.length >= 2;
    });
    if (_searching) {
      _debounce = Timer(
        _searchDelay,
        () => unawaited(_search(query, revision)),
      );
    }
  }

  Future<void> _search(String query, int revision) async {
    try {
      final results = await widget.client.search(query);
      if (mounted && revision == _revision) setState(() => _results = results);
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(
          () => _error = _errorText(error, 'No se pudieron buscar amigos.'),
        );
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _searching = false);
    }
  }

  Future<void> _send(AccountProfile profile) async {
    if (_sending.contains(profile.id) || _sent.contains(profile.id)) return;
    setState(() {
      _sending.add(profile.id);
      _notice = null;
    });
    try {
      await widget.client.sendRequest(profile.id);
      if (!mounted) return;
      setState(() {
        _sent.add(profile.id);
        _notice = 'Solicitud enviada a ${profile.name}.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _notice = _errorText(error, 'No se pudo enviar la solicitud.'),
      );
    } finally {
      if (mounted) setState(() => _sending.remove(profile.id));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    child: SizedBox(
      width: 480,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Agregar amigos',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Cerrar',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              autofocus: true,
              maxLength: accountNameLimit,
              keyboardType: TextInputType.name,
              textInputAction: TextInputAction.search,
              onChanged: _changeQuery,
              decoration: const InputDecoration(
                labelText: 'Buscar por nombre',
                prefixIcon: Icon(Icons.search_rounded),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            if (_notice case final notice?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Semantics(liveRegion: true, child: Text(notice)),
              ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 330),
                child: _searchBody(),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _searchBody() {
    if (_searching) {
      return const LinearProgressIndicator(semanticsLabel: 'Buscando');
    }
    if (_error case final message?) {
      return SingleChildScrollView(
        child: _SocialError(
          message: message,
          retry: () async => _changeQuery(_query),
        ),
      );
    }
    if (_results.isEmpty) {
      return SingleChildScrollView(
        child: Text(
          _query.runes.length < 2
              ? 'Escribe al menos dos caracteres.'
              : 'No encontramos usuarios con ese nombre.',
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      itemCount: _results.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) => _result(_results[index]),
    );
  }

  Widget _result(FriendSearchResult item) {
    final profile = item.profile;
    final relationship = _sent.contains(profile.id)
        ? FriendRelation.outgoing
        : item.relation;
    final caption = switch (relationship) {
      FriendRelation.friend => 'Ya son amigos',
      FriendRelation.incoming => 'Solicitud recibida',
      FriendRelation.outgoing => 'Solicitud enviada',
      FriendRelation.none => null,
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: AccountAvatar(profile: profile),
      title: _AccountName(profile: profile),
      subtitle: caption == null ? null : Text(caption),
      trailing: relationship == FriendRelation.none
          ? IconButton.filledTonal(
              tooltip: 'Enviar solicitud a ${profile.name}',
              onPressed: _sending.contains(profile.id)
                  ? null
                  : () => unawaited(_send(profile)),
              icon: const Icon(Icons.person_add_alt_1_rounded),
            )
          : null,
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({
    required this.profile,
    required this.pending,
    required this.actions,
  });

  final AccountProfile profile;
  final bool pending;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final identity = Row(
      children: [
        AccountAvatar(profile: profile, radius: 18),
        const SizedBox(width: 10),
        Expanded(child: _AccountName(profile: profile)),
      ],
    );
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      children: actions,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (constraints.maxWidth >= 460)
                Row(
                  children: [
                    Expanded(child: identity),
                    const SizedBox(width: 12),
                    Expanded(child: buttons),
                  ],
                )
              else ...[
                identity,
                buttons,
              ],
              if (pending) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountName extends StatelessWidget {
  const _AccountName({required this.profile});

  final AccountProfile profile;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(profile.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      if (profile.tier == AccountTier.premium) ...[
        const SizedBox(width: 6),
        const Icon(
          Icons.verified_rounded,
          size: 16,
          color: Color(0xFF288BEA),
          semanticLabel: 'Premium',
        ),
      ],
    ],
  );
}

class _Presence extends StatelessWidget {
  const _Presence({required this.presence});

  final FriendPresence presence;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (presence) {
      FriendPresence.online =>
        colors.brightness == Brightness.dark
            ? const Color(0xFF86D8A5)
            : const Color(0xFF1E7750),
      FriendPresence.inRoom => colors.primary,
      FriendPresence.offline => colors.outline,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 8, color: color),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            presence.label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _SocialEmpty extends StatelessWidget {
  const _SocialEmpty({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _SocialError extends StatelessWidget {
  const _SocialError({required this.message, required this.retry});

  final String message;
  final Future<void> Function() retry;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      TextButton(
        onPressed: () => unawaited(retry()),
        child: const Text('Reintentar'),
      ),
    ],
  );
}

String _errorText(Object error, String fallback) =>
    error is FriendsException ? error.message : fallback;
