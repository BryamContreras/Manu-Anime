import 'package:flutter/material.dart';

import 'account_session.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({super.key, this.profile, this.radius = 20});

  final AccountProfile? profile;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initial = profile?.name.trim().characters.firstOrNull;
    final fallback = initial == null
        ? Icon(
            Icons.person_rounded,
            color: colors.onPrimaryContainer,
            size: radius,
          )
        : Text(
            initial.toUpperCase(),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: radius * .75,
              color: colors.onPrimaryContainer,
            ),
          );
    final url = profile?.avatarUrl;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.primaryContainer,
      child: url == null
          ? fallback
          : ClipOval(
              child: Image.network(
                url,
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
    );
  }
}
