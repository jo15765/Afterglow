// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

library;

import '../utils/display_title.dart';
import '../utils/title_search.dart';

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

final RegExp _hd = RegExp(r'(?<![A-Za-z0-9])(?:HD|720[pP])(?![A-Za-z0-9])');
final RegExp _sd =
    RegExp(r'(?<![A-Za-z0-9])(?:SD|480[pP]|576[pP])(?![A-Za-z0-9])');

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

final RegExp _separatedYear = RegExp(r'\s*[-|]\s*((?:19|20)\d{2})\s*$');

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

final RegExp _anyYear = RegExp(r'(?:19|20)\d{2}');

int? searchTitleYear(String name) {
  if (_bracketYear.firstMatch(name) case final m?) {
    return int.parse(m.group(1)!);
  }
  if (!_anyYear.hasMatch(name)) return null;
  return searchTitleParts(name).year;
}

String searchTitleKey(String name) =>
    TitleSearch.key(searchTitleParts(name).title);

class SearchTitleGroup<T> {
  const SearchTitleGroup(this.title, this.year, this.copies, this.qualities);

  final String title;
  final int? year;

  final List<T> copies;

  final List<TitleQuality> qualities;

  bool get hasCopies => copies.length > 1;
  T get first => copies.first;
  TitleQuality get best => qualities.first;

  String get displayTitle => year == null ? title : '$title ($year)';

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
