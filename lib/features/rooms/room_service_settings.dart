import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../appearance/glass_popups.dart';
import 'room_client.dart';
import 'room_dialogs.dart';

class RoomServiceSettings {
  RoomServiceSettings._();

  static const _key = 'manu.rooms.v1.endpoint';
  static const _defaultEndpoint =
      'https://manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev';
  static final _official = parseRoomEndpoint(_defaultEndpoint)!;
  static final _builtIn =
      parseRoomEndpoint(const String.fromEnvironment('MANU_ROOMS_URL')) ??
      _official;

  static Future<Uri?> accountEndpoint(BuildContext context) async {
    final current = await endpoint(context);
    if (current == null || !context.mounted) return null;
    if (current == _official) return current;

    final useOfficial = await showGlassDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usar el servicio oficial'),
        content: const Text(
          'Las salas con cuenta utilizan el servicio oficial de Manu Anime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usar servicio oficial'),
          ),
        ],
      ),
    );
    return useOfficial == true ? _official : null;
  }

  static Future<Uri?> endpoint(
    BuildContext context, {
    bool edit = false,
  }) async {
    final preferences = SharedPreferencesAsync();
    Uri? saved;
    try {
      saved = parseRoomEndpoint(await preferences.getString(_key) ?? '');
    } catch (_) {
      // The built-in endpoint can still be used if preferences are unavailable.
    }
    final current = saved ?? _builtIn;
    if (!edit) return current;
    if (!context.mounted) return null;
    final configured = await showRoomEndpointDialog(
      context,
      initialUrl: current.toString(),
    );
    if (configured == null) return null;
    try {
      await preferences.setString(_key, configured.toString());
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo guardar el servicio.')),
        );
      }
    }
    return configured;
  }
}
