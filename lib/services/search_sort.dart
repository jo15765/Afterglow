// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import '../utils/title_search.dart';

/// Search's Sort chip on Movies / TV Shows (cillfog, Discord suggestion
/// "Add sorting / filtering to search", 2026-12-08). Best match is the
/// catalog's own ranking (the title itself first); the others reorder the
/// matched titles. Remembered per viewer and category.
enum SearchSort {
  best('best'),
  newest('newest'),
  oldest('oldest'),
  az('az'),
  za('za');

  const SearchSort(this.id);

  /// Saved; never rename.
  final String id;

  String get label => switch (this) {
        SearchSort.best => tr('Best match'),
        SearchSort.newest => tr('Newest first'),
        SearchSort.oldest => tr('Oldest first'),
        SearchSort.az => tr('A to Z'),
        SearchSort.za => tr('Z to A'),
      };

  static SearchSort of(String? id) =>
      values.where((s) => s.id == id).firstOrNull ?? SearchSort.best;
}

/// [items] in [sort]'s order (a new list; [SearchSort.best] = as given).
/// Newest / oldest: by [year] (the year in the name, else the release
/// date), then [added]; titles with neither last; equal ones keep their
/// ranking order.
List<T> sortSearchResults<T>(List<T> items, SearchSort sort,
    {required String Function(T item) name,
    required int? Function(T item) year,
    DateTime? Function(T item)? added}) {
  if (sort == SearchSort.best || items.length < 2) return items;
  final keyed = [
    for (final (i, item) in items.indexed)
      (
        i: i,
        item: item,
        year: year(item),
        added: added?.call(item)?.millisecondsSinceEpoch,
        name: sort == SearchSort.az || sort == SearchSort.za
            ? TitleSearch.fold(name(item))
            : '',
      )
  ];
  int nullsLast(int? a, int? b, {required bool descending}) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }

  keyed.sort((a, b) {
    final c = switch (sort) {
      SearchSort.newest => nullsLast(a.year, b.year, descending: true) != 0
          ? nullsLast(a.year, b.year, descending: true)
          : nullsLast(a.added, b.added, descending: true),
      SearchSort.oldest => nullsLast(a.year, b.year, descending: false) != 0
          ? nullsLast(a.year, b.year, descending: false)
          : nullsLast(a.added, b.added, descending: false),
      SearchSort.az => a.name.compareTo(b.name),
      SearchSort.za => b.name.compareTo(a.name),
      SearchSort.best => 0,
    };
    return c != 0 ? c : a.i - b.i;
  });
  return [for (final k in keyed) k.item];
}
