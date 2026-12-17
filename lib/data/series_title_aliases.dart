final _spaces = RegExp(r'\s+');
final _colon = RegExp(r'\s*:\s*');
final _numberedSeason = RegExp(
  r'\b(?:season ([1-9][0-9]*)|([1-9][0-9]*)(?:st|nd|rd|th) season)\b',
);
final _romanBeforeSubtitle = RegExp(r'^([^:]+) ([ivxlcdm]+): (.+)$');
final _romanNumeral = RegExp(
  r'^m{0,3}(cm|cd|d?c{0,3})(xc|xl|l?x{0,3})(ix|iv|v?i{0,3})$',
);
final _part = RegExp(r'\b(?:part|cour|parte)\s+([1-9][0-9]*)\b');
final _trailingNumber = RegExp(r'^(.+?)\s+([1-9][0-9]*)$');

/// Titles used to verify provider pages that do not publish a catalog ID.
Set<String> providerTitles(
  List<String> official,
  List<String> aliases, {
  required bool isTvSeries,
}) {
  final parts = official
      .map((title) => _part.firstMatch(_normalizeTitle(title))?[1])
      .nonNulls
      .toSet();
  final titles = {
    for (final title in [...official, ...aliases])
      if (title.trim().isNotEmpty &&
          (parts.isEmpty ||
              parts.contains(_part.firstMatch(_normalizeTitle(title))?[1])))
        title.trim(),
  };

  // AniList can write the romaji season as a bare suffix while the English
  // title explicitly identifies the same season. Preserve the complete stem.
  if (isTvSeries && parts.isEmpty) {
    final seasons = {
      for (final title in official)
        if (_seasonSignature(_normalizeTitle(title)) case final season?)
          season.season,
    };
    if (seasons.length == 1) {
      for (final title in official) {
        final numbered = _trailingNumber.firstMatch(title.trim());
        if (numbered == null) continue;
        final number = seasons.single;
        if (int.tryParse(numbered[2]!) != number) continue;
        final stem = numbered[1]!;
        final ordinal = switch (number % 100) {
          11 || 12 || 13 => 'th',
          _ => switch (number % 10) {
            1 => 'st',
            2 => 'nd',
            3 => 'rd',
            _ => 'th',
          },
        };
        titles.addAll(['$stem $number$ordinal Season', '$stem Season $number']);
      }
    }
  }
  return titles;
}

/// Admits catalog aliases with the same full title and explicit season number.
List<String> fullTitleAliases(
  Iterable<String> mainTitles,
  Object? abbreviatedTitles,
) {
  if (abbreviatedTitles is! List) return const [];
  final seen = mainTitles.map(_normalizeTitle).toSet();
  final signatures = seen.map(_seasonSignature).nonNulls.toSet();
  final aliases = <String>[];

  for (final value in abbreviatedTitles.whereType<String>()) {
    final title = _normalizeTitle(value);
    if (signatures.contains(_seasonSignature(title)) && seen.add(title)) {
      aliases.add(value.trim());
    }
  }
  return aliases;
}

({String title, int season})? _seasonSignature(String title) {
  final numbered = _numberedSeason.allMatches(title).toList();
  final roman = _romanBeforeSubtitle.firstMatch(title);
  if (numbered.length == 1 && roman == null) {
    final match = numbered.single;
    final season = int.tryParse((match[1] ?? match[2])!);
    final base = _normalizeTitle(
      title.replaceRange(match.start, match.end, ''),
    );
    if (season != null && base.isNotEmpty) return (title: base, season: season);
  } else if (numbered.isEmpty && roman != null) {
    final numeral = roman[2]!;
    if (_romanNumeral.hasMatch(numeral)) {
      return (title: '${roman[1]}: ${roman[3]}', season: _romanNumber(numeral));
    }
  }
  return null;
}

String _normalizeTitle(String title) => title
    .trim()
    .toLowerCase()
    .replaceAll(_spaces, ' ')
    .replaceAll(_colon, ': ');

int _romanNumber(String numeral) {
  const values = {
    'i': 1,
    'v': 5,
    'x': 10,
    'l': 50,
    'c': 100,
    'd': 500,
    'm': 1000,
  };
  var total = 0;
  var previous = 0;
  for (final symbol in numeral.split('').reversed) {
    final value = values[symbol]!;
    total += value < previous ? -value : value;
    previous = value;
  }
  return total;
}
