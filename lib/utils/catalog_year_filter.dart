import '../l10n/l10n.dart';
import '../services/search_title_groups.dart';

/// Expand catalog's Year menu (Discord suggestion, 2026-12-05: "when in a
/// movie category ie crime, add a separate year selection so you can choose
/// which year ie 1980 etc and then choose the drop down with rating and a-z
/// order"; the owner chose years and decades). One choice at a time, a
/// decade or a single year; the Sort still orders what it keeps.
///
/// A title's year is the one in its provider's name ([searchTitleYear]:
/// "Title (1984)", "Title [1984]", "Title - 1984"; "Blade Runner 2049" has
/// none), else the year the provider's list gives it (`providerYear`), else
/// its TMDB release date (only with a TMDB key, once looked up): the
/// titles' `knownYear`. A title with none is left out while a choice is on.

/// One Year menu choice: a decade ([isDecade]; 1980 = the 1980s) or a year.
class CatalogYearFilter {
  const CatalogYearFilter.decade(int decade)
      : value = decade - decade % 10,
        isDecade = true;
  const CatalogYearFilter.year(int year)
      : value = year,
        isDecade = false;

  /// The decade's first year, or the year.
  final int value;
  final bool isDecade;

  /// Whether a title from [year] (null = unknown) stays in the grid.
  bool keeps(int? year) =>
      year != null && (isDecade ? year - year % 10 == value : year == value);

  /// "1980s" in the viewer's language, or "1984".
  String get label => isDecade ? tr('{n}s', {'n': value}) : '$value';

  @override
  bool operator ==(Object other) =>
      other is CatalogYearFilter &&
      other.value == value &&
      other.isDecade == isDecade;

  @override
  int get hashCode => Object.hash(value, isDecade);
}

/// The year in each of [items]' names, same order: the regex part, read
/// once per load (a 3,000-title category is tens of ms on a weak box).
List<int?> catalogNameYears<T>(List<T> items, String Function(T item) name) =>
    [for (final item in items) searchTitleYear(name(item))];

/// Each title's year: its name's ([nameYears], from [catalogNameYears]),
/// else [known] (`knownYear`: the provider's year, else TMDB's). Cheap: no
/// regex.
List<int?> catalogYears<T>(
        List<T> items, List<int?> nameYears, int? Function(T item) known) =>
    [
      for (var i = 0; i < items.length; i++) nameYears[i] ?? known(items[i]),
    ];

/// [items] whose year ([years], same order) [filter] keeps; all of them
/// (the same list) without a filter.
List<T> keepCatalogYear<T>(
        List<T> items, List<int?> years, CatalogYearFilter? filter) =>
    filter == null
        ? items
        : [
            for (var i = 0; i < items.length; i++)
              if (filter.keeps(years[i])) items[i],
          ];

/// One Year menu row: the choice and how many titles it keeps.
typedef CatalogYearChoice = ({CatalogYearFilter filter, int count});

/// The Year menu's rows for [years] (one per title, null = unknown): every
/// decade that has a title, then every year that has one, newest first.
({List<CatalogYearChoice> decades, List<CatalogYearChoice> years})
    catalogYearChoices(Iterable<int?> years) {
  final perYear = <int, int>{};
  for (final y in years) {
    if (y != null) perYear[y] = (perYear[y] ?? 0) + 1;
  }
  final perDecade = <int, int>{};
  perYear.forEach((y, n) {
    final d = y - y % 10;
    perDecade[d] = (perDecade[d] ?? 0) + n;
  });
  List<CatalogYearChoice> rows(
          Map<int, int> counts, CatalogYearFilter Function(int) choice) =>
      [
        for (final k in counts.keys.toList()..sort((a, b) => b.compareTo(a)))
          (filter: choice(k), count: counts[k]!),
      ];
  return (
    decades: rows(perDecade, CatalogYearFilter.decade),
    years: rows(perYear, CatalogYearFilter.year),
  );
}
