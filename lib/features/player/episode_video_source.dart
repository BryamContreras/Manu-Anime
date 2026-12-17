import 'package:diacritic/diacritic.dart';

class EpisodeVideoSource {
  const EpisodeVideoSource({
    required this.id,
    required this.server,
    required this.url,
    this.language,
    this.quality,
    this.provider,
    this.headers = const {},
    this.resolve,
  });

  final String id;
  final String server;
  final String url;
  final String? language;
  final String? quality;
  final String? provider;
  final Map<String, String> headers;
  final Future<ResolvedEpisodeVideo> Function()? resolve;
}

EpisodeVideoSource? preferredEpisodeSource(
  List<EpisodeVideoSource> sources,
  EpisodeVideoSource? previous,
) {
  if (previous == null) return sources.firstOrNull;
  final language = ServerLanguage.from(previous.language);
  EpisodeVideoSource? sameLanguage;
  for (final source in sources) {
    if (ServerLanguage.from(source.language) != language ||
        (language == ServerLanguage.other &&
            source.language != previous.language)) {
      continue;
    }
    if (source.provider == previous.provider &&
        source.server == previous.server) {
      return source;
    }
    sameLanguage ??= source;
  }
  return sameLanguage ?? sources.firstOrNull;
}

bool isVideoFile(Uri uri) => const [
  '.m3u8',
  '.mp4',
  '.webm',
  '.mpd',
].any(uri.path.toLowerCase().endsWith);

bool isAdvertisedVideoFile(Uri uri) {
  final firstSegment = uri.pathSegments.firstOrNull?.toLowerCase();
  return uri.scheme == 'https' &&
      isVideoFile(uri) &&
      !const {'e', 'v', 'embed', 'watch', 'play'}.contains(firstSegment);
}

class ResolvedEpisodeVideo {
  const ResolvedEpisodeVideo({required this.url, this.headers = const {}});

  final String url;
  final Map<String, String> headers;
}

enum ServerLanguage {
  subtitled('Sub-Español'),
  latinAmerican('Español Latino'),
  castilian('Castellano'),
  spanish('Español (doblado)'),
  dubbed('Doblado'),
  other('Otros idiomas o idioma sin confirmar');

  const ServerLanguage(this.label);

  final String label;

  ServerLanguage get displayGroup => switch (this) {
    latinAmerican || castilian || spanish => dubbed,
    final language => language,
  };

  static String? providerLabel(String? value) => switch (from(value)) {
    other => null,
    // This text is part of saved AnimeAV1 and TVAnime server identifiers.
    dubbed => 'Doblaje (variante sin confirmar)',
    spanish => 'Español (variante sin confirmar)',
    final language => language.label,
  };

  static ServerLanguage from(String? language) {
    final value = removeDiacritics(language ?? '')
        .toLowerCase()
        .trim()
        .replaceAll('_', '-');
    final explicitSpanish = RegExp(r'\b(espanol|spanish|castellano)\b')
        .hasMatch(value);
    if (RegExp(r'\b(sub|subtitulado|subtitulos|subs)\b').hasMatch(value)) {
      return explicitSpanish || const {'sub', 'subtitulado'}.contains(value)
          ? subtitled
          : other;
    }
    if (RegExp(
          r'^(?:(?:audio|dublaje|doblaje(?: en)?|doblado(?: en)?|dub)[ -])?(?:lat|latino|latam|latinoamerica|latinoamerican[oa])$',
        ).hasMatch(value) ||
        (explicitSpanish &&
            RegExp(r'\b(latino|latam|latinoamerica|latinoamerican[oa])\b')
                .hasMatch(value)) ||
        RegExp(
          r'^es-(419|ar|bo|cl|co|cr|cu|do|ec|gt|hn|mx|ni|pa|pe|pr|py|sv|uy|ve)$',
        ).hasMatch(value)) {
      return latinAmerican;
    }
    if (value == 'cast' ||
        value == 'es-es' ||
        RegExp(r'\b(castellano|espana)\b').hasMatch(value)) {
      return castilian;
    }
    if (explicitSpanish || const {'es', 'spa'}.contains(value)) return spanish;
    if (const {
      'dub',
      'dubbed',
      'doblado',
      'doblaje',
      'doblaje (variante sin confirmar)',
      'doblaje (idioma sin confirmar)',
    }.contains(value)) {
      return dubbed;
    }
    return other;
  }
}
