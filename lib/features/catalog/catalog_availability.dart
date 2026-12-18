import 'package:flutter/material.dart';

import '../../data/catalog.dart';
import '../../data/episode_sources.dart';

typedef CheckCatalogEpisode = Future<EpisodeSourceAvailability> Function(
  Anime,
  int,
);

typedef CatalogSourceCandidate<K> = ({K key, Anime anime, int episode});

class CatalogAvailability<K> {
  final _providers = <K, Set<String>?>{};
  int _generation = 0;
  Future<void>? _workers;
  bool _checking = false;

  bool get checking => _checking;
  bool get hasUnverified => _providers.containsValue(null);

  Set<String> providersFor(K key) => _providers[key] ?? const {};
  bool isUnverified(K key) =>
      _providers.containsKey(key) && _providers[key] == null;

  void pause() {
    _generation++;
    _checking = false;
  }

  void reset() {
    pause();
    _providers.clear();
  }

  Future<void> scan(
    Future<Iterable<CatalogSourceCandidate<K>>> pending, {
    required CheckCatalogEpisode check,
    required void Function() onChanged,
    bool retry = false,
    bool retainOtherResults = false,
  }) async {
    final generation = ++_generation;
    _checking = true;

    try {
      final entries = {for (final entry in await pending) entry.key: entry};
      // A page change can stop scheduling new checks while the previous
      // requests finish. Reuse the same two slots for the new page.
      if (_workers case final workers?) await workers;
      if (generation != _generation) return;
      _providers.removeWhere(
        (key, providers) => entries.containsKey(key)
            ? retry && providers == null
            : !retainOtherResults,
      );
      final candidates = entries.values
          .where((entry) => !_providers.containsKey(entry.key))
          .toList(growable: false);
      var next = 0;
      Future<void> worker() async {
        while (next < candidates.length && generation == _generation) {
          final entry = candidates[next++];
          Set<String>? providers;
          try {
            final result = await check(entry.anime, entry.episode);
            final matching = result.providers;
            if (matching.isNotEmpty || result.isConfirmed) providers = matching;
          } on Exception {
            // Leave failed checks eligible for a retry.
          }
          if (generation != _generation) return;
          _providers[entry.key] = providers;
          if (providers?.isNotEmpty ?? false) onChanged();
        }
      }

      final work = Future.wait<void>([worker(), worker()]);
      _workers = work;
      try {
        await work;
      } finally {
        if (identical(work, _workers)) _workers = null;
      }
    } on Exception {
      // The catalog or schedule view handles errors from its own request.
    } finally {
      if (generation == _generation) {
        _checking = false;
        onChanged();
      }
    }
  }
}

class CatalogSourceProgress extends StatelessWidget {
  const CatalogSourceProgress({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(bottom: 12),
    child: LinearProgressIndicator(semanticsLabel: 'Comprobando servidores'),
  );
}

class CatalogSourceRetry extends StatelessWidget {
  const CatalogSourceRetry({required this.onPressed, super.key});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.refresh_rounded, size: 18),
    label: const Text('Reintentar servidores'),
  );
}
