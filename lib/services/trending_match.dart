import 'catalog_database.dart';
import 'tmdb_enrichment_service.dart';

/// What's New: which catalog title is each of TMDB's trending [items].
///
/// [terms] are the words each item was searched with (same order); [rows]
/// is what one catalog pass found for all of them. For every item, in
/// trending order, the first row that holds its words, is the same title
/// ([TmdbEnrichmentService.sameTitle]) and isn't [hidden]. A row stands for
/// one item only, and none in [claimed] is used again.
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
  // A short title ("It") finds thousands of rows: the screen keeps drawing.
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
