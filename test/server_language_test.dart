import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/player/episode_video_source.dart';

void main() {
  test('keeps unknown dubbing distinct from confirmed Spanish variants', () {
    expect(ServerLanguage.from('DUB'), ServerLanguage.dubbed);
    expect(
      ServerLanguage.from('Doblaje (variante sin confirmar)'),
      ServerLanguage.dubbed,
    );
    expect(ServerLanguage.from('Audio en español'), ServerLanguage.spanish);
    expect(ServerLanguage.from('spa'), ServerLanguage.spanish);
    expect(ServerLanguage.from('Espanol latino'), ServerLanguage.latinAmerican);
    expect(ServerLanguage.from('es-419'), ServerLanguage.latinAmerican);
    expect(ServerLanguage.from('es_MX'), ServerLanguage.latinAmerican);
    expect(ServerLanguage.from('es-ES'), ServerLanguage.castilian);
    expect(ServerLanguage.from('Latino'), ServerLanguage.latinAmerican);
    expect(
      ServerLanguage.from('Japones Sub. Español'),
      ServerLanguage.subtitled,
    );
    expect(
      ServerLanguage.from('Subtítulos en castellano'),
      ServerLanguage.subtitled,
    );
    expect(ServerLanguage.from('Sub. Inglés'), ServerLanguage.other);
    expect(ServerLanguage.from('Doblaje inglés'), ServerLanguage.other);
    expect(ServerLanguage.from('Português Latino'), ServerLanguage.other);
    expect(ServerLanguage.from(null), ServerLanguage.other);
  });
}
