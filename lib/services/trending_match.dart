import 'catalog_database.dart';
import 'tmdb_enrichment_service.dart';

Future<List<({TmdbTrendingItem item, TitleCandidate row})>> matchTrending({
  required List<TmdbTrendingItem> items,
  required List<List<String>> terms,
  required List<TitleCandidate> rows,
  required bool Function(TitleCandidate row) hidden,
  Set<String> claimed = const {},
}) async {
  final byKey = <String, List<int>>{};
  for (var i = 0; i < items.length; i++) {
    if (terms[i].isEmpty) continue;
    final original = items[i].originalTitle;
    for (final key in {
      TmdbEnrichmentService.titleKey(items[i].title),
      if (original != null) TmdbEnrichmentService.titleKey(original),
    }) {
      if (key.isNotEmpty) (byKey[key] ??= []).add(i);
    }
  }
  final found = List.generate(items.length, (_) => <TitleCandidate>[]);

  final busy = Stopwatch()..start();
  for (final row in rows) {
    if (busy.elapsedMilliseconds >= 8) {
      await Future<void>.delayed(Duration.zero);
      busy.reset();
    }
    final candidates = byKey[TmdbEnrichmentService.titleKey(row.name)];
    if (candidates == null || hidden(row)) continue;
    for (final i in candidates) {
      final item = items[i];
      if (terms[i].every(row.searchName.contains) &&
          TmdbEnrichmentService.sameTitle(
              tmdbId: item.tmdbId,
              tmdbTitle: item.title,
              originalTitle: item.originalTitle,
              tmdbYear: item.releaseDate?.year,
              name: row.name,
              otherTmdb: row.tmdbId,
              otherDate: row.releaseDate)) {
        found[i].add(row);
      }
    }
  }
  final used = {...claimed};
  final picks = <({TmdbTrendingItem item, TitleCandidate row})>[];
  for (var i = 0; i < items.length; i++) {
    for (final row in found[i]) {
      if (!used.add(row.id)) continue;
      picks.add((item: items[i], row: row));
      break;
    }
  }
  return picks;
}
