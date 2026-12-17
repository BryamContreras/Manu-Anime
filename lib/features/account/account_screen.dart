import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../appearance/glass_popups.dart';
import 'account_avatar.dart';
import 'account_avatar_image.dart';
import 'account_session.dart';
import 'friends_client.dart';
import 'social_tabs.dart';

export 'account_avatar.dart' show AccountAvatar;

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.session, this.friendsClient});

  final AccountSession? session;
  final FriendsClient? friendsClient;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen>
    with SingleTickerProviderStateMixin {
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
  bool _startedSignIn = false;
  bool _choosingPhoto = false;
  String? _photoError;

  @override
  void initState() {
    super.initState();
    unawaited(_session.restore());
  }

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) {
      _ownedFriends?.close();
      _ownedFriends = null;
      unawaited(_session.restore());
    }
  }

  @override
  void dispose() {
    if (_startedSignIn && _session.status == AccountStatus.signingIn) {
      // AccountSession can also be heard by widgets outside this route.
      final session = _session;
      scheduleMicrotask(session.cancelSignIn);
    }
    _tabs.dispose();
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
        isScrollable: true,
        tabAlignment: TabAlignment.center,
        tabs: const [
          Tab(text: 'Perfil'),
          Tab(text: 'Amigos'),
          Tab(text: 'Solicitudes'),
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
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: AccountAvatar(profile: profile, radius: 44)),
                  const SizedBox(height: 18),
                  Text(
                    profile?.name ?? 'Tu perfil en Manu Anime',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  if (profile != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Plan ${profile.tier.label}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    profile == null
                        ? 'Entra con Google para usar tu nombre y foto en las salas.'
                        : 'Tu nombre y foto se muestran a los participantes de tus salas.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 20),
                  if (profile != null) ...[
                    OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () => unawaited(_editName(profile)),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Editar nombre'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () => unawaited(_choosePhoto()),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('Cambiar foto'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: saving ? null : () => unawaited(_signOut()),
                      child: const Text('Cerrar sesión'),
                    ),
                  ] else if (signingIn) ...[
                    const Text('Completa el inicio de sesión en tu navegador.'),
                    TextButton(
                      onPressed: _session.cancelSignIn,
                      child: const Text('Cancelar'),
                    ),
                  ] else if (!restoring) ...[
                    FilledButton(
                      onPressed: saving ? null : () => unawaited(_signIn()),
                      child: const Text('Continuar con Google'),
                    ),
                  ],
                  if (restoring || signingIn || saving) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(
                      semanticsLabel: 'Cargando la cuenta',
                    ),
                  ],
                  if (message != null) ...[
                    const SizedBox(height: 14),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ],
              ),
            ),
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
