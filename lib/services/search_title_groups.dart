// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Search: one result per IPTV movie / show, however many copies the
/// provider lists ("4K: You Can See Everything (2026)", "4KDV: You Can See
/// Everything (2026)", "You Can See Everything (2026)"; Discord request,
/// 2026-11-28). OK on a grouped result opens "Choose a source"
/// (`widgets/search_source_menu.dart`).
///
/// Copies match by the cleaned title ([cleanDisplayTitle]: provider quality,
/// format and language markers off, the same cleanup the title pages show)
/// folded like search folds names ([TitleSearch.key]: case, accents,
/// punctuation and spacing don't count), and by year. Only IPTV results are
/// grouped, and only the ones a search shows (a few hundred at most): Media
/// Hub titles stay their own results.
library;

import '../utils/display_title.dart';
import '../utils/title_search.dart';

/// A copy's picture quality as its provider's name gives it, best last.
/// [label] is the gold tag's text (format names, not translated).
enum TitleQuality {
  none(null),
  sd('SD'),
  hd('HD'),
  fhd('FHD'),
  hdr('HDR'),
  uhd('4K'),
  uhdHdr('4K HDR'),
  dv('4K DV');

  const TitleQuality(this.label);
  final String? label;
}

/// "DV" / "DoVi" as a whole token, also glued to 4K ("4KDV", "4K-DV").
final RegExp _dv = RegExp(
    r'(?<![A-Za-z0-9])(?:(?:4K|UHD)[-_ ]?)?(?:DV|DoVi|DOVI)(?![A-Za-z0-9])');
final RegExp _dolbyVision = RegExp(r'dolby[ -]?vision', caseSensitive: false);
final RegExp _uhd = RegExp(
    r'(?<![A-Za-z0-9])(?:4K|UHD|2160p)(?:(?=DV)|(?![A-Za-z0-9]))',
    caseSensitive: false);
final RegExp _hdr = RegExp(r'(?<![A-Za-z0-9])HDR(?:10)?\+?(?![A-Za-z0-9])',
    caseSensitive: false);
final RegExp _fhd = RegExp(
    r'(?<![A-Za-z0-9])(?:FHD|FULL ?HD|1080[pPiI])(?![A-Za-z0-9])',
    caseSensitive: false);

/// "HD" / "SD" only in capitals (like [stripReleaseTags]).
final RegExp _hd = RegExp(r'(?<![A-Za-z0-9])(?:HD|720[pP])(?![A-Za-z0-9])');
final RegExp _sd =
    RegExp(r'(?<![A-Za-z0-9])(?:SD|480[pP]|576[pP])(?![A-Za-z0-9])');

/// The best quality marker in a provider's name ("4KDV: ..." = 4K DV,
/// "... [UHD HDR]" = 4K HDR, "FHD | ..." = FHD). Same 4K / HDR tokens as
/// [qualityTagsOf], plus Dolby Vision, FHD / 1080p, HD / 720p and SD.
TitleQuality titleQualityOf(String name) {
  if (_dv.hasMatch(name) || _dolbyVision.hasMatch(name)) return TitleQuality.dv;
  final uhd = _uhd.hasMatch(name);
  final hdr = _hdr.hasMatch(name);
  if (uhd) return hdr ? TitleQuality.uhdHdr : TitleQuality.uhd;
  if (hdr) return TitleQuality.hdr;
  if (_fhd.hasMatch(name)) return TitleQuality.fhd;
  if (_hd.hasMatch(name)) return TitleQuality.hd;
  if (_sd.hasMatch(name)) return TitleQuality.sd;
  return TitleQuality.none;
}

final RegExp _dashes = RegExp('[–—]');
final RegExp _bracketYear = RegExp(r'[(\[]\s*((?:19|20)\d{2})\s*[)\]]');

/// " - 2026" / " | 2026" at the very end (a bare "Blade Runner 2049" or
/// "1917" is the title itself).
final RegExp _separatedYear = RegExp(r'\s*[-|]\s*((?:19|20)\d{2})\s*$');

/// [name] without its provider markers, and its year: "(2026)" / "[2026]"
/// anywhere, else a separated year at the end ("Title - 2026").
({String title, int? year}) searchTitleParts(String name) {
  final normalized = name.replaceAll(_dashes, '-');
  var year = switch (_bracketYear.firstMatch(normalized)) {
    final m? => int.parse(m.group(1)!),
    null => null,
  };
  var title = cleanDisplayTitle(normalized);
  if (_separatedYear.firstMatch(title) case final m?) {
    year ??= int.parse(m.group(1)!);
    final rest = title.substring(0, m.start);
    if (rest.trim().isNotEmpty) title = cleanDisplayTitle(rest);
  }
  return (title: title, year: year);
}

/// Any 1900-2099 number: a name without one has no year to find.
final RegExp _anyYear = RegExp(r'(?:19|20)\d{2}');

/// [searchTitleParts]' year alone, cheaply enough for a whole category
/// (Expand catalog's Year menu reads thousands of names): a bracketed year
/// needs no title cleanup, a name without any 19xx / 20xx number has none,
/// only the rest takes the full path.
int? searchTitleYear(String name) {
  if (_bracketYear.firstMatch(name) case final m?) {
    return int.parse(m.group(1)!);
  }
  if (!_anyYear.hasMatch(name)) return null;
  return searchTitleParts(name).year;
}

/// The key copies of one title share: the cleaned title, folded.
String searchTitleKey(String name) =>
    TitleSearch.key(searchTitleParts(name).title);

/// One search result: a title and every copy of it the search found.
class SearchTitleGroup<T> {
  const SearchTitleGroup(this.title, this.year, this.copies, this.qualities);

  /// The clean title (no year), from a copy without quality markers when
  /// there is one ("You Can See Everything").
  final String title;
  final int? year;

  /// Best picture first, search order within one quality.
  final List<T> copies;

  /// [copies]' qualities, same order.
  final List<TitleQuality> qualities;

  /// Two or more copies: the result opens "Choose a source".
  bool get hasCopies => copies.length > 1;
  T get first => copies.first;
  TitleQuality get best => qualities.first;

  /// "You Can See Everything (2026)".
  String get displayTitle => year == null ? title : '$title ($year)';

  /// The copy the viewer played last first ([playedRank]: lower = more
  /// recent, null = never played), the others as they were.
  SearchTitleGroup<T> lastPlayedFirst(int? Function(T copy) playedRank) {
    var pick = -1;
    int? best;
    for (var i = 0; i < copies.length; i++) {
      final rank = playedRank(copies[i]);
      if (rank != null && (best == null || rank < best)) {
        best = rank;
        pick = i;
      }
    }
    if (pick <= 0) return this;
    List<E> moved<E>(List<E> list) =>
        [list[pick], ...list.sublist(0, pick), ...list.sublist(pick + 1)];
    return SearchTitleGroup(title, year, moved(copies), moved(qualities));
  }
}

/// [items] (one search row's IPTV results, in search order) as one group
/// per title, ordered by each group's first copy. Copies group when their
/// [searchTitleKey] and year match. Copies without a year group together,
/// apart from any dated copy: "WAR" (a 2026 show, no year anywhere) and
/// "4K: War (1983)" are two results, never one "War (1983)" whose year
/// the undated copy may not have (cillfog, LOG-D536X5, 1240: the Year
/// filter then showed a 1983 card for 2020s). [yearOf] gives a year when
/// the name has none (the catalog's release date), so an undated name
/// whose catalog year matches still joins. A card's year is always its
/// copies'. Cheap: two regex passes per name, meant for the results
/// shown, never a whole catalog.
List<SearchTitleGroup<T>> groupSearchTitles<T>(
  List<T> items, {
  required String Function(T item) nameOf,
  int? Function(T item)? yearOf,
}) {
  final n = items.length;
  final names = [for (final item in items) nameOf(item)];
  final parts = [for (final name in names) searchTitleParts(name)];
  final years = [
    for (var i = 0; i < n; i++) parts[i].year ?? yearOf?.call(items[i]),
  ];
  final buckets = <String, List<int>>{};
  final groups = <List<int>>[];
  for (var i = 0; i < n; i++) {
    final key = TitleSearch.key(parts[i].title);
    if (key.isEmpty) {
      groups.add([i]);
    } else {
      (buckets[key] ??= []).add(i);
    }
  }
  for (final bucket in buckets.values) {
    final byYear = <int?, List<int>>{};
    for (final i in bucket) {
      (byYear[years[i]] ??= []).add(i);
    }
    groups.addAll(byYear.values);
  }
  groups.sort((a, b) => a.first - b.first);
  final qualities = <int, TitleQuality>{};
  TitleQuality qualityOf(int i) => qualities[i] ??= titleQualityOf(names[i]);
  return [
    for (final members in groups)
      () {
        final ordered = [...members]..sort((a, b) {
            final q = qualityOf(b).index - qualityOf(a).index;
            return q != 0 ? q : a - b;
          });
        final plain = members.firstWhere(
            (i) => qualityOf(i) == TitleQuality.none,
            orElse: () => members.first);
        return SearchTitleGroup<T>(
          parts[plain].title,
          years[members.firstWhere((i) => years[i] != null,
              orElse: () => members.first)],
          [for (final i in ordered) items[i]],
          [for (final i in ordered) qualityOf(i)],
        );
      }(),
  ];
}
