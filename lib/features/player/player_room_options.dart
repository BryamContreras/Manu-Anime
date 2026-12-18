import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import '../rooms/room_client.dart';
import 'episode_video_source.dart';

class PlayerRoomOptions {
  const PlayerRoomOptions({
    required this.animeId,
    required this.episode,
    required this.movie,
    required this.endpoint,
    required this.loadSources,
    required this.hasEpisode,
    this.legacyAnimeId,
    this.session,
    this.openAccount,
  });

  final int animeId;
  final int? legacyAnimeId;
  final int episode;
  final bool movie;
  final Future<Uri?> Function(BuildContext) endpoint;
  final Future<List<EpisodeVideoSource>> Function(int episode) loadSources;
  final Future<bool> Function(int episode) hasEpisode;
  final RoomSession? session;
  final Future<void> Function()? openAccount;
}

RoomMedia roomMediaFor(int animeId, int episode, EpisodeVideoSource source) =>
    RoomMedia(
      animeId: animeId,
      episode: episode,
      sourceId: sha256.convert(utf8.encode(source.id)).toString(),
      language: ServerLanguage.from(source.language).name,
    );

EpisodeVideoSource? roomSourceFor(
  List<EpisodeVideoSource> candidates,
  RoomMedia media,
) {
  EpisodeVideoSource? compatible;
  for (final source in candidates) {
    final candidate = roomMediaFor(media.animeId, media.episode, source);
    if (candidate.sourceId == media.sourceId) return source;
    if (candidate.language == media.language && media.language != 'other') {
      compatible ??= source;
    }
  }
  return compatible;
}
