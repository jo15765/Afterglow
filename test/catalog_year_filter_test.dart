import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/search_title_groups.dart';
import 'package:nox_iptv/utils/catalog_sort.dart';
import 'package:nox_iptv/utils/catalog_year_filter.dart';

/// Expand catalog's Year menu (Discord suggestion, 2026-12-05: "choose
/// which year ie 1980 etc and then choose the drop down with rating and a-z
/// order"): a title's year comes from its name first, TMDB second; the menu
/// lists decades and years present; the Sort orders what the choice keeps.
Channel _movie(String name, {String? rating, DateTime? released}) => Channel(
      id: 'p::$name',
      rawId: name,
      playlistId: 'p',
      name: name,
      group: 'Crime',
      url: 'http://x/${name.hashCode}.mkv',
      onDemand: true,
      rating: rating,
      releaseDate: released,
    );

final _movies = [
  _movie('Scarface (1983)', rating: '8.3'),
  _movie('Heat (1995)', rating: '8.3'),
  _movie('EN | The Untouchables - 1987', rating: '7.9'),
  // No year in the name: TMDB's date.
  _movie('Casino', rating: '8.2', released: DateTime(1995, 11, 22)),
  // Neither: left out while a year is chosen.
  _movie('Thief', rating: '7.4'),
  // The 2049 is the title, not a year: TMDB's 2017.
  _movie('Blade Runner 2049', rating: '8.0', released: DateTime(2017, 10, 6)),
  _movie('Goodfellas [1990]', rating: '8.7'),
  _movie('Body Double (1984)', rating: '8.5'),
];

List<String> _names(List<Channel> items) => [for (final c in items) c.name];

void main() {
  test('the year in a name: brackets anywhere, a separated year at the end',
      () {
    const cases = <String, int?>{
      'Scarface (1983)': 1983,
      'Scarface [1983]': 1983,
      '4K: Heat (1995) MULTI': 1995,
      'EN | The Untouchables - 1987': 1987,
      'The Untouchables | 1987': 1987,
      'Goodfellas – 1990': 1990,
      'The Wire (2002) S01': 2002,
      '2001: A Space Odyssey (1968)': 1968,
      'Death Race 2000 (1975)': 1975,
      'Blade Runner 2049': null,
      '1917': null,
      'Heat': null,
      'FHD | Collateral 1080p WEB-DL': null,
    };
    for (final e in cases.entries) {
      expect(searchTitleYear(e.key), e.value, reason: e.key);
      // Search's full parse gives the same year; this one is only cheaper.
      expect(searchTitleYear(e.key), searchTitleParts(e.key).year,
          reason: e.key);
    }
  });

  test("a title's year: its name's first, else TMDB's, else none", () {
    final items = [
      _movie('Scarface (1983)', released: DateTime(1984, 1, 1)),
      _movie('Casino', released: DateTime(1995, 11, 22)),
      _movie('Blade Runner 2049', released: DateTime(2017, 10, 6)),
      _movie('Thief'),
    ];
    final nameYears = catalogNameYears(items, (c) => c.name);
    expect(nameYears, [1983, null, null, null]);
    expect(catalogYears(items, nameYears, (c) => c.knownYear),
        [1983, 1995, 2017, null]);
  });

  test('the menu: decades then years present, newest first, with counts', () {
    final years = catalogYears(_movies,
        catalogNameYears(_movies, (c) => c.name), (c) => c.knownYear);
    final choices = catalogYearChoices(years);
    expect([
      for (final c in choices.decades) (c.filter.label, c.count)
    ], [
      ('2010s', 1),
      ('1990s', 3),
      ('1980s', 3),
    ]);
    expect([
      for (final c in choices.years) (c.filter.label, c.count)
    ], [
      ('2017', 1),
      ('1995', 2),
      ('1990', 1),
      ('1987', 1),
      ('1984', 1),
      ('1983', 1),
    ]);
    expect(choices.decades.first.filter.isDecade, isTrue);
    expect(choices.years.first.filter.isDecade, isFalse);
    final none = catalogYearChoices([null, null]);
    expect(none.decades, isEmpty);
    expect(none.years, isEmpty);
  });

  test('a choice keeps its decade or its year only', () {
    const eighties = CatalogYearFilter.decade(1980);
    expect(eighties.keeps(1980), isTrue);
    expect(eighties.keeps(1989), isTrue);
    expect(eighties.keeps(1979), isFalse);
    expect(eighties.keeps(1990), isFalse);
    expect(eighties.keeps(null), isFalse);
    expect(const CatalogYearFilter.decade(1984), eighties,
        reason: 'a decade starts at its first year');
    const y1984 = CatalogYearFilter.year(1984);
    expect(y1984.keeps(1984), isTrue);
    expect(y1984.keeps(1985), isFalse);
    expect(y1984 == const CatalogYearFilter.decade(1980), isFalse);
    expect(y1984.hashCode, const CatalogYearFilter.year(1984).hashCode);
    expect(eighties.label, '1980s');
    expect(y1984.label, '1984');
  });

  test('the Year choice first, then the Sort orders what it kept', () {
    final years = catalogYears(_movies,
        catalogNameYears(_movies, (c) => c.name), (c) => c.knownYear);
    List<String> shown(CatalogYearFilter? filter, CatalogSort sort) => _names(
        sortCatalogChannels(keepCatalogYear(_movies, years, filter), sort));

    const eighties = CatalogYearFilter.decade(1980);
    expect(shown(eighties, CatalogSort.none), [
      'Scarface (1983)',
      'EN | The Untouchables - 1987',
      'Body Double (1984)',
    ]);
    expect(shown(eighties, CatalogSort.rating), [
      'Body Double (1984)',
      'Scarface (1983)',
      'EN | The Untouchables - 1987',
    ]);
    expect(shown(eighties, CatalogSort.aToZ), [
      'Body Double (1984)',
      'EN | The Untouchables - 1987',
      'Scarface (1983)',
    ]);
    // 1995: Heat by its name, Casino by TMDB.
    expect(shown(const CatalogYearFilter.year(1995), CatalogSort.rating),
        ['Heat (1995)', 'Casino']);
    expect(shown(const CatalogYearFilter.decade(2010), CatalogSort.none),
        ['Blade Runner 2049']);
    // No choice: everything, Thief included, in the Sort's order.
    expect(shown(null, CatalogSort.none), _names(_movies));
    expect(identical(keepCatalogYear(_movies, years, null), _movies), isTrue);
  });
}
