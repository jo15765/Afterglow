// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

library;

int? providerYearOf(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return _inRange(raw.toInt());
  final text = raw.toString().trim();
  if (text.isEmpty || text.startsWith('1970-01-01')) return null;
  final m = _yearFirst.firstMatch(text) ?? _yearLast.firstMatch(text);
  return m == null ? null : _inRange(int.parse(m.group(1)!));
}

int? providerYearOfItem(Map<String, dynamic> item) {
  for (final key in _keys) {
    final year = providerYearOf(item[key]);
    if (year != null) return year;
  }
  return null;
}

const _keys = ['year', 'releaseDate', 'release_date', 'releasedate'];

final RegExp _yearFirst =
    RegExp(r'^(\d{4})(?:$|[-/.]\d{1,2}[-/.]\d{1,2}(?:[ T].*)?$)');

final RegExp _yearLast = RegExp(r'^\d{1,2}[-/.]\d{1,2}[-/.](\d{4})$');

int? _inRange(int year) => year >= 1900 && year <= 2099 ? year : null;
