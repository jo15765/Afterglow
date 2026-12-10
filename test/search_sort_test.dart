import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/search_sort.dart';

/// Search's Sort chip (cillfog, Discord, 2026-12-08).
void main() {
  final items = [
    (name: 'Brave', year: 2012, added: DateTime(2020)),
    (name: 'Alien', year: 1979, added: DateTime(2021)),
    (name: 'Zulu', year: null, added: DateTime(2024)),
    (name: 'Cars', year: 2006, added: null),
    (name: 'Up', year: null, added: null),
  ];
  List<String> by(SearchSort s) => [
        for (final i in sortSearchResults(items, s,
            name: (i) => i.name, year: (i) => i.year, added: (i) => i.added))
          i.name
      ];

  test('best match keeps the ranking', () {
    expect(by(SearchSort.best), ['Brave', 'Alien', 'Zulu', 'Cars', 'Up']);
  });

  test('newest / oldest: the year, then the added date, unknown last', () {
    expect(by(SearchSort.newest), ['Brave', 'Cars', 'Alien', 'Zulu', 'Up']);
    expect(by(SearchSort.oldest), ['Alien', 'Cars', 'Brave', 'Zulu', 'Up']);
  });

  test('A to Z and back, folded', () {
    expect(by(SearchSort.az), ['Alien', 'Brave', 'Cars', 'Up', 'Zulu']);
    expect(by(SearchSort.za), ['Zulu', 'Up', 'Cars', 'Brave', 'Alien']);
  });

  test('a saved id reads back; an unknown one is Best match', () {
    expect(SearchSort.of('newest'), SearchSort.newest);
    expect(SearchSort.of('nope'), SearchSort.best);
    expect(SearchSort.of(null), SearchSort.best);
  });
}
