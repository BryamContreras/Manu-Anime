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
      if (session.status != AccountStatus.signedIn ||
          profile == null ||
          profile.tier != AccountTier.standard) {
        return const SizedBox.shrink();
      }
      return _StandardVipBanner(
        key: ValueKey(profile.id),
        profileId: profile.id,
        onOpenProfile: onOpenProfile,
      );
    },
  );
}

class _StandardVipBanner extends StatefulWidget {
  const _StandardVipBanner({
    required this.profileId,
    required this.onOpenProfile,
    super.key,
  });

  final String profileId;
  final VoidCallback onOpenProfile;

  @override
  State<_StandardVipBanner> createState() => _StandardVipBannerState();
}

class _StandardVipBannerState extends State<_StandardVipBanner> {
  final _preferences = SharedPreferencesAsync();
  bool? _dismissed;

  String get _dismissalKey => 'manu.home.vipBanner.v1.${widget.profileId}';

  @override
  void initState() {
    super.initState();
    unawaited(_readDismissal());
  }

  Future<void> _readDismissal() async {
    var dismissed = false;
    try {
      dismissed = await _preferences.getBool(_dismissalKey) ?? false;
    } on Exception {
      // If local storage is unavailable, the card can still be dismissed.
    }
    if (mounted) setState(() => _dismissed = dismissed);
  }

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    try {
      await _preferences.setBool(_dismissalKey, true);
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
