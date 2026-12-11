import '../l10n/l10n.dart';
import '../services/search_title_groups.dart';

class CatalogYearFilter {
  const CatalogYearFilter.decade(int decade)
      : value = decade - decade % 10,
        isDecade = true;
  const CatalogYearFilter.year(int year)
      : value = year,
        isDecade = false;

  final int value;
  final bool isDecade;

  bool keeps(int? year) =>
      year != null && (isDecade ? year - year % 10 == value : year == value);

  String get label => isDecade ? tr('{n}s', {'n': value}) : '$value';

  @override
  bool operator ==(Object other) =>
      other is CatalogYearFilter &&
      other.value == value &&
      other.isDecade == isDecade;

  @override
  int get hashCode => Object.hash(value, isDecade);
}

List<int?> catalogNameYears<T>(List<T> items, String Function(T item) name) =>
    [for (final item in items) searchTitleYear(name(item))];

List<int?> catalogYears<T>(
        List<T> items, List<int?> nameYears, int? Function(T item) known) =>
    [
      for (var i = 0; i < items.length; i++) nameYears[i] ?? known(items[i]),
    ];

List<T> keepCatalogYear<T>(
        List<T> items, List<int?> years, CatalogYearFilter? filter) =>
    filter == null
        ? items
        : [
            for (var i = 0; i < items.length; i++)
              if (filter.keeps(years[i])) items[i],
          ];

typedef CatalogYearChoice = ({CatalogYearFilter filter, int count});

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
