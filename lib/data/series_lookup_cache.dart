class SeriesLookupCache<K, V> {
  final _age = Stopwatch()..start();
  final _entries = <K, ({Duration savedAt, V value})>{};
  final _pending = <K, Future<V>>{};

  Future<V> lookup(K key, Future<V> Function() load) async {
    final saved = _entries.remove(key);
    if (saved != null &&
        _age.elapsed - saved.savedAt < const Duration(minutes: 2)) {
      _entries[key] = saved;
      return saved.value;
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final value = await Future<V>.sync(load);
        _entries[key] = (savedAt: _age.elapsed, value: value);
        if (_entries.length > 64) _entries.remove(_entries.keys.first);
        return value;
      } finally {
        _pending.remove(key);
      }
    });
  }
}
