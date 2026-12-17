import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AccentColor {
  pink('Rosa pastel', Color(0xFFF7BFD6)),
  lavender('Lavanda', Color(0xFFCDBBFA)),
  sky('Azul cielo', Color(0xFFA9DAFA)),
  mint('Verde menta', Color(0xFFA4E4C6)),
  peach('Durazno', Color(0xFFFFC6A4)),
  coral('Rojo coral', Color(0xFFFFB5AE));

  const AccentColor(this.label, this.swatch);

  final String label;
  final Color swatch;
}

class AppearanceSettings extends ChangeNotifier {
  AppearanceSettings._(this._preferences);

  static const _brightnessKey = 'manu.appearance.v1.brightness';
  static const _accentKey = 'manu.appearance.v1.accent';

  final SharedPreferencesAsync _preferences;
  Brightness _brightness = Brightness.dark;
  AccentColor _accent = AccentColor.pink;
  Future<void> _pendingWrite = Future.value();

  Brightness get brightness => _brightness;
  AccentColor get accent => _accent;

  static Future<AppearanceSettings> load({
    SharedPreferencesAsync? preferences,
  }) async {
    final settings = AppearanceSettings._(
      preferences ?? SharedPreferencesAsync(),
    );
    try {
      final values = await settings._preferences.getAll(
        allowList: {_brightnessKey, _accentKey},
      );
      settings._brightness = values[_brightnessKey] == Brightness.light.name
          ? Brightness.light
          : Brightness.dark;
      settings._accent = AccentColor.values.firstWhere(
        (accent) => accent.name == values[_accentKey],
        orElse: () => AccentColor.pink,
      );
    } catch (_) {
      debugPrint('No se pudo leer la apariencia guardada.');
    }
    return settings;
  }

  Future<void> setBrightness(Brightness brightness) {
    _brightness = brightness;
    return _save(_brightnessKey, brightness.name);
  }

  Future<void> setAccent(AccentColor accent) {
    _accent = accent;
    return _save(_accentKey, accent.name);
  }

  Future<void> _save(String key, String value) {
    Future<void> write() => _preferences.setString(key, value);
    final pendingWrite = _pendingWrite.then(
      (_) => write(),
      onError: (Object _) => write(),
    );
    _pendingWrite = pendingWrite;
    notifyListeners();
    return pendingWrite;
  }

  ColorScheme colorsFor(Brightness brightness) {
    final swatch = accent.swatch;
    final scheme = ColorScheme.fromSeed(
      seedColor: swatch,
      brightness: brightness,
    );
    if (brightness == Brightness.dark) {
      return scheme.copyWith(
        primary: swatch,
        surface: const Color(0xFF0C111C),
        surfaceContainerLow: const Color(0xFF101624),
        surfaceContainer: const Color(0xFF131A28),
        surfaceContainerHigh: const Color(0xFF1C2535),
        outline: const Color(0xFF30394A),
        outlineVariant: const Color(0xFF252E3F),
        onSurface: const Color(0xFFEDF1F8),
        onSurfaceVariant: const Color(0xFFA6B2C6),
      );
    }

    Color tintedSurface(double strength) =>
        Color.lerp(Colors.white, swatch, strength)!;

    return scheme.copyWith(
      surface: tintedSurface(.16),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: tintedSurface(.28),
      surfaceContainer: tintedSurface(.06),
      surfaceContainerHigh: tintedSurface(.34),
      outline: const Color(0xFF6E778A),
      onSurface: const Color(0xFF202637),
      onSurfaceVariant: const Color(0xFF4D586D),
    );
  }
}
