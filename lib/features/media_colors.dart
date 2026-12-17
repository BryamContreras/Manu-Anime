import 'package:flutter/material.dart';

extension MediaColors on ColorScheme {
  Color get accentOnDark =>
      brightness == Brightness.dark ? primary : primaryFixed;

  Color get onAccentOnDark =>
      brightness == Brightness.dark ? onPrimary : onPrimaryFixed;
}
