import '../models/channel.dart';
import '../models/xtream_series.dart';

enum CatalogSort { none, aToZ, zToA, rating, addedDate, tmdb }

CatalogSort catalogSortFrom(String? name) =>
    CatalogSort.values.where((m) => m.name == name).firstOrNull ??
    CatalogSort.none;

extension CatalogSortQuery on CatalogSort {

  String? get orderBy => switch (this) {
        CatalogSort.none => null,
        CatalogSort.aToZ => 'name COLLATE NOCASE ASC',
        CatalogSort.zToA => 'name COLLATE NOCASE DESC',
        CatalogSort.rating =>
          "(rating IS NULL OR rating = '') ASC, CAST(rating AS REAL) DESC",
        CatalogSort.addedDate => 'added_at IS NULL ASC, added_at DESC',
        CatalogSort.tmdb => 'release_date IS NULL ASC, release_date DESC',
      };
}

List<Channel> sortCatalogChannels(List<Channel> items, CatalogSort sort) =>
    _sorted(items, sort, (c) => c.name, (c) => c.rating, (c) => c.addedAt,
        (c) => c.releaseDate);

List<XtreamSeries> sortCatalogSeries(
        List<XtreamSeries> items, CatalogSort sort) =>
    _sorted(items, sort, (s) => s.name, (s) => s.rating, (s) => s.addedAt,
        (s) => s.releaseDate);

List<T> _sorted<T>(
  List<T> items,
  CatalogSort sort,
  String Function(T) name,
  String? Function(T) rating,
  DateTime? Function(T) added,
  DateTime? Function(T) released,
) {
  final sorted = List<T>.from(items);
  switch (sort) {
    case CatalogSort.none:
      break;
    case CatalogSort.aToZ:
      sorted.sort(
          (a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase()));
    case CatalogSort.zToA:
      sorted.sort(
          (a, b) => name(b).toLowerCase().compareTo(name(a).toLowerCase()));
    case CatalogSort.rating:
      sorted.sort((a, b) => (double.tryParse(rating(b) ?? '') ?? -1)
          .compareTo(double.tryParse(rating(a) ?? '') ?? -1));
    case CatalogSort.addedDate:
      sorted.sort((a, b) => _newestFirst(added(a), added(b)));
    case CatalogSort.tmdb:

      sorted.sort((a, b) => _newestFirst(released(a), released(b)));
  }
  return sorted;
}

int _newestFirst(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}
