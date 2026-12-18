import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../appearance/glass_popups.dart';
import 'account_avatar.dart';
import 'account_avatar_image.dart';
import 'account_session.dart';
import 'friends_client.dart';
import 'request_count_badge.dart';
import 'social_tabs.dart';

export 'account_avatar.dart' show AccountAvatar;

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    this.session,
    this.friendsClient,
    this.onJoinFriend,
  });

  final AccountSession? session;
  final FriendsClient? friendsClient;
  final Future<void> Function(Friend friend)? onJoinFriend;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static final _vipDonationPage = Uri.https('ko-fi.com', '/soybryam06c');
  static const _imageFiles = XTypeGroup(
    label: 'Imágenes',
    extensions: ['png', 'jpg', 'jpeg', 'webp'],
    mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
    uniformTypeIdentifiers: [
      'public.png',
      'public.jpeg',
      'org.webmproject.webp',
    ],
  );

  AccountSession get _session => widget.session ?? AccountSession.instance;
  FriendsClient? _ownedFriends;
  FriendsClient get _friends =>
      widget.friendsClient ?? (_ownedFriends ??= FriendsClient(_session));
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _incomingRequests = ValueNotifier<int>(0);
  Future<FriendRequests>? _requestsInFlight;
  String? _requestsAccountId;
  bool _startedSignIn = false;
  bool _choosingPhoto = false;
  String? _photoError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_syncRequestBadge);
    _syncRequestBadge();
    unawaited(_session.restore());
  }

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = widget.session != oldWidget.session;
    if (sessionChanged) {
      (oldWidget.session ?? AccountSession.instance).removeListener(
        _syncRequestBadge,
      );
      _session.addListener(_syncRequestBadge);
    }
    if (sessionChanged || widget.friendsClient != oldWidget.friendsClient) {
      _ownedFriends?.close();
      _ownedFriends = null;
      _requestsAccountId = null;
      _requestsInFlight = null;
      _incomingRequests.value = 0;
      _syncRequestBadge();
    }
    if (sessionChanged) unawaited(_session.restore());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _requestsAccountId != null) {
      unawaited(_refreshRequestBadge());
    }
  }

  void _syncRequestBadge() {
    final accountId = _session.status == AccountStatus.signedIn
        ? _session.profile?.id
        : null;
    if (_requestsAccountId == accountId) return;
    _requestsAccountId = accountId;
    _requestsInFlight = null;
    _incomingRequests.value = 0;
    if (accountId != null) unawaited(_refreshRequestBadge());
  }

  Future<void> _refreshRequestBadge() async {
    try {
      await _loadFriendRequests();
    } on Exception {
      // The requests tab displays errors when opened or refreshed.
    }
  }

  Future<FriendRequests> _loadFriendRequests() {
    if (_requestsInFlight case final pending?) return pending;
    final client = _friends;
    final accountId = _requestsAccountId;
    late final Future<FriendRequests> pending;
    pending = client
        .requests()
        .then((requests) {
          if (mounted &&
              accountId == _requestsAccountId &&
              identical(_requestsInFlight, pending)) {
            _incomingRequests.value = requests.incoming.length;
          }
          return requests;
        })
        .whenComplete(() {
          if (identical(_requestsInFlight, pending)) _requestsInFlight = null;
        });
    return _requestsInFlight = pending;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_syncRequestBadge);
    if (_startedSignIn && _session.status == AccountStatus.signingIn) {
      // AccountSession can also be heard by widgets outside this route.
      final session = _session;
      scheduleMicrotask(session.cancelSignIn);
    }
    _tabs.dispose();
    _incomingRequests.dispose();
    _ownedFriends?.close();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() => _photoError = null);
    _startedSignIn = true;
    try {
      await _session.signIn();
    } finally {
      _startedSignIn = false;
    }
  }

  Future<void> _signOut() async {
    setState(() => _photoError = null);
    await _session.signOut();
  }

  Future<void> _showPremiumBenefits() async {
    final openDonationPage = await showGlassDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Premium VIP'),
        scrollable: true,
        constraints: const BoxConstraints(maxWidth: 460),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (icon, benefit) in const [
              (Icons.verified_outlined, 'Cuenta Verificada'),
              (Icons.play_circle_outline_rounded, 'Ver sin anuncios'),
              (Icons.meeting_room_outlined, 'Crear salas personalizadas'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: Theme.of(dialogContext).colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(benefit)),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            const Text(
              'Realiza una donación y escribe el nombre y el correo de tu cuenta.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cerrar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Obtener VIP'),
          ),
        ],
      ),
    );
    if (!mounted || openDonationPage != true) return;
    try {
      if (await launchUrl(
        _vipDonationPage,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // A browser might not be available on the device.
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No se pudo abrir Ko-fi.')));
    }
  }

  Future<void> _editName(AccountProfile profile) async {
    final result = await showGlassDialog<String>(
      context: context,
      builder: (_) => _NameDialog(name: profile.name),
    );
    if (!mounted || result == null || result == profile.name) return;
    setState(() => _photoError = null);
    await _session.updateName(result);
  }

  Future<void> _choosePhoto() async {
    if (_choosingPhoto || _session.saving) return;
    setState(() {
      _choosingPhoto = true;
      _photoError = null;
    });
    try {
      final file = await openFile(acceptedTypeGroups: [_imageFiles]);
      if (file == null || !mounted) return;
      if (await file.length() > accountAvatarSourceLimit) {
        if (mounted) {
          setState(() => _photoError = 'Elige una imagen de hasta 8 MB.');
        }
        return;
      }
      final image = await prepareAccountAvatar(await file.readAsBytes());
      if (mounted) await _session.uploadAvatar(image);
    } catch (_) {
      if (mounted) {
        setState(
          () => _photoError =
              'No se pudo abrir esa imagen. Elige una foto PNG, JPEG o WebP.',
        );
      }
    } finally {
      if (mounted) setState(() => _choosingPhoto = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Mi cuenta'),
      bottom: TabBar(
        controller: _tabs,
        tabAlignment: TabAlignment.fill,
        indicatorSize: TabBarIndicatorSize.tab,
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        tabs: [
          const Tab(text: 'Perfil'),
          const Tab(text: 'Amigos'),
          Tab(
            child: ValueListenableBuilder<int>(
              valueListenable: _incomingRequests,
              builder: (context, count, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Solicitudes'),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 6),
                    RequestCountBadge(count: count),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    body: ListenableBuilder(
      listenable: Listenable.merge([_session, _tabs]),
      builder: (context, _) {
        final profile = _session.profile;
        final restoring = _session.status == AccountStatus.restoring;
        final signedIn =
            _session.status == AccountStatus.signedIn && profile != null;
        return TabBarView(
          controller: _tabs,
          children: [
            _profileTab(context, profile),
            if (signedIn)
              FriendsTab(
                key: ValueKey(('friends', profile.id, _friends)),
                client: _friends,
                active: _tabs.index == 1,
                onJoinRoom: widget.onJoinFriend,
              )
            else
              SocialAccessRequired(
                restoring: restoring,
                openProfile: () => _tabs.animateTo(0),
              ),
            if (signedIn)
              FriendRequestsTab(
                key: ValueKey(('requests', profile.id, _friends)),
                client: _friends,
                active: _tabs.index == 2,
                fetch: _loadFriendRequests,
              )
            else
              SocialAccessRequired(
                restoring: restoring,
                openProfile: () => _tabs.animateTo(0),
              ),
          ],
        );
      },
    ),
  );

  Widget _profileTab(BuildContext context, AccountProfile? profile) {
    final theme = Theme.of(context);
    final restoring = _session.status == AccountStatus.restoring;
    final signingIn = _session.status == AccountStatus.signingIn;
    final saving = _session.saving || _choosingPhoto;
    final message = _photoError ?? _session.message;
    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccountAvatar(profile: profile, radius: 30),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile?.name ?? 'Tu perfil en Manu Anime',
                style: theme.textTheme.titleLarge,
              ),
              if (profile != null) ...[
                const SizedBox(height: 3),
                Text(
                  'Plan ${profile.tier.label}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
                if (profile.tier == AccountTier.standard) ...[
                  const SizedBox(height: 4),
                  FilledButton.tonalIcon(
                    onPressed: _showPremiumBenefits,
                    icon: const Icon(Icons.workspace_premium_outlined),
                    label: const Text('Obtener Premium VIP'),
                  ),
                ],
              ],
              const SizedBox(height: 4),
              Text(
                profile != null
                    ? 'Tu nombre y foto se muestran a los participantes de tus salas.'
                    : signingIn
                    ? 'Completa el inicio de sesión en tu navegador.'
                    : 'Entra con Google para usar tu nombre y foto en las salas.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final buttons = <Widget>[
      if (profile != null) ...[
        OutlinedButton.icon(
          onPressed: saving ? null : () => unawaited(_editName(profile)),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Editar nombre'),
        ),
        OutlinedButton.icon(
          onPressed: saving ? null : () => unawaited(_choosePhoto()),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Cambiar foto'),
        ),
        TextButton(
          onPressed: saving ? null : () => unawaited(_signOut()),
          child: const Text('Cerrar sesión'),
        ),
      ] else if (signingIn)
        TextButton(
          onPressed: _session.cancelSignIn,
          child: const Text('Cancelar'),
        )
      else if (!restoring)
        FilledButton(
          onPressed: saving ? null : () => unawaited(_signIn()),
          child: const Text('Continuar con Google'),
        ),
    ];
    return SingleChildScrollView(
      padding: accountContentPadding(context),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final inline = constraints.maxWidth >= 720;
              final actions = Wrap(
                alignment: inline ? WrapAlignment.end : WrapAlignment.start,
                spacing: 8,
                children: buttons,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (inline && buttons.isNotEmpty)
                    Row(
                      children: [
                        Expanded(child: identity),
                        const SizedBox(width: 16),
                        Expanded(child: actions),
                      ],
                    )
                  else ...[
                    identity,
                    if (buttons.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      actions,
                    ],
                  ],
                  if (restoring || signingIn || saving) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(
                      semanticsLabel: 'Cargando la cuenta',
                    ),
                  ],
                  if (message != null) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.currentState?.validate() == true) {
      Navigator.pop(context, _name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Editar nombre'),
    scrollable: true,
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _name,
        autofocus: true,
        maxLength: accountNameLimit,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(labelText: 'Nombre para mostrar'),
        validator: (value) =>
            (value?.trim().isEmpty ?? true) ? 'Escribe un nombre.' : null,
        onFieldSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _save, child: const Text('Guardar')),
    ],
  );
}
