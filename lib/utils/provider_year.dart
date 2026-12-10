// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// A title's year as an Xtream panel's own list gives it (cillfog,
/// LOG-2VLXYL, 1241: his Dispatcharr names carry no year, so Search's Year
/// chip and Sort had nothing to go on). Dispatcharr sends `year` and
/// `release_date` on get_vod_streams items and `releaseDate` /
/// `release_date` on get_series items (apps/output/views.py, 2026-12-08);
/// XUI and others send `releaseDate` or `releasedate` too.
library;

/// A year 1900-2099 in [raw]: a number, "2026", or a date with the year at
/// either end ("2026-01-15", "2026/01/15", "15/01/2026", "15.01.2026").
/// Null for "0", "", null, "1970-01-01" (an unset Unix date) and anything
/// else.
int? providerYearOf(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return _inRange(raw.toInt());
  final text = raw.toString().trim();
  if (text.isEmpty || text.startsWith('1970-01-01')) return null;
  final m = _yearFirst.firstMatch(text) ?? _yearLast.firstMatch(text);
  return m == null ? null : _inRange(int.parse(m.group(1)!));
}

/// The first year among an Xtream list item's fields, most specific first.
int? providerYearOfItem(Map<String, dynamic> item) {
  for (final key in _keys) {
    final year = providerYearOf(item[key]);
    if (year != null) return year;
  }
  return null;
}

const _keys = ['year', 'releaseDate', 'release_date', 'releasedate'];

/// "2026", "2026-01-15", "2026-01-15 00:00:00", "2026/01/15".
final RegExp _yearFirst =
    RegExp(r'^(\d{4})(?:$|[-/.]\d{1,2}[-/.]\d{1,2}(?:[ T].*)?$)');

/// "15/01/2026", "15.01.2026", "15-01-2026".
final RegExp _yearLast = RegExp(r'^\d{1,2}[-/.]\d{1,2}[-/.](\d{4})$');

int? _inRange(int year) => year >= 1900 && year <= 2099 ? year : null;
