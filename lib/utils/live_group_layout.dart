/// Live TV group presentation that does not rewrite the provider's list.
///
/// The 24/7 categories (except any whose name contains "VOD") show as one
/// group. A short list of local and sports groups is lifted to sit under
/// Catch-up. Both are title checks, so they stay off the channel scan.
const String kLive247Channels = '24/7 Channels';

/// [title] as the groups column shows it. A hand rename already applied
/// by the caller stays as given: this only folds the provider's own name.
String shownLiveGroupTitle(String title) {
  final folded = title.toLowerCase();
  if (!folded.startsWith('24/7')) return title;
  if (folded.contains('vod')) return title;
  return kLive247Channels;
}

/// Names that sit directly under Catch-up, in this order. Compared with
/// [_foldLiveGroup] so "Local FOX" and "NCAA MEN's BASKETBALL" match.
const List<String> kGroupsBelowCatchup = [
  'local abc',
  'local cbs',
  'local cw & my',
  'local fox',
  'local ind',
  'local nbc',
  'local pbs',
  'ncaa baseball',
  'ncaa mens basketball',
  'ncaaf',
  'nhl',
  'nfhs network',
  'sec+ / acc extra',
  'espn+',
  'disney+ events',
];

String _foldLiveGroup(String title) => title
    .toLowerCase()
    .replaceAll(RegExp("[’']"), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// [groups] split into the rows that belong under Catch-up and the rest,
/// in their existing order. NFL groups (a name starting with "NFL") follow
/// the named rows, A–Z. Groups whose name starts with "18+" go at the
/// very end. The rest are untouched.
({List<T> lead, List<T> rest}) splitPinnedLiveGroups<T>(
    List<T> groups, String Function(T) titleOf) {
  final rank = {
    for (var i = 0; i < kGroupsBelowCatchup.length; i++) kGroupsBelowCatchup[i]: i,
  };
  final named = <(int, T)>[];
  final nfl = <(int, T)>[];
  final adult = <(int, T)>[];
  final rest = <T>[];
  for (var i = 0; i < groups.length; i++) {
    final group = groups[i];
    final key = _foldLiveGroup(titleOf(group));
    final at = rank[key];
    if (at != null) {
      named.add((i, group));
    } else if (key.startsWith('nfl')) {
      nfl.add((i, group));
    } else if (key.startsWith('18+')) {
      adult.add((i, group));
    } else {
      rest.add(group);
    }
  }
  named.sort((a, b) {
    final byRank = rank[_foldLiveGroup(titleOf(a.$2))]!
        .compareTo(rank[_foldLiveGroup(titleOf(b.$2))]!);
    return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
  });
  int byName((int, T) a, (int, T) b) {
    final order =
        titleOf(a.$2).toLowerCase().compareTo(titleOf(b.$2).toLowerCase());
    return order != 0 ? order : a.$1.compareTo(b.$1);
  }

  nfl.sort(byName);
  adult.sort(byName);
  return (
    lead: [...named.map((e) => e.$2), ...nfl.map((e) => e.$2)],
    rest: [...rest, ...adult.map((e) => e.$2)],
  );
}
