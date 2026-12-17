import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../account/account_session.dart';
import '../account/friends_client.dart';
import '../appearance/glass_popups.dart';
import 'room_chat_text.dart';
import 'room_client.dart';

Future<RoomSession?> showJoinRoomDialog(
  BuildContext context, {
  required Future<RoomSession> Function(String name, String code) join,
  required String authenticatedName,
  FriendsClient? invitations,
}) => showGlassDialog<RoomSession>(
  context: context,
  builder: (context) => _AccessDialog(
    joining: true,
    connect: join,
    authenticatedName: authenticatedName,
    invitations: invitations,
  ),
);

Future<RoomSession?> showCreateRoomDialog(
  BuildContext context, {
  required Future<RoomSession> Function(String name) create,
  String? authenticatedName,
}) => showGlassDialog<RoomSession>(
  context: context,
  builder: (context) => _AccessDialog(
    joining: false,
    connect: (name, _) => create(name),
    authenticatedName: authenticatedName,
  ),
);

Future<Uri?> showRoomEndpointDialog(
  BuildContext context, {
  String? initialUrl,
}) => showGlassDialog<Uri>(
  context: context,
  builder: (context) => _EndpointDialog(initialUrl: initialUrl),
);

Future<void> showRoomPanel(
  BuildContext context,
  RoomSession session, {
  VoidCallback? onLeave,
  VoidCallback? onChangeEpisode,
}) {
  final panel = _RoomPanel(
    session: session,
    onLeave: onLeave,
    onChangeEpisode: onChangeEpisode,
  );
  if (MediaQuery.sizeOf(context).width >= 760) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black38,
      pageBuilder: (context, animation, secondaryAnimation) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(width: 410, height: double.infinity, child: panel),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black26,
    clipBehavior: Clip.antiAlias,
    builder: (context) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: FractionallySizedBox(
          heightFactor: keyboard > 0 ? 1 : .84,
          child: SafeArea(top: false, child: panel),
        ),
      );
    },
  );
}

class RoomChatPanel extends StatelessWidget {
  const RoomChatPanel({
    super.key,
    required this.session,
    this.onLeave,
    this.onChangeEpisode,
  });

  final RoomSession session;
  final VoidCallback? onLeave;
  final VoidCallback? onChangeEpisode;

  @override
  Widget build(BuildContext context) => _RoomPanel(
    session: session,
    onLeave: onLeave,
    onChangeEpisode: onChangeEpisode,
    embedded: true,
  );
}

class _AccessDialog extends StatefulWidget {
  const _AccessDialog({
    required this.joining,
    required this.connect,
    this.authenticatedName,
    this.invitations,
  });

  final bool joining;
  final Future<RoomSession> Function(String name, String code) connect;
  final String? authenticatedName;
  final FriendsClient? invitations;

  @override
  State<_AccessDialog> createState() => _AccessDialogState();
}

enum _JoinSection { code, requests }

class _AccessDialogState extends State<_AccessDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _code = TextEditingController();
  _JoinSection _section = _JoinSection.code;
  Future<List<RoomInvitation>>? _invitations;
  final _dismissed = <String>{};
  bool _connecting = false;
  String? _dismissing;
  String? _error;

  bool get _busy => _connecting || _dismissing != null;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  void _selectSection(_JoinSection section) {
    if (_busy || section == _section) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _section = section;
      _error = null;
      if (section == _JoinSection.requests) {
        _invitations = widget.invitations?.roomInvitations();
      }
    });
  }

  Future<void> _submit() async {
    if (_busy || _form.currentState?.validate() != true) return;
    await _connect(
      widget.authenticatedName ?? _name.text.trim(),
      normalizeRoomCode(_code.text),
    );
  }

  Future<void> _connect(
    String name,
    String code, {
    String? invitationId,
  }) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final session = await widget.connect(name, code);
      if (invitationId != null) {
        try {
          await widget.invitations!
              .dismissRoomInvitation(invitationId)
              .timeout(const Duration(seconds: 2));
        } on Exception {
          // A failure to clear the invitation must not undo a successful join.
        }
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, session);
        return;
      }
      try {
        await session.leave();
      } finally {
        session.dispose();
      }
    } on RoomException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'No se pudo conectar con el servicio de salas.',
        );
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _dismiss(String id) async {
    if (_busy) return;
    setState(() {
      _dismissing = id;
      _error = null;
    });
    try {
      await widget.invitations!.dismissRoomInvitation(id);
      if (mounted) setState(() => _dismissed.add(id));
    } on FriendsException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() => _error = 'No se pudo rechazar la invitación.');
      }
    } finally {
      if (mounted) setState(() => _dismissing = null);
    }
  }

  Widget _requestsPanel() {
    final client = widget.invitations;
    final name = widget.authenticatedName;
    if (client == null || name == null) {
      return const Text('No se pudieron cargar las invitaciones.');
    }
    return FutureBuilder<List<RoomInvitation>>(
      future: _invitations,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator(
            semanticsLabel: 'Cargando invitaciones',
          );
        }
        if (snapshot.hasError) {
          final error = snapshot.error;
          return _RoomFeedback(
            error is FriendsException
                ? error.message
                : 'No se pudieron cargar las invitaciones.',
          );
        }
        final incoming = [
          for (final invite in snapshot.data ?? const <RoomInvitation>[])
            if (!_dismissed.contains(invite.id)) invite,
        ];
        if (incoming.isEmpty) {
          return const Text('No tienes invitaciones de sala pendientes.');
        }
        final maxHeight = (MediaQuery.sizeOf(context).height * .44).clamp(
          120.0,
          340.0,
        );
        return SizedBox(
          height: (incoming.length * 116.0).clamp(100.0, maxHeight),
          child: ListView.separated(
            primary: false,
            padding: EdgeInsets.zero,
            itemCount: incoming.length,
            separatorBuilder: (_, _) => const Divider(height: 16),
            itemBuilder: (context, index) {
              final invite = incoming[index];
              return Column(
                key: ValueKey(invite.id),
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: _RoomAvatar(
                      name: invite.inviter.name,
                      avatarUrl: invite.inviter.avatarUrl,
                      size: 36,
                    ),
                    title: Text(invite.inviter.name),
                  ),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_dismiss(invite.id)),
                        child: const Text('Rechazar'),
                      ),
                      FilledButton.tonal(
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                _connect(
                                  name,
                                  invite.roomCode,
                                  invitationId: invite.id,
                                ),
                              ),
                        child: const Text('Unirme'),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.joining ? 'Unirse a una sala' : 'Crear sala privada';
    final showingCode = _section == _JoinSection.code;
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.joining) ...[
                SegmentedButton<_JoinSection>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: _JoinSection.code,
                      label: Text('Código'),
                    ),
                    ButtonSegment(
                      value: _JoinSection.requests,
                      label: Text('Solicitudes'),
                    ),
                  ],
                  selected: {_section},
                  onSelectionChanged: _busy
                      ? null
                      : (sections) => _selectSection(sections.single),
                ),
                const SizedBox(height: 18),
              ],
              if (!showingCode) _requestsPanel(),
              if (widget.joining && showingCode) ...[
                TextFormField(
                  controller: _code,
                  enabled: !_connecting,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  onFieldSubmitted: (_) => unawaited(_submit()),
                  decoration: const InputDecoration(
                    labelText: 'Código de la sala',
                    helperText: '8 letras o números',
                  ),
                  validator: (value) => isRoomCode(value ?? '')
                      ? null
                      : 'Introduce un código válido de 8 caracteres.',
                ),
                const SizedBox(height: 12),
              ],
              if (showingCode && widget.authenticatedName != null)
                Text(
                  widget.joining
                      ? 'Entrarás como ${widget.authenticatedName}.'
                      : 'Crearás la sala como ${widget.authenticatedName}.',
                )
              else if (showingCode)
                TextFormField(
                  controller: _name,
                  enabled: !_connecting,
                  autofocus: !widget.joining,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.done,
                  maxLength: roomNameLimit,
                  decoration: const InputDecoration(labelText: 'Tu nombre'),
                  validator: (value) {
                    final name = value?.trim() ?? '';
                    if (name.isEmpty) return 'Escribe un nombre para el chat.';
                    if (name.runes.length > roomNameLimit) {
                      return 'Usa un máximo de $roomNameLimit caracteres.';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) => unawaited(_submit()),
                ),
              if (_connecting) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(semanticsLabel: 'Conectando'),
                const SizedBox(height: 8),
                const Text('Conectando con el servicio de salas…'),
              ],
              if (_dismissing != null)
                const LinearProgressIndicator(
                  semanticsLabel: 'Rechazando invitación',
                ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _RoomFeedback(error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        if (showingCode)
          FilledButton(
            onPressed: _busy ? null : () => unawaited(_submit()),
            child: Text(widget.joining ? 'Unirme' : 'Crear sala'),
          )
        else if (widget.invitations case final client?)
          TextButton.icon(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _error = null;
                    _invitations = client.roomInvitations();
                  }),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Actualizar'),
          ),
      ],
    );
  }
}

class _InviteFriendsDialog extends StatefulWidget {
  const _InviteFriendsDialog({required this.session, required this.social});

  final RoomSession session;
  final FriendsClient social;

  @override
  State<_InviteFriendsDialog> createState() => _InviteFriendsDialogState();
}

class _InviteFriendsDialogState extends State<_InviteFriendsDialog> {
  late Future<List<Friend>> _friends = widget.social.friends();
  final _invited = <String>{};
  String? _sending;
  String? _error;

  Future<void> _invite(Friend friend) async {
    final friendId = friend.profile.id;
    if (_sending != null || !widget.session.canInviteFriends) return;
    setState(() {
      _sending = friendId;
      _error = null;
    });
    try {
      await widget.social.inviteToRoom(friendId, widget.session.code);
      if (mounted) setState(() => _invited.add(friendId));
    } on FriendsException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() => _error = 'No se pudo enviar la invitación.');
      }
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Invitar amigos'),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: FutureBuilder<List<Friend>>(
        future: _friends,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator(
              semanticsLabel: 'Cargando amigos',
            );
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RoomFeedback(
                  error is FriendsException
                      ? error.message
                      : 'No se pudo cargar la lista de amigos.',
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _friends = widget.social.friends()),
                  child: const Text('Reintentar'),
                ),
              ],
            );
          }
          final friends = snapshot.data ?? const <Friend>[];
          if (friends.isEmpty) return const Text('Todavía no tienes amigos.');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: (friends.length * 76.0).clamp(
                  76.0,
                  (MediaQuery.sizeOf(context).height * .52).clamp(120.0, 380.0),
                ),
                child: ListenableBuilder(
                  listenable: widget.session,
                  builder: (context, _) => ListView.separated(
                    padding: EdgeInsets.zero,
                    primary: false,
                    itemCount: friends.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final friend = friends[index];
                      final profile = friend.profile;
                      final invited = _invited.contains(profile.id);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: _RoomAvatar(
                          name: profile.name,
                          avatarUrl: profile.avatarUrl,
                          size: 36,
                        ),
                        title: Text(
                          profile.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(friend.presence.label),
                        trailing: _sending == profile.id
                            ? const SizedBox.square(
                                dimension: 19,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : TextButton(
                                onPressed:
                                    invited ||
                                        _sending != null ||
                                        !widget.session.canInviteFriends
                                    ? null
                                    : () => unawaited(_invite(friend)),
                                child: Text(invited ? 'Enviada' : 'Invitar'),
                              ),
                      );
                    },
                  ),
                ),
              ),
              if (_error case final error?) _RoomFeedback(error),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cerrar'),
      ),
    ],
  );
}

class _EndpointDialog extends StatefulWidget {
  const _EndpointDialog({this.initialUrl});

  final String? initialUrl;

  @override
  State<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends State<_EndpointDialog> {
  final _form = GlobalKey<FormState>();
  late final _url = TextEditingController(text: widget.initialUrl);

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState?.validate() == true) {
      Navigator.pop(context, parseRoomEndpoint(_url.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Servicio de salas'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: TextFormField(
          controller: _url,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Dirección pública del servicio',
            hintText: 'https://…',
          ),
          validator: (value) => parseRoomEndpoint(value ?? '') == null
              ? 'Introduce la dirección pública HTTPS o WSS.'
              : null,
          onFieldSubmitted: (_) => _submit(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Guardar')),
    ],
  );
}

class _RoomPanel extends StatefulWidget {
  const _RoomPanel({
    required this.session,
    this.onLeave,
    this.onChangeEpisode,
    this.embedded = false,
  });

  final RoomSession session;
  final VoidCallback? onLeave;
  final VoidCallback? onChangeEpisode;
  final bool embedded;

  @override
  State<_RoomPanel> createState() => _RoomPanelState();
}

enum _RoomAction { copy, changeEpisode, leave }

enum _ParticipantAction {
  promote('Hacer anfitrión', Icons.stars_rounded),
  kick('Expulsar de la sala', Icons.person_remove_rounded),
  ban('Banear de la sala', Icons.block_rounded);

  const _ParticipantAction(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _RoomPanelState extends State<_RoomPanel> {
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  String? _feedback;
  RoomChatQuote? _replyTo;

  @override
  void didUpdateWidget(covariant _RoomPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _replyTo = null;
      _composer.clear();
    }
  }

  @override
  void dispose() {
    _composer.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    if (!widget.session.isHost ||
        widget.session.status == RoomConnectionStatus.ended) {
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: widget.session.code));
      if (mounted) setState(() => _feedback = 'Código copiado');
    } catch (_) {
      if (mounted) setState(() => _feedback = 'No se pudo copiar el código.');
    }
  }

  Future<void> _showParticipants() async {
    final session = widget.session;
    await showGlassDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: ListenableBuilder(
          listenable: session,
          builder: (context, _) => Row(
            children: [
              const Icon(Icons.groups_rounded),
              const SizedBox(width: 10),
              Expanded(child: Text('Participantes (${session.members})')),
            ],
          ),
        ),
        content: SizedBox(
          width: 380,
          height: (MediaQuery.sizeOf(context).height * .55)
              .clamp(180.0, 420.0)
              .toDouble(),
          child: ListenableBuilder(
            listenable: session,
            builder: (context, _) {
              final participants = session.participants;
              if (participants.isEmpty) {
                return const Center(
                  child: Text('No hay participantes conectados.'),
                );
              }
              return ListView.separated(
                itemCount: participants.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) =>
                    _participantTile(session, participants[index]),
              );
            },
          ),
        ),
        actions: [
          ListenableBuilder(
            listenable: session,
            builder: (context, _) => session.canInviteFriends
                ? FilledButton.tonalIcon(
                    onPressed: () => unawaited(_showFriendPicker(context)),
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: const Text('Invitar amigos'),
                  )
                : const SizedBox.shrink(),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showFriendPicker(BuildContext context) async {
    final session = widget.session;
    if (!session.canInviteFriends) return;
    final social = FriendsClient(AccountSession.instance);
    try {
      await showGlassDialog<void>(
        context: context,
        builder: (context) =>
            _InviteFriendsDialog(session: session, social: social),
      );
    } finally {
      social.close();
    }
  }

  Widget _participantTile(RoomSession session, RoomParticipant participant) {
    final isSelf = participant.id == session.participantId;
    final labels = [
      if (participant.isHost) 'Anfitrión',
      if (isSelf) 'Tú',
      if (participant.premium)
        'Premium'
      else if (participant.authenticated)
        'Estándar'
      else
        'Invitado',
    ];
    return ListTile(
      leading: _RoomAvatar(
        name: participant.name,
        avatarUrl: participant.avatarUrl,
        size: 36,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              participant.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (participant.countryCode case final country?) ...[
            const SizedBox(width: 5),
            _RoomCountryFlag(countryCode: country),
          ],
          if (participant.authenticated) ...[
            const SizedBox(width: 5),
            _AccountCheck(premium: participant.premium),
          ],
        ],
      ),
      subtitle: Text(labels.join(' · ')),
      trailing: session.isHost && !isSelf && session.connected
          ? GlassPopupMenuButton<_ParticipantAction>(
              tooltip: 'Administrar participante',
              onSelected: (action) => unawaited(
                _confirmParticipantAction(session, participant, action),
              ),
              itemBuilder: (_) => _participantMenu(participant),
            )
          : participant.isHost
          ? const Icon(Icons.stars_rounded)
          : null,
    );
  }

  List<_ParticipantAction> _participantActions(RoomParticipant participant) => [
    _ParticipantAction.promote,
    _ParticipantAction.kick,
    if (participant.authenticated) _ParticipantAction.ban,
  ];

  List<PopupMenuEntry<_ParticipantAction>> _participantMenu(
    RoomParticipant participant,
  ) => [
    for (final action in _participantActions(participant))
      PopupMenuItem(value: action, child: Text(action.label)),
  ];

  Future<void> _showMessageActions(
    RoomSession session,
    RoomChatMessage message, {
    Offset? globalPosition,
  }) async {
    if (!session.connected) return;
    final participant =
        session.isHost && message.senderId != session.participantId
        ? session.participants
              .where((item) => item.id == message.senderId)
              .firstOrNull
        : null;
    final choices = [
      (
        label: 'Responder',
        icon: Icons.reply_rounded,
        run: () {
          setState(() {
            _replyTo = RoomChatQuote(
              id: message.id,
              name: message.name,
              text: message.text,
            );
          });
          _composerFocus.requestFocus();
        },
      ),
      if (participant != null)
        for (final action in _participantActions(participant))
          (
            label: action.label,
            icon: action.icon,
            run: () => unawaited(
              _confirmParticipantAction(session, participant, action),
            ),
          ),
    ];
    final VoidCallback? run;
    if (globalPosition case final position?) {
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final local = overlay.globalToLocal(position);
      run = await showGlassMenu<VoidCallback>(
        context: context,
        position: RelativeRect.fromLTRB(
          local.dx,
          local.dy,
          overlay.size.width - local.dx,
          overlay.size.height - local.dy,
        ),
        items: [
          for (final choice in choices)
            PopupMenuItem(
              value: choice.run,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(choice.icon, size: 20),
                  const SizedBox(width: 10),
                  Flexible(child: Text(choice.label)),
                ],
              ),
            ),
        ],
      );
    } else {
      run = await showGlassBottomSheet<VoidCallback>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: _RoomAvatar(
                  name: message.name,
                  avatarUrl: message.avatarUrl,
                ),
                title: Text(message.name),
                subtitle: Text(
                  message.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              for (final choice in choices)
                ListTile(
                  leading: Icon(choice.icon),
                  title: Text(choice.label),
                  onTap: () => Navigator.pop(context, choice.run),
                ),
            ],
          ),
        ),
      );
    }
    if (mounted && widget.session == session && session.connected) {
      run?.call();
    }
  }

  Future<void> _confirmParticipantAction(
    RoomSession session,
    RoomParticipant participant,
    _ParticipantAction action,
  ) async {
    if (!session.isHost ||
        !session.connected ||
        participant.id == session.participantId) {
      return;
    }
    final (title, message, confirm) = switch (action) {
      _ParticipantAction.promote => (
        'Transferir el anfitrión',
        '${participant.name} pasará a controlar la reproducción y la sala.',
        'Transferir',
      ),
      _ParticipantAction.kick => (
        'Expulsar participante',
        '¿Quieres expulsar a ${participant.name} de esta sala?',
        'Expulsar',
      ),
      _ParticipantAction.ban => (
        'Banear participante',
        '${participant.name} perderá el acceso a esta sala hasta que se cierre, incluso si recibe otra invitación.',
        'Banear',
      ),
    };
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !session.isHost) return;
    switch (action) {
      case _ParticipantAction.promote:
        session.makeHost(participant.id);
      case _ParticipantAction.kick:
        session.kickParticipant(participant.id);
      case _ParticipantAction.ban:
        session.banParticipant(participant.id);
    }
  }

  void _send() {
    final text = _composer.text.trim();
    if (!widget.session.connected || text.isEmpty) return;
    if (text.runes.length > roomChatLimit) {
      setState(
        () => _feedback = 'El mensaje admite hasta $roomChatLimit caracteres.',
      );
      return;
    }
    try {
      widget.session.sendChat(text, replyToId: _replyTo?.id);
      _composer.clear();
      if (_replyTo != null || _feedback != null) {
        setState(() {
          _replyTo = null;
          _feedback = null;
        });
      }
    } on RoomException catch (error) {
      setState(() => _feedback = error.message);
    }
  }

  Future<void> _leave() async {
    final session = widget.session;
    if (session.isHost && session.status != RoomConnectionStatus.ended) {
      final confirmed = await showGlassDialog<bool>(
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
      );
      if (!mounted || confirmed != true) return;
    }
    if (!widget.embedded) Navigator.pop(context);
    if (widget.onLeave case final leave?) {
      leave();
    } else {
      await session.leave();
    }
  }

  void _changeEpisode() {
    if (!widget.embedded) Navigator.pop(context);
    widget.onChangeEpisode?.call();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: colors.surface.withValues(alpha: .76),
          child: ListenableBuilder(
            listenable: session,
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxHeight < 400;
                final short = constraints.maxHeight < 220;
                final ended = session.status == RoomConnectionStatus.ended;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(16, short ? 4 : 12, 8, 8),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  colors.primary,
                                  colors.primary.withValues(alpha: .68),
                                ],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: colors.primary.withValues(alpha: .22),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Icon(
                              Icons.groups_rounded,
                              size: 20,
                              color: colors.onPrimary,
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  compact && session.isHost && !ended
                                      ? 'Sala ${session.code}'
                                      : 'Sala privada',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -.2,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (!short)
                                  Text(
                                    'Chat y reproducción sincronizados',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      letterSpacing: .2,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (compact && session.participants.isNotEmpty)
                            _ParticipantStack(
                              participants: session.participants,
                              onPressed: _showParticipants,
                            ),
                          if (compact) _actions(session, ended: ended),
                          if (!widget.embedded) const CloseButton(),
                        ],
                      ),
                    ),
                    if (!compact) _roomDetails(context, session, ended: ended),
                    if (compact &&
                        !short &&
                        (!session.connected || !session.hostConnected))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
                        child: _statusText(context, session),
                      ),
                    const Divider(height: 1),
                    Expanded(child: _messages(session)),
                    if (!ended) ...[
                      const Divider(height: 1),
                      _chatInput(session, compact: compact, short: short),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _roomDetails(
    BuildContext context,
    RoomSession session, {
    required bool ended,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (session.isHost && !ended) ...[
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CÓDIGO DE SALA',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
                    ),
                    SelectableText(
                      session.code,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 3.2,
                            height: 1.05,
                          ),
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => unawaited(_copy()),
                tooltip: 'Copiar código',
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
          const SizedBox(height: 5),
        ],
        Row(
          children: [
            Expanded(
              flex: 3,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _RoomInfoChip(
                  icon: session.connected
                      ? Icons.sync_alt_rounded
                      : Icons.sync_rounded,
                  label: _roomHeaderStatus(session),
                ),
              ),
            ),
            if (!ended && session.participants.isNotEmpty) ...[
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _ParticipantStack(
                    participants: session.participants,
                    onPressed: _showParticipants,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (session.isHost && widget.onChangeEpisode != null && !ended)
              TextButton.icon(
                onPressed: session.connected ? _changeEpisode : null,
                icon: const Icon(Icons.skip_next_rounded),
                label: const Text('Cambiar episodio'),
              ),
            TextButton.icon(
              onPressed: () => unawaited(_leave()),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              icon: Icon(
                session.isHost && !ended
                    ? Icons.meeting_room_outlined
                    : Icons.logout_rounded,
              ),
              label: Text(session.isHost && !ended ? 'Cerrar sala' : 'Salir'),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _actions(RoomSession session, {required bool ended}) {
    return GlassPopupMenuButton<_RoomAction>(
      tooltip: 'Opciones de la sala',
      onSelected: (action) => switch (action) {
        _RoomAction.copy => unawaited(_copy()),
        _RoomAction.changeEpisode => _changeEpisode(),
        _RoomAction.leave => unawaited(_leave()),
      },
      itemBuilder: (context) => [
        if (session.isHost && !ended) ...[
          const PopupMenuItem(
            value: _RoomAction.copy,
            child: Text('Copiar código'),
          ),
          if (widget.onChangeEpisode != null)
            PopupMenuItem(
              value: _RoomAction.changeEpisode,
              enabled: session.connected,
              child: const Text('Cambiar episodio'),
            ),
        ],
        PopupMenuItem(
          value: _RoomAction.leave,
          child: Text(session.isHost && !ended ? 'Cerrar sala' : 'Salir'),
        ),
      ],
    );
  }

  Widget _statusText(BuildContext context, RoomSession session) => Semantics(
    liveRegion: true,
    child: Text(
      _roomStatus(session),
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _messages(RoomSession session) {
    final messages = session.messages;
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: messages.length,
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String>) return null;
        final messageIndex = messages.indexWhere(
          (message) => message.id == key.value,
        );
        return messageIndex < 0 ? null : messages.length - messageIndex - 1;
      },
      itemBuilder: (context, index) {
        final message = messages[messages.length - 1 - index];
        final canReply = session.connected && message.kind == RoomChatKind.chat;
        return _AnimatedChatBubble(
          key: ValueKey(message.id),
          message: message,
          onLongPress: canReply
              ? () => unawaited(_showMessageActions(session, message))
              : null,
          onSecondaryTapUp: canReply
              ? (details) => unawaited(
                  _showMessageActions(
                    session,
                    message,
                    globalPosition: details.globalPosition,
                  ),
                )
              : null,
        );
      },
    );
  }

  Widget _chatInput(
    RoomSession session, {
    required bool compact,
    required bool short,
  }) {
    final feedback =
        _feedback ?? (session.connected ? session.errorMessage : null);
    return Padding(
      padding: EdgeInsets.fromLTRB(14, short ? 4 : 10, 14, short ? 6 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (feedback != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Semantics(liveRegion: true, child: Text(feedback)),
            ),
          if (_replyTo case final quote?) ...[
            _ChatQuote(
              quote: quote,
              dense: short,
              onCancel: () => setState(() => _replyTo = null),
            ),
            const SizedBox(height: 6),
          ],
          ValueListenableBuilder(
            valueListenable: _composer,
            builder: (context, draft, _) => TextField(
              controller: _composer,
              focusNode: _composerFocus,
              maxLength: roomChatLimit,
              minLines: 1,
              maxLines: compact ? 1 : 3,
              textInputAction: TextInputAction.send,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                labelText: 'Mensaje',
                counterText: '',
                suffixIcon: IconButton(
                  onPressed: session.connected && draft.text.trim().isNotEmpty
                      ? _send
                      : null,
                  tooltip: 'Enviar mensaje',
                  icon: const Icon(Icons.send_rounded),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatQuote extends StatelessWidget {
  const _ChatQuote({required this.quote, this.onCancel, this.dense = false});

  final RoomChatQuote quote;
  final VoidCallback? onCancel;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nameStyle = theme.textTheme.labelMedium?.copyWith(
      color: colors.primary,
      fontWeight: FontWeight.w700,
    );
    final quoteStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: colors.primary, width: 3),
        ),
        color: colors.surfaceContainerHighest.withValues(alpha: .55),
      ),
      padding: EdgeInsetsDirectional.fromSTEB(
        9,
        dense ? 0 : 4,
        5,
        dense ? 0 : 4,
      ),
      child: Row(
        children: [
          Expanded(
            child: dense
                ? Text.rich(
                    TextSpan(
                      style: quoteStyle,
                      children: [
                        TextSpan(text: '${quote.name}  ', style: nameStyle),
                        TextSpan(text: quote.text),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        quote.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: nameStyle,
                      ),
                      Text(
                        quote.text,
                        maxLines: onCancel == null ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: quoteStyle,
                      ),
                    ],
                  ),
          ),
          if (onCancel case final cancel?)
            IconButton(
              visualDensity: VisualDensity.compact,
              style: dense
                  ? IconButton.styleFrom(
                      minimumSize: const Size.square(26),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    )
                  : null,
              tooltip: 'Cancelar respuesta',
              onPressed: cancel,
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
        ],
      ),
    );
  }
}

String _roomStatus(RoomSession session) {
  if (session.status == RoomConnectionStatus.ended) {
    return session.errorMessage ?? 'La sala terminó.';
  }
  if (!session.connected) return 'Reconectando con la sala…';
  if (!session.hostConnected) return 'Esperando al anfitrión…';
  final count = session.members;
  final people = count == 1 ? '1 participante' : '$count participantes';
  return session.isHost ? '$people · Eres el anfitrión' : people;
}

String _roomHeaderStatus(RoomSession session) {
  if (session.status == RoomConnectionStatus.ended) return 'Sala terminada';
  if (!session.connected) return 'Reconectando';
  if (!session.hostConnected) return 'Esperando al anfitrión';
  final count = session.members;
  final people = count == 1 ? '1 participante' : '$count participantes';
  return session.isHost ? '$people · Anfitrión' : people;
}

class _ParticipantStack extends StatelessWidget {
  const _ParticipantStack({
    required this.participants,
    required this.onPressed,
  });

  final List<RoomParticipant> participants;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (participants.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final overflow = participants.length > 4;
    final visible = overflow ? 3 : participants.length;
    final width = 32.0 + (visible - 1) * 18 + (overflow ? 18 : 0);
    return Tooltip(
      message: 'Ver todos los participantes (${participants.length})',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: width,
            height: 36,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var index = 0; index < visible; index++)
                  Positioned(
                    left: index * 18,
                    top: 2,
                    child: Container(
                      width: 32,
                      height: 32,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.surface,
                        border: Border.all(
                          color: colors.outlineVariant,
                          width: .7,
                        ),
                      ),
                      child: _RoomAvatar(
                        name: participants[index].name,
                        avatarUrl: participants[index].avatarUrl,
                      ),
                    ),
                  ),
                if (overflow)
                  Positioned(
                    left: visible * 18,
                    top: 2,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: colors.primaryContainer,
                      child: Text(
                        '+${participants.length - visible}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoomInfoChip extends StatelessWidget {
  const _RoomInfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: colors.primary),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountCheck extends StatelessWidget {
  const _AccountCheck({required this.premium});

  final bool premium;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: premium ? 'Cuenta Premium' : 'Cuenta verificada',
    child: Icon(
      Icons.verified_rounded,
      size: 15,
      color: premium ? const Color(0xFF42A5F5) : null,
    ),
  );
}

class _RoomAvatar extends StatelessWidget {
  const _RoomAvatar({required this.name, this.avatarUrl, this.size = 24});

  final String name;
  final String? avatarUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    final fallback = CircleAvatar(
      radius: size / 2,
      child: Text(initial, style: TextStyle(fontSize: size * .42)),
    );
    final image = avatarUrl;
    if (image == null) return fallback;
    return ClipOval(
      child: Image.network(
        image,
        width: size,
        height: size,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _RoomCountryFlag extends StatelessWidget {
  const _RoomCountryFlag({required this.countryCode});

  final String countryCode;

  @override
  Widget build(BuildContext context) {
    final flag = String.fromCharCodes([
      for (final unit in countryCode.codeUnits) 0x1F1E6 + unit - 65,
    ]);
    return Tooltip(
      message: 'País aproximado por la conexión: $countryCode',
      child: Text(flag, style: const TextStyle(fontSize: 17, height: 1)),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    required this.message,
    this.onLongPress,
    this.onSecondaryTapUp,
  });

  final RoomChatMessage message;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final presence = message.kind != RoomChatKind.chat;
    return GestureDetector(
      onLongPress: onLongPress,
      onSecondaryTapUp: onSecondaryTapUp,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer.withValues(
              alpha: presence ? .36 : .58,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RoomAvatar(
                  name: message.name,
                  avatarUrl: message.avatarUrl,
                  size: 42,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              message.isHost
                                  ? '${message.name} \u00b7 Anfitri\u00f3n'
                                  : message.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (message.countryCode case final country?) ...[
                            const SizedBox(width: 5),
                            _RoomCountryFlag(countryCode: country),
                          ],
                          if (message.authenticated) ...[
                            const SizedBox(width: 5),
                            _AccountCheck(premium: message.premium),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      if (message.replyTo case final quote?) ...[
                        _ChatQuote(quote: quote),
                        const SizedBox(height: 5),
                      ],
                      if (presence)
                        Text(
                          message.text,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      else
                        Text.rich(
                          roomChatSpan(
                            message.text,
                            DefaultTextStyle.of(context).style,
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
}

class _AnimatedChatBubble extends StatelessWidget {
  const _AnimatedChatBubble({
    super.key,
    required this.message,
    this.onLongPress,
    this.onSecondaryTapUp,
  });

  final RoomChatMessage message;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 7 * (1 - value)),
          child: child,
        ),
      ),
      child: _ChatBubble(
        message: message,
        onLongPress: onLongPress,
        onSecondaryTapUp: onSecondaryTapUp,
      ),
    );
  }
}

class _RoomFeedback extends StatelessWidget {
  const _RoomFeedback(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
