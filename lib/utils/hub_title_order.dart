import '../l10n/l10n.dart';
import '../models/archive_models.dart';

enum HubReleaseTag {

  comingSoon,

  isNew;

  String get label => switch (this) {
        HubReleaseTag.comingSoon => tr('Coming soon'),
        HubReleaseTag.isNew => tr('NEW'),
      };
}

const int hubNewDays = 30;

HubReleaseTag? hubReleaseTag(ArchiveMeta meta, DateTime today) {
  final day = meta.releaseDate;
  if (day == null) return null;
  final d = DateTime(today.year, today.month, today.day);
  if (!meta.hasReleaseDay) {
    return day.year > d.year ? HubReleaseTag.comingSoon : null;
  }
  if (day.isAfter(d)) return HubReleaseTag.comingSoon;
  if (d.difference(day).inDays <= hubNewDays) return HubReleaseTag.isNew;
  return null;
}

String? hubReleaseLabel(ArchiveMeta meta) =>
    hubReleaseTag(meta, DateTime.now())?.label;

enum HubSort {

  source,

  newest,

  oldest,

  popular,

  rating,

  aToZ;

  String get label => switch (this) {
        HubSort.source => tr('Default'),
        HubSort.newest => tr('Newest'),
        HubSort.oldest => tr('Oldest'),
        HubSort.popular => tr('Most popular'),
        HubSort.rating => tr('Rating (high to low)'),
        HubSort.aToZ => tr('A to Z'),
      };
}

double? _rating(ArchiveMeta m) => double.tryParse(m.rating ?? '');

List<int> hubSortOrder(List<ArchiveMeta> items, HubSort sort) {
  final idx = [for (var i = 0; i < items.length; i++) i];
  if (sort == HubSort.source) return idx;

  final List<Comparable<Object?>?> values = [
    for (final m in items)
      switch (sort) {
        HubSort.newest || HubSort.oldest => m.releaseDate,
        HubSort.popular => m.popularity,
        HubSort.rating => _rating(m),
        HubSort.aToZ => m.name.toLowerCase(),
        HubSort.source => null,
      } as Comparable<Object?>?
  ];
  final descending = sort == HubSort.newest ||
      sort == HubSort.popular ||
      sort == HubSort.rating;
  idx.sort((a, b) {
    final x = values[a], y = values[b];
    if (x == null && y == null) return a.compareTo(b);
    if (x == null) return 1;
    if (y == null) return -1;
    final c = descending ? y.compareTo(x) : x.compareTo(y);
    return c != 0 ? c : a.compareTo(b);
  });
  return idx;
}

bool hubHasPopularity(List<ArchiveMeta> items) =>
    items.any((m) => m.popularity != null);

int? hubDecade(ArchiveMeta meta) {
  final y = meta.releaseDate?.year ??
      int.tryParse(
          RegExp(r'\d{4}').firstMatch(meta.year ?? '')?.group(0) ?? '');
  return y == null ? null : y - y % 10;
}

List<int> hubDecades(List<ArchiveMeta> items) =>
    ({for (final m in items) hubDecade(m)}..remove(null)).cast<int>().toList()
      ..sort((a, b) => b.compareTo(a));

List<String> hubGenres(List<ArchiveMeta> items) {
  final count = <String, int>{};
  for (final m in items) {
    for (final g in m.genres.toSet()) {
      count[g] = (count[g] ?? 0) + 1;
    }
  }
  return count.keys.toList()
    ..sort((a, b) {
      final c = count[b]!.compareTo(count[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
}

String hubDecadeLabel(int decade) => tr('{n}s', {'n': decade});

String hubGenreName(String genre) {
  final key = 'genre.$genre';
  final s = tr(key);
  return s == key ? genre : s;
}

extension HubReleaseTagOf on ArchiveMeta {
  HubReleaseTag? get releaseTag => hubReleaseTag(this, DateTime.now());
}
