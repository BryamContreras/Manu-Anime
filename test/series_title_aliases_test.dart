import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/data/series_title_aliases.dart';

void main() {
  test(
    'formats the same numbered season and keeps separate parts distinct',
    () {
      expect(
        providerTitles(['Hero Season 2', 'Eiyuu 2'], [], isTvSeries: true),
        contains('Eiyuu 2nd Season'),
      );
      expect(
        providerTitles(
          ['Hero Season 2 Part 2', 'Eiyuu 2 Part 2'],
          ['Eiyuu 2', 'Hero Season 2', 'Eiyuu 2 Part 1'],
          isTvSeries: true,
        ),
        {'Hero Season 2 Part 2', 'Eiyuu 2 Part 2'},
      );
    },
  );

  test('admits a catalog-listed full season alias', () {
    const english = 'Mushoku Tensei: Jobless Reincarnation Season 3';
    const romaji = 'Mushoku Tensei: Isekai Ittara Honki Dasu 3rd Season';
    const catalogAlias = 'Mushoku Tensei III: Isekai Ittara Honki Dasu';

    expect(
      fullTitleAliases(
        [english, romaji],
        [
          english,
          'Mushoku Tensei',
          'Mushoku Tensei III',
          catalogAlias,
          '  ${catalogAlias.toLowerCase()}  ',
          'Mushoku Tensei II: Isekai Ittara Honki Dasu',
          'Mushoku Tensei III: Unrelated Subtitle',
          'Mushoku Tensei III: Isekai Ittara Honki Dasu Part 2',
          3,
        ],
      ),
      [catalogAlias],
    );
  });

  test('keeps part markers and rejects malformed or unspecified seasons', () {
    const title = 'Example: Beyond the Gate Season 4 Part 2';
    const alias = 'Example IV: Beyond the Gate Part 2';

    expect(fullTitleAliases([title], null), isEmpty);
    expect(fullTitleAliases(['Example: Beyond the Gate'], [alias]), isEmpty);
    expect(
      fullTitleAliases(
        [title],
        [
          'Example IIII: Beyond the Gate Part 2',
          'Example IV: Beyond the Gate',
          'Example IV: Beyond the Gate Part 1',
          alias,
          'Example: Beyond the Gate 4th Season Part 2',
        ],
      ),
      [alias, 'Example: Beyond the Gate 4th Season Part 2'],
    );
  });
}
