// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

library;

class GoneSeries {
  GoneSeries._();

  static final Set<String> _ids = {};

  static bool has(String id) => _ids.contains(id);

  static bool add(String id) => _ids.add(id);

  static bool remove(String id) => _ids.remove(id);

  static void forget(String playlistId) =>
      _ids.removeWhere((id) => id.startsWith('$playlistId::'));

  static bool get isEmpty => _ids.isEmpty;

  static List<T> without<T>(List<T> items, String Function(T) idOf) {
    if (_ids.isEmpty || !items.any((s) => _ids.contains(idOf(s)))) {
      return items;
    }
    return [
      for (final s in items)
        if (!_ids.contains(idOf(s))) s
    ];
  }

  static void debugReset() => _ids.clear();
}

class SeriesGoneError implements Exception {
  const SeriesGoneError(this.cause);
  final Object cause;
  @override
  String toString() => 'SeriesGoneError: $cause';
}
