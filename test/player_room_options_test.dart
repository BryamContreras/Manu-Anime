import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';
import 'package:manu_anime/features/player/player_room_options.dart';

void main() {
  test(
    'the room shares a fingerprint and prefers the same source or language',
    () {
      const selected = EpisodeVideoSource(
        id: 'provider:https://video.example/episode.mp4?token=private',
        server: 'Original',
        url: 'https://video.example/episode.mp4?token=private',
        language: 'es-419',
      );
      const alternate = EpisodeVideoSource(
        id: 'alternate',
        server: 'Alternativo',
        url: 'https://video.example/alternate.mp4',
        language: 'Español Latino',
      );
      const subtitles = EpisodeVideoSource(
        id: 'subtitles',
        server: 'Subtitulado',
        url: 'https://video.example/subtitles.mp4',
        language: 'Sub-Español',
      );

      final media = roomMediaFor(42, 3, selected);
      expect(media.sourceId, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(media.language, ServerLanguage.latinAmerican.name);
      expect(roomSourceFor([subtitles, alternate, selected], media), selected);
      expect(roomSourceFor([subtitles, alternate], media), alternate);
      expect(roomSourceFor([subtitles], media), isNull);
    },
  );
}
