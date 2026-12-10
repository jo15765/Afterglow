// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Shows whose provider answers get_series_info with HTTP 404 (cillfog,
/// LOG-D536X5, 1240: "4K: War (1983)", a movie his provider also lists
/// under TV Shows; its movie copy plays). Kept for the app run: the TV
/// Shows rows, Expand catalog and Search leave them out after the first
/// try, and the show page says why instead of "Failed to load episodes".
/// Never saved: the provider may fix its list. A show comes back when it
/// loads again (Favourites, Continue Watching), when its playlist is
/// updated, or at the next run (an Android TV box can keep one for days).
library;

class GoneSeries {
  GoneSeries._();

  static final Set<String> _ids = {};

  /// [id] = the composite `XtreamSeries.id` (playlist + series id).
  static bool has(String id) => _ids.contains(id);

  /// True when [id] is new.
  static bool add(String id) => _ids.add(id);

  /// It loaded after all. True when it was gone.
  static bool remove(String id) => _ids.remove(id);

  /// Update Content: [playlistId]'s shows are tried again.
  static void forget(String playlistId) =>
      _ids.removeWhere((id) => id.startsWith('$playlistId::'));

  static bool get isEmpty => _ids.isEmpty;

  /// [items] without the gone shows, the same list when none is.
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

/// The show page's error when [GoneSeries] took the show.
class SeriesGoneError implements Exception {
  const SeriesGoneError(this.cause);
  final Object cause;
  @override
  String toString() => 'SeriesGoneError: $cause';
}
