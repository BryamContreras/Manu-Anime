import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_session.dart';

class PremiumVipBanner extends StatelessWidget {
  const PremiumVipBanner({
    required this.session,
    required this.onOpenProfile,
    super.key,
  });

  final AccountSession session;
  final VoidCallback onOpenProfile;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final profile = session.profile;
      final String dismissalKey;
      if (session.isGuest) {
        dismissalKey = 'manu.home.guestVipBanner.v1.dismissed';
      } else if (session.status == AccountStatus.signedIn &&
          profile != null &&
          profile.tier == AccountTier.standard) {
        dismissalKey = 'manu.home.vipBanner.v1.${profile.id}';
      } else {
        return const SizedBox.shrink();
      }
      return _DismissibleVipBanner(
        key: ValueKey(dismissalKey),
        dismissalKey: dismissalKey,
        onOpenProfile: onOpenProfile,
      );
    },
  );
}

class _DismissibleVipBanner extends StatefulWidget {
  const _DismissibleVipBanner({
    required this.dismissalKey,
    required this.onOpenProfile,
    super.key,
  });

  final String dismissalKey;
  final VoidCallback onOpenProfile;

  @override
  State<_DismissibleVipBanner> createState() => _DismissibleVipBannerState();
}

class _DismissibleVipBannerState extends State<_DismissibleVipBanner> {
  final _preferences = SharedPreferencesAsync();
  bool? _dismissed;

  @override
  void initState() {
    super.initState();
    unawaited(_readDismissal());
  }

  Future<void> _readDismissal() async {
    var dismissed = false;
    try {
      dismissed = await _preferences.getBool(widget.dismissalKey) ?? false;
    } on Exception {
      // If local storage is unavailable, the card can still be dismissed.
    }
    if (mounted) setState(() => _dismissed = dismissed);
  }

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    try {
      await _preferences.setBool(widget.dismissalKey, true);
    } on Exception {
      // The card remains dismissed for this visit.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed != false) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(
                colors.primary.withValues(alpha: .13),
                colors.surfaceContainer,
              ),
              colors.surfaceContainer,
            ],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: widget.onOpenProfile,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.workspace_premium_outlined,
                        color: colors.primary,
                        size: 27,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '¿Quieres ver sin anuncios?',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Apoya con una donación y obtén los beneficios VIP.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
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
            IconButton(
              tooltip: 'Cerrar invitación a VIP',
              onPressed: _dismiss,
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
          ],
        ),
      ),
    );
  }
}
