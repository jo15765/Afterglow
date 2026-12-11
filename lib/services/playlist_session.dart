import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' show ClientException;

import '../models/channel.dart';
import '../models/m3u_group.dart';
import '../models/playlist_profile.dart';
import '../models/series_details.dart';
import '../models/vod_details.dart';
import '../models/xtream_category.dart';
import '../models/xtream_series.dart';
import '../utils/adult_groups.dart';
import '../utils/catalog_sort.dart';
import '../utils/channel_name_matching.dart';
import '../utils/constants.dart';
import '../utils/live_group_layout.dart';
import 'catalog_database.dart';
import 'dispatcharr.dart';
import 'gone_series.dart';
import 'channel_name_events.dart';
import 'm3u_import.dart';
import 'm3u_parser.dart';
import 'startup_jobs.dart';
import 'storage_service.dart';
import 'xtream_api_service.dart';
import 'xtream_bulk_list.dart';
import '../l10n/l10n.dart';
import 'perf_diagnostics.dart';
import 'playlist_edits.dart';
import 'playlist_user_agent.dart';
import 'saved_live_channels.dart';
import 'tuliprox.dart';

class PlaylistSession {
  PlaylistSession({
    required this.profile,
    required this.storage,
    required this.catalogDb,
    required this.favoriteIds,
    required this.favoriteSeriesIds,
    required this.isRestrictedViewer,
    required this.onNotify,
    this.onLane,
    this.myGroupOf,
  }) {

    if (isRestrictedViewer()) hiddenGroups = _kidsHidden();

    groupLocks = storage.getGroupLocks(profile.id);
    _refreshLocks();
  }

  final String? Function(Channel)? myGroupOf;

  bool Function(String title)? isOwnGroup;

  PlaylistProfile profile;
  final StorageService storage;
  final CatalogDatabase catalogDb;

  final Set<String> Function() favoriteIds;
  final Set<String> Function() favoriteSeriesIds;

  final bool Function() isRestrictedViewer;

  final VoidCallback onNotify;

  final VoidCallback? onLane;

  void _pingProgress() {
    if (catalogLanes && onLane != null) {
      onLane!();
    } else {
      onNotify();
    }
  }

  bool _listLoading = false;

  int _categoryLoads = 0;

  bool get isLoading => _listLoading || _categoryLoads > 0;
  String? error;
  DateTime? lastLoaded;
  String? loadingPhase;

  int? downloadPercent;

  int downloadCount = 0;

  bool catalogLanes = false;
  int livePercent = 0;
  int liveCount = 0;
  int moviePercent = 0;
  int movieCount = 0;
  int showPercent = 0;
  int showCount = 0;

  int get catalogPercent =>
      ((livePercent + moviePercent + showPercent) / 3).round().clamp(0, 100);

  bool _downloadLive = false;
  DateTime? _downloadNoted;

  void _noteDownload(int received, int? total, int items) {
    if (!_downloadLive) return;
    final percent = (total == null || total <= 0)
        ? null
        : (received * 100 ~/ total).clamp(0, 100);
    final now = DateTime.now();
    if (percent == downloadPercent &&
        items == downloadCount &&
        _downloadNoted != null &&
        now.difference(_downloadNoted!) < const Duration(milliseconds: 400)) {
      return;
    }
    _downloadNoted = now;
    downloadPercent = percent;
    downloadCount = items;
    loadingPhase = tr('Downloading playlist...');
    onNotify();
  }

  void _clearDownloadProgress() {
    _downloadLive = false;
    downloadPercent = null;
    downloadCount = 0;
    _downloadNoted = null;
  }

  final _laneNoted = <String, DateTime>{};

  int _laneNow(String lane) => switch (lane) {
        'live' => livePercent,
        'movies' => moviePercent,
        _ => showPercent,
      };

  int _stepped(String lane, int? exact, int items) {
    if (exact != null && exact >= 100) return 100;
    final fromBytes = exact == null ? 0 : (exact ~/ 5) * 5;
    var fromCount = 0;
    var n = items;
    while (n >= 2 && fromCount < 95) {
      n ~/= 2;
      fromCount += 5;
    }
    final target = fromBytes > fromCount ? fromBytes : fromCount;
    final current = _laneNow(lane);
    final capped = target.clamp(0, 95);
    return capped < current ? current : capped;
  }

  void _setLane(String lane, int? percent, int items) {
    final shown = _stepped(lane, percent, items);
    switch (lane) {
      case 'live':
        livePercent = shown;
        liveCount = items;
      case 'movies':
        moviePercent = shown;
        movieCount = items;
      case 'shows':
        showPercent = shown;
        showCount = items;
    }
  }

  void _noteLane(String lane, int received, int? total, int items) {
    final percent = (total == null || total <= 0)
        ? null
        : (received * 100 ~/ total).clamp(0, 99);
    final now = DateTime.now();
    final prev = _laneNoted[lane];
    final same = switch (lane) {
      'live' => liveCount == items && livePercent == (percent ?? livePercent),
      'movies' =>
        movieCount == items && moviePercent == (percent ?? moviePercent),
      _ => showCount == items && showPercent == (percent ?? showPercent),
    };
    if (same &&
        prev != null &&
        now.difference(prev) < const Duration(milliseconds: 400)) {
      return;
    }
    _laneNoted[lane] = now;
    _setLane(lane, percent, items);
    _pingProgress();
  }

  void _finishLane(String lane, int items) {
    _laneNoted.remove(lane);
    _setLane(lane, 100, items);
    _pingProgress();
  }
  Map<String, int>? lastLoadSummary;

  bool isWarmingCatalog = false;
  int warmCatalogDone = 0;
  int warmCatalogTotal = 0;
  int vodCatalogDone = 0;
  int vodCatalogTotal = 0;
  int seriesCatalogDone = 0;
  int seriesCatalogTotal = 0;

  Set<String> _savedHidden = {};
  Set<String> get savedHiddenGroups => _savedHidden;

  Set<String> get hiddenGroups => lockedNow.isEmpty
      ? _savedHidden
      : (_hiddenView ??= _HiddenAndLocked(this, _savedHidden));
  set hiddenGroups(Set<String> value) {
    _savedHidden = value;
    _hiddenView = null;
  }

  Set<String>? _hiddenView;

  Set<String> favoritedGroups = {};

  Map<String, String> groupColors = {};

  Map<String, List<String>> groupOrder = {};

  Map<String, List<String>> channelOrder = {};

  int channelOrderVersion = 0;

  Set<String> hiddenChannels = {};

  PlaylistEdits edits = PlaylistEdits();

  bool viewerStateLoaded = false;

  _EditsIds _editsSeen = _EditsIds.of(PlaylistEdits());

  final Set<String> _touched = {};

  Set<String> takeTouched() {
    final out = {..._touched};
    _touched.clear();
    return out;
  }

  Set<String> editHidden = {};

  Set<String> mergeHidden = {};

  Set<String> mergeHiddenGroups = {};

  void Function()? onEditsApplied;

  bool isOwnHidden(String rawId) =>
      hiddenChannels.contains(rawId) || editHidden.contains(rawId);

  bool isLiveHidden(String rawId) =>
      isOwnHidden(rawId) || mergeHidden.contains(rawId);

  Iterable<Channel> get allLiveChannels =>
      isXtream ? liveChannels : m3uEntriesOf('tv');

  List<Channel> m3uEntriesOf(String category) =>
      _m3uList.byTab[category] ?? const [];

  M3uList get _m3uList {
    final split = _split;
    if (split != null && identical(split.channels, channels)) return split;
    return _split = M3uList(channels);
  }

  M3uList? _split;

  Map<String, int> _firstSeen = {};
  bool _firstSeenLoaded = false;

  DateTime? addedAtOf(Channel c) {
    if (c.addedAt != null) return c.addedAt;
    final ms = _firstSeen[c.rawId];
    return ms == null || ms == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> _trackFirstSeen() async {
    final live = allLiveChannels.where((c) => c.addedAt == null).toList();
    if (live.isEmpty) return;
    final name = _cacheName(AppConstants.cacheFileLiveFirstSeen);
    if (!_firstSeenLoaded) {
      _firstSeenLoaded = true;
      try {

        final path = await storage.cacheFilePath(name);
        if (path != null) _firstSeen = await compute(_readFirstSeen, path);
      } catch (_) {
        _firstSeen = {};
      }
    }
    final baseline = _firstSeen.isEmpty;
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (final c in live) {
      if (_firstSeen.containsKey(c.rawId)) continue;
      _firstSeen[c.rawId] = baseline ? 0 : now;
      changed = true;
    }
    if (changed) {
      try {
        await storage.writeCacheFile(
            name, await compute(_encodeFirstSeen, _firstSeen));
      } catch (_) {}
    }
  }

  void applyEdits({Set<String>? hidden}) {
    final sw = Stopwatch()..start();
    try {
      editHidden = hidden ?? edits.apply(allLiveChannels);
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}]: editor layer skipped: $e');
      editHidden = {};
    }
    final applied = sw.elapsedMilliseconds;
    onEditsApplied?.call();

    if (sw.elapsedMilliseconds >= 200) {
      final e = edits;
      final rules = e.rules.where((r) => r.enabled);
      debugPrint('EditsApply: playlist=${profile.id} '
          'n=${allLiveChannels.length} '
          'apply=${applied}ms after=${sw.elapsedMilliseconds - applied}ms '
          'hidden=${editHidden.length} names=${e.names.length} '
          'rules=${rules.where((r) => r.type == 'replace').length}r/'
          '${rules.where((r) => r.type == 'hide').length}h '
          'lower=${e.hideLowerCopies} separators=${e.hideSeparators} '
          'groupNames=${e.groupNames.length}');
    }
    unawaited(_trackFirstSeen());
  }

  Future<void> setTvGroupLayout(
      {List<String>? order, Set<String>? hidden}) async {
    if (order != null) {
      groupOrder['tv'] = order;
      await storage.setGroupOrder(profile.id, 'tv', order);
    }
    if (hidden != null && !isRestrictedViewer()) {
      final tvTitles = {for (final g in _providerTvGroups) g.title};
      hiddenGroups = {
        ..._savedHidden.where((t) => !tvTitles.contains(t)),
        ...hidden.where(tvTitles.contains),
      };
      await storage.setHiddenGroups(profile.id, _savedHidden);
    }
    onNotify();
  }

  Future<String?> renameLiveGroup(String shown, String name) async {
    final providers = [
      for (final t in sourceTvGroupTitles.toSet())
        if (edits.groupTitle(t) == shown) t
    ];
    if (providers.isEmpty) return null;
    var wanted = name.trim();
    if (wanted.length > 120) wanted = wanted.substring(0, 120);

    final to = wanted.isEmpty ? edits.ruleGroupTitle(providers.first) : wanted;

    final staysShown = to != shown &&
        !hiddenGroups.contains(to) &&
        tvGroups.any((g) => g.title == to);

    final next = PlaylistEdits.fromJson(edits.toJson());
    for (final t in providers) {
      final target = wanted.isEmpty ? next.ruleGroupTitle(t) : wanted;
      if (target == next.ruleGroupTitle(t)) {
        next.groupNames.remove(t);
      } else {
        next.groupNames[t] = target;
      }
    }
    await saveEdits(next);
    await carryLiveGroupState(shown, to, staysShown: staysShown);
    return to;
  }

  Future<void> carryLiveGroupState(String from, String to,
      {bool staysShown = false}) async {
    if (from == to) return;
    final order = groupOrder['tv'];
    if (order != null && order.contains(from)) {
      final next = [...order];
      final at = next.indexOf(from);
      if (next.contains(to)) {
        next.removeAt(at);
      } else {
        next[at] = to;
      }
      groupOrder['tv'] = next;
      await storage.setGroupOrder(profile.id, 'tv', next);
    }

    if (!isRestrictedViewer()) {
      final hidden = _savedHidden.contains(from) && !staysShown;
      if (_savedHidden.contains(from) || _savedHidden.contains(to)) {
        final next = {..._savedHidden}..remove(from);
        if (hidden) {
          next.add(to);
        } else {
          next.remove(to);
        }
        hiddenGroups = next;
        await storage.setHiddenGroups(profile.id, _savedHidden);
      }
    }
    if (favoritedGroups.remove(from)) {
      favoritedGroups.add(to);
      await storage.setFavoritedGroups(profile.id, favoritedGroups);
    }
    if (groupColors[from] case final color?) {
      groupColors = {...groupColors}..remove(from);
      groupColors.putIfAbsent(to, () => color);
      await storage.setGroupColors(profile.id, groupColors);
    }
    if (channelOrder.remove(from) case final ids?) {
      channelOrder.putIfAbsent(to, () => ids);
      channelOrderVersion++;
      await storage.setChannelOrder(profile.id, channelOrder);
    }
    onNotify();
  }

  Future<Map<String, String>> carryRuleRenames(PlaylistEdits before) async {
    final olds = <String, List<String>>{};
    var changed = false;
    for (final t in sourceTvGroupTitles.toSet()) {
      if (before.groupNames[t] != edits.groupNames[t]) continue;
      final o = before.groupTitle(t), n = edits.groupTitle(t);
      if (o != n) changed = true;
      final list = olds.putIfAbsent(n, () => []);
      if (!list.contains(o)) list.add(o);
    }
    if (!changed) return const {};
    olds.removeWhere((n, list) => list.length == 1 && list.first == n);
    final newTitles = {for (final g in _providerTvGroups) g.title};
    final moves = <String, String>{
      for (final e in olds.entries)
        for (final o in e.value)
          if (!newTitles.contains(o)) o: e.key,
    };
    final order = groupOrder['tv'];
    if (order != null) {
      final next = <String>[];
      for (final x in order) {
        final t = newTitles.contains(x) ? x : (moves[x] ?? x);
        if (!next.contains(t)) next.add(t);
      }
      groupOrder['tv'] = next;
      await storage.setGroupOrder(profile.id, 'tv', next);
    }
    if (!isRestrictedViewer()) {
      final hidden = {..._savedHidden}..removeAll(moves.keys);
      for (final e in olds.entries) {
        if (e.value.every(_savedHidden.contains)) {
          hidden.add(e.key);
        } else {
          hidden.remove(e.key);
        }
      }
      if (hidden.length != _savedHidden.length ||
          !hidden.containsAll(_savedHidden)) {
        hiddenGroups = hidden;
        await storage.setHiddenGroups(profile.id, _savedHidden);
      }
    }
    if (moves.keys.any(favoritedGroups.contains)) {
      for (final e in moves.entries) {
        if (favoritedGroups.remove(e.key)) favoritedGroups.add(e.value);
      }
      await storage.setFavoritedGroups(profile.id, favoritedGroups);
    }
    if (moves.keys.any(groupColors.containsKey)) {
      final colors = {...groupColors};
      for (final e in moves.entries) {
        if (colors.remove(e.key) case final c?) {
          colors.putIfAbsent(e.value, () => c);
        }
      }
      groupColors = colors;
      await storage.setGroupColors(profile.id, groupColors);
    }
    if (moves.keys.any(channelOrder.containsKey)) {
      for (final e in moves.entries) {
        if (channelOrder.remove(e.key) case final ids?) {
          channelOrder.putIfAbsent(e.value, () => ids);
        }
      }
      channelOrderVersion++;
      await storage.setChannelOrder(profile.id, channelOrder);
    }
    onNotify();
    return moves;
  }

  Future<void> saveEdits(PlaylistEdits next) async {
    _touched.addAll(_editsSeen.touched(next, '${profile.id}::'));
    _editsSeen = _EditsIds.of(next);
    edits = next;
    applyEdits();
    await storage.setPlaylistEditsJson(profile.id, next.encode());
    onNotify();
  }

  Iterable<String> lineIdsInUse() sync* {
    for (final ids in channelOrder.values) {
      for (final id in ids) {
        if (SavedLiveKey.isFollowedId(id)) yield id;
      }
    }
    final e = edits;
    for (final ids in [
      hiddenChannels,
      e.names.keys,
      e.logos.keys,
      e.hidden,
      e.shown,
      e.fallbacks.keys,
    ]) {
      for (final id in ids) {
        if (SavedLiveKey.isFollowedId(id)) yield id;
      }
    }
  }

  ({int order, int hidden, int edits}) followIds(
      {Map<String, String> raw = const {},
      Map<String, String> ids = const {}}) {
    if (!viewerStateLoaded) {

      if (ids.isEmpty) return (order: 0, hidden: 0, edits: 0);
      final stored =
          PlaylistEdits.decode(storage.getPlaylistEditsJson(profile.id));
      var changed = 0;
      for (final f in stored.fallbacks.entries.toList()) {
        final list = SavedLiveChannels.followList(f.value, ids);
        if (identical(list, f.value)) continue;
        stored.fallbacks[f.key] = list;
        changed++;
      }
      if (changed > 0) {
        unawaited(storage.setPlaylistEditsJson(profile.id, stored.encode()));
      }
      return (order: 0, hidden: 0, edits: changed);
    }
    var ordered = 0, hid = 0, edited = 0;
    if (raw.isNotEmpty) {
      final next = <String, List<String>>{};
      for (final e in channelOrder.entries) {
        ordered += e.value.where(raw.containsKey).length;
        next[e.key] = SavedLiveChannels.followList(e.value, raw);
      }
      if (ordered > 0) {
        channelOrder = next;
        channelOrderVersion++;
        unawaited(storage.setChannelOrder(profile.id, channelOrder));
      }
      hid = hiddenChannels.where(raw.containsKey).length;
      if (hid > 0) {
        hiddenChannels = SavedLiveChannels.followSet(hiddenChannels, raw);
        unawaited(storage.setHiddenChannels(profile.id, hiddenChannels));
      }
    }
    final e = edits;
    int moved(Iterable<String> keys) => keys.where(raw.containsKey).length;
    edited = moved(e.names.keys) +
        moved(e.logos.keys) +
        moved(e.hidden) +
        moved(e.shown) +
        moved(e.probes.keys) +
        moved(e.fallbacks.keys);
    final fallbacks = <String, List<String>>{};
    for (final f in SavedLiveChannels.followKeys(e.fallbacks, raw).entries) {
      final list = SavedLiveChannels.followList(f.value, ids);
      if (!identical(list, f.value)) edited++;
      fallbacks[f.key] = list;
    }
    if (edited > 0) {
      edits = PlaylistEdits(
        names: SavedLiveChannels.followKeys(e.names, raw),
        logos: SavedLiveChannels.followKeys(e.logos, raw),
        hidden: SavedLiveChannels.followSet(e.hidden, raw),
        shown: SavedLiveChannels.followSet(e.shown, raw),
        fallbacks: fallbacks,
        rules: e.rules,
        probes: SavedLiveChannels.followKeys(e.probes, raw),
        groupNames: e.groupNames,
        hideLowerCopies: e.hideLowerCopies,
        hideSeparators: e.hideSeparators,
      );

      _editsSeen = _EditsIds.of(edits);
      unawaited(storage.setPlaylistEditsJson(profile.id, edits.encode()));

      applyEdits();
    }
    return (order: ordered, hidden: hid, edits: edited);
  }

  Map<String, String> epgIdOverrides = {};

  int guideLinksVersion = 0;

  Map<String, ChannelLink> channelLinks = {};

  Set<String> autoPairedChannelLinks = {};
  Set<String> autoPairedEpgOverrides = {};

  List<Channel> channels = [];

  XtreamApiService? xtreamApi;
  List<Channel> liveChannels = [];
  bool liveListComplete = false;

  String? _liveStamp;

  static String _stampLiveList(
      List<XtreamCategory> categories, List<Channel> channels) {
    final b = StringBuffer();
    for (final c in categories) {
      b..write(c.id)..write('\t')..write(c.name)..write('\n');
    }
    b.write('#\n');
    for (final c in channels) {
      b
        ..write(c.rawId)
        ..write('\t')
        ..write(c.sourceName)
        ..write('\t')
        ..write(c.group)
        ..write('\n');
    }
    return sha1.convert(utf8.encode(b.toString())).toString();
  }
  List<XtreamCategory> liveCategories = [];
  List<XtreamCategory> vodCategories = [];
  List<XtreamCategory> seriesCategories = [];
  final Map<String, String> vodCategoryIdByName = {};
  final Map<String, String> seriesCategoryIdByName = {};
  final Map<String, List<Channel>> vodByCategoryName = {};
  final Map<String, List<XtreamSeries>> seriesByCategoryName = {};

  final Map<String, int> vodCategoryTotalCount = {};
  final Map<String, int> seriesCategoryTotalCount = {};
  final Set<String> loadingCategoryNames = {};

  final Set<String> categoriesLoadingActive = {};

  final Map<String, int> categoryFailureCounts = {};
  static const int _maxCategoryFailures = 2;

  static const int _maxItemsPerCategory = 300;

  bool get isXtream => profile.isXtream;

  bool m3uCatalogInDb = false;

  static final ValueNotifier<String?> startupNote = ValueNotifier(null);

  bool get catalogInDb => isXtream || m3uCatalogInDb;

  int get _categoryConcurrency {
    final accountLimit = xtreamApi?.maxConnections;
    return accountLimit == null ? 3 : accountLimit.clamp(1, 3);
  }

  Future<void>? liveChannelsFuture;

  bool isGroupFavorited(String title) => favoritedGroups.contains(title);

  String _cacheName(String base) => '${base}_${profile.id}';

  List<Channel> get allCachedVod =>
      vodByCategoryName.values.expand((l) => l).toList();
  List<XtreamSeries> get allCachedSeries =>
      seriesByCategoryName.values.expand((l) => l).toList();

  int? vodCategoryTotalCountFor(String categoryName) =>
      vodCategoryTotalCount[categoryName];
  int? seriesCategoryTotalCountFor(String categoryName) =>
      seriesCategoryTotalCount[categoryName];

  void _loadViewerScopedState() {
    favoritedGroups = storage.getFavoritedGroups(profile.id);
    groupColors = storage.getGroupColors(profile.id);
    groupOrder = {
      for (final type in const ['tv', 'vod', 'series'])
        type: storage.getGroupOrder(profile.id, type),
    };
    channelOrder = storage.getChannelOrder(profile.id);
    channelOrderVersion++;
    hiddenChannels = storage.getHiddenChannels(profile.id);
    edits = PlaylistEdits.decode(storage.getPlaylistEditsJson(profile.id));
    _editsSeen = _EditsIds.of(edits);
    viewerStateLoaded = true;
    applyEdits();
    if (isRestrictedViewer()) {
      hiddenGroups = _kidsHidden();
    } else {
      hiddenGroups = storage.getHiddenGroups(profile.id);
    }
    groupLocks = storage.getGroupLocks(profile.id);
    _refreshLocks();
    if (groupLocks.isNotEmpty) unawaited(_readLockedShows());
  }

  Set<String> groupLocks = const {};

  final Set<String> _openedLocks = {};

  Set<String> lockedNow = const {};

  final _lockTitles = _LockTitles();
  final _lockedNowTitles = _LockTitles();

  void _refreshLocks() {
    lockedNow =
        groupLocks.isEmpty ? const {} : groupLocks.difference(_openedLocks);
    _hiddenView = null;
  }

  Set<String> get lockedNowTitles => _lockedNowTitles.of(lockedNow, edits);

  bool hasGroupLock(String title) =>
      groupLocks.isNotEmpty &&
      _lockTitles.of(groupLocks, edits).contains(title);

  bool isGroupLockedNow(String title) =>
      lockedNow.isNotEmpty && lockedNowTitles.contains(title);

  bool isChannelLockedNow(Channel c) {
    if (lockedNow.isEmpty) return false;
    final titles = lockedNowTitles;
    return titles.contains(c.group) ||
        titles.contains(edits.groupTitle(c.group)) ||
        titles.contains(liveGroupOf(c)) ||
        _showLocked(c, lockedNow);
  }

  bool isChannelUnderLock(Channel c) {
    if (groupLocks.isEmpty) return false;
    final titles = _lockTitles.of(groupLocks, edits);
    return titles.contains(c.group) ||
        titles.contains(edits.groupTitle(c.group)) ||
        titles.contains(liveGroupOf(c)) ||
        _showLocked(c, groupLocks);
  }

  Map<String, Set<int>> _lockedShows = const {};

  bool _showLocked(Channel c, Set<String> categories) {
    final show = c.seriesId;
    if (show == null || _lockedShows.isEmpty) return false;
    for (final e in _lockedShows.entries) {
      if (categories.contains(e.key) && e.value.contains(show)) return true;
    }
    return false;
  }

  Future<void> _readLockedShows() async {
    final names = {
      for (final c in seriesCategories)
        if (groupLocks.contains(c.name)) c.name
    };
    final next = <String, Set<int>>{};
    for (final name in names) {
      final ids = <int>{
        for (final s in seriesByCategoryName[name] ?? const <XtreamSeries>[])
          s.seriesId
      };
      if (catalogInDb) {
        try {
          for (final s in await catalogDb.getSeriesCategory(profile.id, name)) {
            ids.add(s.seriesId);
          }
        } catch (e) {
          debugPrint('GroupLock: shows of a locked category not read: $e');
        }
      }
      next[name] = ids;
    }
    final before = _lockedShows;
    _lockedShows = next;
    final changed = before.length != next.length ||
        next.entries.any((e) =>
            before[e.key]?.length != e.value.length ||
            !(before[e.key]?.containsAll(e.value) ?? false));
    if (changed) onNotify();
  }

  bool isChannelNativeLockedNow(Channel c) {
    if (lockedNow.isEmpty) return false;
    final titles = lockedNowTitles;
    return titles.contains(c.group) ||
        titles.contains(edits.groupTitle(c.group));
  }

  Set<String> _lockEntriesOf(String title, Set<String> entries) => {
        for (final e in entries)
          if (e == title || edits.groupTitle(e) == title) e
      };

  Future<void> setGroupLocked(String title, bool locked,
      {String tab = 'tv'}) async {
    final next = {...groupLocks};
    if (locked) {
      final providers = tab != 'tv'
          ? const <String>{}
          : {
              for (final t in sourceTvGroupTitles)
                if (edits.groupTitle(t) == title) t
            };
      final entries = providers.isEmpty ? {title} : providers;
      next.addAll(entries);
      _openedLocks.removeAll(entries);
    } else {
      final entries = _lockEntriesOf(title, groupLocks);
      next.removeAll(entries);
      _openedLocks.removeAll(entries);
    }
    groupLocks = next;
    await storage.setGroupLocks(profile.id, next);
    _refreshLocks();
    await _readLockedShows();
    onNotify();
  }

  bool openGroupLock(String title) {
    final entries = _lockEntriesOf(title, lockedNow);
    if (entries.isEmpty) return false;
    _openedLocks.addAll(entries);
    _refreshLocks();
    onNotify();
    return true;
  }

  bool openLocksOf(Channel c) {
    var any = false;
    for (final title in {c.group, edits.groupTitle(c.group), liveGroupOf(c)}) {
      if (openGroupLock(title)) any = true;
    }
    final show = c.seriesId;
    if (show != null) {
      for (final e in _lockedShows.entries.toList()) {
        if (e.value.contains(show) && openGroupLock(e.key)) any = true;
      }
    }
    return any;
  }

  bool get hasOpenedLocks => _openedLocks.isNotEmpty;

  bool closeGroupLocks() {
    if (_openedLocks.isEmpty) return false;
    _openedLocks.clear();
    _refreshLocks();
    return true;
  }

  Set<String> _allKnownGroupTitles() => catalogInDb
      ? {
          if (!isXtream) ...channels.map((c) => c.group),
          ...liveCategories.map((c) => c.name),
          ...vodCategories.map((c) => c.name),
          ...seriesCategories.map((c) => c.name),
        }
      : channels.map((c) => c.group).toSet();

  Set<String> _kidsHidden([Set<String>? shown]) =>
      _KidsHiddenGroups(this, shown ?? storage.getShownGroups(profile.id));

  void reloadViewerState() => _loadViewerScopedState();

  void restampFavorites() {
    final favs = favoriteIds();
    final seriesFavs = favoriteSeriesIds();
    for (final c in channels) {
      c.isFavorite = favs.contains(c.id);
    }
    for (final c in liveChannels) {
      c.isFavorite = favs.contains(c.id);
    }
    for (final list in vodByCategoryName.values) {
      for (final c in list) {
        c.isFavorite = favs.contains(c.id);
      }
    }
    for (final list in seriesByCategoryName.values) {
      for (final s in list) {
        s.isFavorite = seriesFavs.contains(s.id);
      }
    }
  }

  Future<void> _applyGroupHiddenChange(
      Iterable<String> titles, bool hidden) async {
    if (isRestrictedViewer()) {
      final shown = storage.getShownGroups(profile.id);
      for (final title in titles) {
        if (hidden) {
          shown.remove(title);
        } else if (!isAdultGroupName(title)) {

          shown.add(title);
        }
      }
      await storage.setShownGroups(profile.id, shown);
      hiddenGroups = _kidsHidden(shown);
    } else {
      for (final title in titles) {
        if (hidden) {
          _savedHidden.add(title);
        } else {
          _savedHidden.remove(title);
        }
      }
      _hiddenView = null;
      await storage.setHiddenGroups(profile.id, _savedHidden);
    }
  }

  Future<void> restoreOrLoad() async {
    epgIdOverrides = storage.getEpgIdOverrides(profile.id);
    channelLinks = storage.getChannelLinks(profile.id);
    autoPairedChannelLinks = storage.getAutoPairedChannelLinks(profile.id);
    autoPairedEpgOverrides = storage.getAutoPairedEpgOverrides(profile.id);

    try {
      if (isXtream) {
        final username = profile.xtreamUsername;
        final password = profile.xtreamPassword;

        final server = profile.serverCandidates.firstOrNull;
        if (server == null ||
            server.isEmpty ||
            username == null ||
            password == null) return;
        xtreamApi = XtreamApiService(
            server: server,
            username: username,
            password: password,
            playlistId: profile.id);
        if (await _restoreXtreamCache()) {
          await _restoreLivePreview();
          unawaited(ensureLiveChannelsLoaded());
          return;
        }
        await loadFromXtream();
        return;
      }

      final url = profile.m3uUrl;
      if (url == null || url.isEmpty) return;
      if (await _restoreM3uCache()) {
        _readGuidesOnce(url);
        return;
      }

      if (await beforeM3uDownload?.call(this) ?? false) return;
      await loadFromUrl(url);
    } finally {
      _loadViewerScopedState();
    }
  }

  Future<bool> Function(PlaylistSession session)? beforeM3uDownload;

  void Function(List<String> urls)? onPlaylistGuides;

  void _readGuidesOnce(String url) {
    if (profile.playlistEpgUrls != null || profile.mainEpgUrls.isNotEmpty) {
      return;
    }
    final report = onPlaylistGuides;
    if (report == null) return;
    unawaited(M3uParser.fetchHeaderGuideUrls(url,
            userAgent: PlaylistUserAgent.of(profile))
        .then(report)
        .catchError((Object e) =>
            debugPrint('PlaylistGuides: first line not read ($e)')));
  }

  Future<String?> _m3uSourcePath() async {
    try {
      return await storage.rawCachePath(
          _cacheName(AppConstants.cacheFileM3uSource), 'm3u');
    } catch (_) {
      return null;
    }
  }

  Future<String?> _m3uCatalogPath() async {
    try {
      return await storage.rawCachePath(
          _cacheName(AppConstants.cacheFileM3uCatalog), 'json');
    } catch (_) {
      return null;
    }
  }

  void _useM3uImport(M3uImported imported) {
    _useM3uList(imported.live);
    vodCategories = [
      for (final g in imported.vodGroups) XtreamCategory(id: g, name: g)
    ];
    seriesCategories = [
      for (final g in imported.seriesGroups) XtreamCategory(id: g, name: g)
    ];
    vodByCategoryName.clear();
    seriesByCategoryName.clear();
    vodCategoryTotalCount.clear();
    seriesCategoryTotalCount.clear();
    categoryFailureCounts.clear();
    m3uCatalogInDb = true;
  }

  Future<M3uImported> _importM3u(String url, String catalogPath,
          {void Function(int received, int? total, int items)? onDetail}) =>
      M3uImport.run(url,
          playlistId: profile.id,
          catalog: catalogDb,
          catalogPath: catalogPath,
          favorites: favoriteIds(),
          favoriteSeries: favoriteSeriesIds(),
          epgOverrides: epgIdOverrides,
          onDetail: onDetail,
          userAgent: PlaylistUserAgent.of(profile));

  Future<void> _deleteOldM3uCopies() async {
    final source = await _m3uSourcePath();
    if (source != null && await File(source).exists()) {
      await File(source).delete();
    }
    await storage
        .deleteCacheFile(_cacheName(AppConstants.cacheFileM3uChannels));
  }

  Future<void> deleteM3uFiles() async {
    try {
      await _deleteOldM3uCopies();
      final catalog = await _m3uCatalogPath();
      if (catalog != null && await File(catalog).exists()) {
        await File(catalog).delete();
      }
    } catch (_) {}
  }

  Future<bool> _restoreM3uCache() async {

    final catalog = await _m3uCatalogPath();
    if (catalog != null && await File(catalog).exists()) {
      try {
        final watch = Stopwatch()..start();
        final imported = await M3uImport.readCatalog(catalog,
            favorites: favoriteIds(), epgOverrides: epgIdOverrides);
        _useM3uImport(imported);
        applyEdits();
        debugPrint('M3uRestore: ${imported.live.channels.length} live, '
            '${imported.vodGroups.length} movie and '
            '${imported.seriesGroups.length} show groups in '
            '${watch.elapsedMilliseconds} ms');
        return true;
      } catch (e) {
        debugPrint('PlaylistSession[${profile.id}]: failed to read the '
            'saved M3U catalog: $e');
      }
    }

    final source = await _m3uSourcePath();
    if (catalog != null && source != null && await File(source).exists()) {
      try {
        final watch = Stopwatch()..start();
        final total = await File(source).length();
        void note(int bytes) => startupNote.value = tr(
                'Preparing {name} for faster starts. This happens once... {p}%',
                {
                  'name': profile.name,
                  'p': total == 0 ? 0 : (bytes * 100 ~/ total).clamp(0, 100),
                });
        note(0);
        try {
          _useM3uImport(await _importM3u(Uri.file(source).toString(), catalog,
              onDetail: (received, total, items) => note(received)));
        } finally {
          startupNote.value = null;
        }
        applyEdits();
        await _deleteOldM3uCopies();
        debugPrint('M3uRestore: stored the saved list in the catalog in '
            '${watch.elapsedMilliseconds} ms');
        return true;
      } catch (e) {
        debugPrint('PlaylistSession[${profile.id}]: failed to store the '
            'saved M3U text: $e');
      }
    }

    final hasSource = source != null && await File(source).exists();
    final path = hasSource
        ? null
        : await storage
            .cacheFilePath(_cacheName(AppConstants.cacheFileM3uChannels));
    if (!hasSource && path == null) return false;
    try {
      if (hasSource) {
        final watch = Stopwatch()..start();
        _useM3uList(await M3uParser.fetchAndParseInBackground(
            Uri.file(source).toString(),
            playlistId: profile.id,
            favorites: favoriteIds(),
            epgOverrides: epgIdOverrides));
        debugPrint('M3uRestore: ${channels.length} entries from the saved '
            'copy in ${watch.elapsedMilliseconds} ms');
      } else {
        final loaded =
            Channel.withUniqueIds(await compute(_readM3uChannelsFile, path!));
        for (final channel in loaded) {
          channel.isFavorite = favoriteIds().contains(channel.id);
          channel.epgIdOverride = epgIdOverrides[channel.rawId];
        }
        channels = loaded;
      }
      applyEdits();
      return true;
    } catch (e) {
      debugPrint(
          'PlaylistSession[${profile.id}]: failed to restore M3U cache: $e');
      return false;
    }
  }

  Future<void> loadFromUrl(String url) async {
    _listLoading = true;
    error = null;
    lastLoadSummary = null;
    loadingPhase = tr('Connecting to server...');
    onNotify();

    final watch = Stopwatch()..start();

    var received = 0;
    _downloadLive = true;
    void showProgress(int bytes, int? total, int items) {
      received = bytes;
      _noteDownload(bytes, total, items);
    }

    try {

      final catalog = await _m3uCatalogPath();
      final M3uImported? imported;
      final M3uList? parsed;
      try {
        imported = catalog == null
            ? null
            : await _importM3u(url, catalog, onDetail: showProgress);
        parsed = imported != null
            ? null
            : await M3uParser.fetchAndParseInBackground(url,
                playlistId: profile.id,
                favorites: favoriteIds(),
                epgOverrides: epgIdOverrides,
                onDetail: showProgress,
                userAgent: PlaylistUserAgent.of(profile));
      } finally {
        _clearDownloadProgress();
      }

      final counts = imported != null
          ? {
              'tv': imported.counts['tv'] ?? 0,
              'vod': imported.counts['vod'] ?? 0,
              'series': imported.counts['shows'] ?? 0,
            }
          : {for (final e in parsed!.byTab.entries) e.key: e.value.length};
      debugPrint('M3uLoad: live ${counts['tv']}, movies ${counts['vod']}, '
          'shows ${counts['series']}'
          '${imported == null ? '' : ' (${imported.counts['series']} episodes)'}'
          ', ${(received / 1048576).toStringAsFixed(1)} MB, '
          '${watch.elapsedMilliseconds} ms'
          '${imported == null ? '' : ' (${imported.timings})'}');
      if (imported != null) await _deleteOldM3uCopies();

      loadingPhase =
          tr('Finding live channels... ({p} found)', {'p': counts['tv']});
      onNotify();
      await Future.delayed(const Duration(milliseconds: 400));

      loadingPhase = tr('Finding movies... ({p} found)', {'p': counts['vod']});
      onNotify();
      await Future.delayed(const Duration(milliseconds: 400));

      loadingPhase =
          tr('Finding TV shows... ({p} found)', {'p': counts['series']});
      onNotify();
      await Future.delayed(const Duration(milliseconds: 400));

      if (imported != null) {
        _useM3uImport(imported);
      } else {
        _useM3uList(parsed!);
        m3uCatalogInDb = false;
      }

      unawaited(storage.bumpLiveListGen(profile.id));
      applyEdits();
      lastLoadSummary = counts;
      lastLoaded = DateTime.now();
      profile = profile.copyWith(m3uUrl: url);
      onPlaylistGuides?.call(imported?.live.guideUrls ?? parsed!.guideUrls);
      final list = imported?.live ?? parsed!;
      final playerApi = list.playerApi;
      if (playerApi != null) {
        Tuliprox.instance.noteM3uServer(url, playerApi.path,
            streamUrl:
                list.byTab['tv']!.isEmpty ? null : list.byTab['tv']!.first.url);
      }

      loadingPhase = tr('Playlist added');
      onNotify();
      await Future.delayed(const Duration(milliseconds: 600));
    } catch (e) {
      error = e.toString();
      debugPrint('PlaylistSession[${profile.id}] error: $e');
      debugPrint('M3uLoad: failed after ${watch.elapsedMilliseconds} ms, '
          '${(received / 1048576).toStringAsFixed(1)} MB received '
          '(${e.runtimeType})');
    } finally {
      _listLoading = false;
      loadingPhase = null;
      onNotify();
    }

    _loadViewerScopedState();
  }

  Map<String, List<Channel>> get _groupBuckets => _m3uList.byGroup;

  List<M3uGroup> get allGroups {
    final byTitle = _groupBuckets;
    return byTitle.keys
        .map((title) => M3uGroup(
              title: title,
              playlistId: profile.id,
              channels: byTitle[title]!,
              isHidden: hiddenGroups.contains(title),
            ))
        .toList();
  }

  List<M3uGroup> _m3uGroupsOf(String tab) => [
        for (final e in (_m3uList.groupsOf[tab] ?? const {}).entries)
          M3uGroup(
            title: e.key,
            playlistId: profile.id,
            channels: e.value,
            isHidden: hiddenGroups.contains(e.key),
          )
      ];

  void _useM3uList(M3uList list) {
    channels = list.channels;
    _split = list;
  }

  Future<bool> _persistVodCategory(String categoryName, List<Channel> items,
          {String? sig}) =>
      catalogDb.upsertVodCategory(profile.id, categoryName, items, sig: sig);

  Future<bool> _persistSeriesCategory(
          String categoryName, List<XtreamSeries> items,
          {String? sig}) =>
      catalogDb.upsertSeriesCategory(profile.id, categoryName, items, sig: sig);

  static const _rowsSigVersion = '2';

  static String _rowsSig(XtreamApiService api, String source,
      String categoryName, Iterable<String> favorites) {
    final favs = favorites.toList()..sort();
    return md5
        .convert(utf8.encode([

          _rowsSigVersion,
          source,
          categoryName,
          api.server,
          api.username,
          api.password,
          ...favs,
        ].join('\u0000')))
        .toString();
  }

  Future<bool> _restoreXtreamCache() async {
    try {
      final liveName = _cacheName(AppConstants.cacheFileLiveCategories);
      final vodName = _cacheName(AppConstants.cacheFileVodCategories);
      final seriesName = _cacheName(AppConstants.cacheFileSeriesCategories);
      final liveCatRaw = await storage.readCacheFile(liveName);
      if (liveCatRaw == null) return false;
      if (await storage.cacheFilePath(vodName) == null ||
          await storage.cacheFilePath(seriesName) == null) {
        return false;
      }

      liveCategories = await compute(_decodeCategoryList, liveCatRaw);
      unawaited(_restoreOtherCategories(vodName, seriesName));

      lastLoadSummary = {
        'tv': liveChannels.length,
        'vod': vodCategories.length,
        'series': seriesCategories.length,
      };
      return true;
    } catch (e) {
      debugPrint(
          'PlaylistSession[${profile.id}]: failed to restore Xtream cache: $e');
      return false;
    }
  }

  Future<void> _restoreOtherCategories(String vodName, String seriesName) async {
    try {
      final vodRaw = await storage.readCacheFile(vodName);
      final seriesRaw = await storage.readCacheFile(seriesName);
      if (vodRaw == null || seriesRaw == null) return;
      final vod = await compute(_decodeCategoryList, vodRaw);
      final series = await compute(_decodeCategoryList, seriesRaw);
      vodCategories = vod;
      seriesCategories = series;
      vodCategoryIdByName
        ..clear()
        ..addEntries(vod.map((c) => MapEntry(c.name, c.id)));
      seriesCategoryIdByName
        ..clear()
        ..addEntries(series.map((c) => MapEntry(c.name, c.id)));
      lastLoadSummary = {
        ...?lastLoadSummary,
        'vod': vod.length,
        'series': series.length,
      };
      onNotify();
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}]: movie and show groups '
          'not restored yet: $e');
    }
  }

  Future<void> _restoreLivePreview() async {
    if (liveListComplete || liveChannels.isNotEmpty) return;
    try {
      final raw =
          await storage.readCacheFile(_cacheName(AppConstants.cacheFileLivePreview));
      if (raw == null || liveListComplete) return;
      final decoded = await compute(_decodeLiveChannelsBatch, raw);
      if (liveListComplete || decoded.isEmpty) return;
      for (final channel in decoded) {
        channel.isFavorite = favoriteIds().contains(channel.id);
        channel.epgIdOverride = epgIdOverrides[channel.rawId];
      }
      liveChannels = decoded;
      onNotify();
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}]: live preview not restored: $e');
    }
  }

  Future<void> _writeLivePreview() async {
    if (!liveListComplete) return;
    final preview = <Map<String, dynamic>>[];
    for (final channel in liveChannels) {
      if (!channel.isFavorite &&
          !isDispatcharrFavoritesGroup(channel.group)) {
        continue;
      }
      preview.add(channel.toJson());
      if (preview.length >= 80) break;
    }
    if (preview.isEmpty) return;
    try {
      await storage.writeCacheFile(
        _cacheName(AppConstants.cacheFileLivePreview),
        jsonEncode(preview),
      );
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}]: live preview not saved: $e');
    }
  }

  Future<void> ensureLiveChannelsLoaded() {
    if (!isXtream || liveListComplete) return Future<void>.value();

    final wait = liveRetryAfter;
    if (liveChannelsFuture == null && wait != null && clock().isBefore(wait)) {
      return Future<void>.value();
    }
    return liveChannelsFuture ??= _loadLiveChannelsOnce();
  }

  static const _liveRetrySteps = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];

  @visibleForTesting
  DateTime? liveRetryAfter;
  int _liveFailures = 0;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  void _forgetLiveFailures() {
    _liveFailures = 0;
    liveRetryAfter = null;
  }

  static bool _isDamaged(Object e) =>
      e is FormatException ||
      e is TypeError ||
      (e is FileSystemException && e.message.contains('decode'));

  Future<void> _loadLiveChannelsOnce() async {

    await Future<void>.delayed(Duration.zero);
    onNotify();
    try {
      List<Channel> loaded;

      ({String edits, Set<String> hidden})? appliedThere;

      final name = _cacheName(AppConstants.cacheFileLiveChannels);
      final path = await storage.cacheFilePath(name);
      final sent = edits.encode();
      ({
        List<Channel> channels,
        Set<String> hidden,
        Map<String, String> keys
      })? read;
      if (path != null) {
        try {
          read = await compute(_readLiveChannelsFile, (path, sent));
        } catch (e) {
          if (!_isDamaged(e)) rethrow;

          debugPrint('PlaylistSession[${profile.id}]: the saved live list is '
              'damaged (${e.runtimeType}), downloading it again');
          await storage.deleteCacheFile(name);
        }
      }

      if (read != null &&
          (read.channels.isEmpty ||
              (liveCategories.isNotEmpty &&
                  !read.channels.any((c) => liveCategories.any(
                      (g) => g.name == c.group))))) {
        debugPrint('PlaylistSession[${profile.id}]: saved channels do not '
            'match these groups, downloading them again');
        await storage.deleteCacheFile(name);
        read = null;
      }
      if (read != null) {
        loaded = read.channels;
        rememberChannelCopyKeys(read.keys);
        appliedThere = (edits: sent, hidden: read.hidden);
        PerfDiagnostics.mark('liveDecoded');
        try {
          liveListFetchedAt = await File(path!).lastModified();
        } catch (_) {}
      } else {
        final api = xtreamApi;
        if (api == null) return;
        final categoryNames = {for (final c in liveCategories) c.id: c.name};
        loaded = await api.getLiveStreams(categoryNames: categoryNames);
        _noteFetch(null);
        liveListFetchedAt = DateTime.now();
        await storage.writeCacheFile(
          _cacheName(AppConstants.cacheFileLiveChannels),
          await compute(
              _encodeJsonList, loaded.map((c) => c.toJson()).toList()),
        );
      }
      final fromFile = loaded;
      PerfDiagnostics.timedSync('liveLoad n=${fromFile.length}', () {

        final unique =
            appliedThere != null ? fromFile : Channel.withUniqueIds(fromFile);
        for (final channel in unique) {
          channel.isFavorite = favoriteIds().contains(channel.id);
          channel.epgIdOverride = epgIdOverrides[channel.rawId];
        }
        liveChannels = unique;
        liveListComplete = true;
        _liveStamp = _stampLiveList(liveCategories, unique);
        final there = appliedThere;

        if (there != null && there.edits == edits.encode()) {
          applyEdits(hidden: there.hidden);
        } else {
          applyEdits();
        }
      });
      lastLoadSummary = {...?lastLoadSummary, 'tv': liveChannels.length};
      _forgetLiveFailures();
      unawaited(_writeLivePreview());
    } catch (e) {
      var wait =
          _liveRetrySteps[math.min(_liveFailures, _liveRetrySteps.length - 1)];
      _liveFailures++;

      if (wait < const Duration(minutes: 1) &&
          RegExp(r'HTTP (401|403|429)').hasMatch('$e')) {
        wait = const Duration(minutes: 1);
      }
      liveRetryAfter = clock().add(wait);
      debugPrint('PlaylistSession[${profile.id}]: failed to load live '
          'channels, not again for ${wait.inSeconds} s: $e');
      liveChannelsFuture = null;
    } finally {
      onNotify();
    }
  }

  DateTime? liveListFetchedAt;

  bool liveListOlderThan(Duration age) {
    final at = liveListFetchedAt;
    return at != null && DateTime.now().difference(at) >= age;
  }

  int? _eventScanFor;
  bool _hasEventChannels = false;

  bool get hasEventChannels {
    final key = identityHashCode(liveChannels);
    if (_eventScanFor != key) {
      _eventScanFor = key;
      _hasEventChannels = liveChannels.any(
          (c) => c.name.contains('@') && parseChannelNameEvent(c.name) != null);
    }
    return _hasEventChannels;
  }

  Future<bool> refreshLiveList() async {
    final api = xtreamApi;
    if (!isXtream ||
        api == null ||
        liveChannels.isEmpty ||
        _listLoading ||
        isWarmingCatalog ||
        serverDown) {
      return false;
    }
    final watch = Stopwatch()..start();
    try {
      final categories = await api.getLiveCategories();
      final names = {for (final c in categories) c.id: c.name};
      final fresh = await api.getLiveStreams(categoryNames: names);
      _noteFetch(null);

      if (fresh.isEmpty || _listLoading) return false;
      final unique = Channel.withUniqueIds(fresh);
      for (final channel in unique) {
        channel.isFavorite = favoriteIds().contains(channel.id);
        channel.epgIdOverride = epgIdOverrides[channel.rawId];
      }
      final stamp = _stampLiveList(categories, unique);
      if (stamp == _liveStamp) {
        debugPrint('LiveRefresh: playlist=${profile.id} unchanged');
        return false;
      }
      liveCategories = categories;
      liveChannels = unique;
      _liveStamp = stamp;
      liveListFetchedAt = DateTime.now();
      unawaited(storage.bumpLiveListGen(profile.id));
      applyEdits();
      _loadViewerScopedState();
      debugPrint('LiveRefresh: playlist=${profile.id} n=${unique.length} '
          'in ${watch.elapsedMilliseconds} ms');
      onNotify();
      try {
        await storage.writeCacheFile(
          _cacheName(AppConstants.cacheFileLiveCategories),
          await compute(
              _encodeJsonList, categories.map((c) => c.toJson()).toList()),
        );
        await storage.writeCacheFile(
          _cacheName(AppConstants.cacheFileLiveChannels),
          await compute(
              _encodeJsonList, unique.map((c) => c.toJson()).toList()),
        );
      } catch (e) {
        debugPrint('LiveRefresh: playlist=${profile.id} not saved: $e');
      }
      return true;
    } catch (e) {
      _noteFetch(e);
      debugPrint('LiveRefresh: playlist=${profile.id} failed: $e');
      return false;
    }
  }

  Future<bool> replaceLiveList({
    required List<XtreamCategory> categories,
    required List<Channel> channels,
    String? stamp,
  }) async {
    if (!isXtream || _listLoading || isWarmingCatalog || channels.isEmpty) {
      return false;
    }
    final unique = Channel.withUniqueIds(channels);
    final favs = favoriteIds();
    for (final channel in unique) {
      channel.isFavorite = favs.contains(channel.id);
      channel.epgIdOverride = epgIdOverrides[channel.rawId];
    }
    final nextStamp = stamp ?? _stampLiveList(categories, unique);
    if (nextStamp == _liveStamp) {
      debugPrint('LiveRefresh: playlist=${profile.id} unchanged');
      return true;
    }
    liveCategories = categories;
    liveChannels = unique;
    _liveStamp = nextStamp;
    liveListFetchedAt = DateTime.now();
    unawaited(storage.bumpLiveListGen(profile.id));
    applyEdits();
    _loadViewerScopedState();
    debugPrint('LiveRefresh: playlist=${profile.id} from catalog '
        'n=${unique.length}');
    onNotify();
    try {
      await storage.writeCacheFile(
        _cacheName(AppConstants.cacheFileLiveCategories),
        await compute(
            _encodeJsonList, categories.map((c) => c.toJson()).toList()),
      );
      await storage.writeCacheFile(
        _cacheName(AppConstants.cacheFileLiveChannels),
        await compute(
            _encodeJsonList, unique.map((c) => c.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('LiveRefresh: playlist=${profile.id} not saved: $e');
    }
    return true;
  }

  static const _backupServerDelay = Duration(seconds: 3);

  Future<XtreamApiService> _connectWithFallback() async {
    final candidates = profile.serverCandidates;
    final username = profile.xtreamUsername!;
    final password = profile.xtreamPassword!;
    Object? lastError;

    for (var i = 0; i < candidates.length; i++) {
      final server = candidates[i];
      final label = _hostLabel(server);
      if (candidates.length > 1) {
        loadingPhase = tr('Connecting to {label} ({p}/{candidates})...',
            {'label': label, 'p': i + 1, 'candidates': candidates.length});
        onNotify();
      }
      final api = XtreamApiService(
          server: server,
          username: username,
          password: password,
          playlistId: profile.id);
      try {
        await api.authenticate();
        _noteFetch(null);
        if (candidates.length > 1) {
          loadingPhase = tr('Connected to {label}', {'label': label});
          onNotify();
        }
        await _rememberWorkingServer(server);
        return api;
      } catch (e) {
        lastError = e;
        if (_isAccountRejection(e)) rethrow;
        if (candidates.length > 1) {
          loadingPhase = tr(
              'Connecting to {label} ({p}/{candidates})... failed',
              {'label': label, 'p': i + 1, 'candidates': candidates.length});
          onNotify();
        }
        final hasMore = i < candidates.length - 1;
        if (hasMore) await Future<void>.delayed(_backupServerDelay);
      }
    }
    throw lastError ?? Exception('No server configured for this playlist');
  }

  Future<void> _rememberWorkingServer(String server) async {
    if (profile.lastWorkingServer == server) return;
    profile.lastWorkingServer = server;
    final updated = storage
        .getPlaylists()
        .map((p) => p.id == profile.id ? profile : p)
        .toList();
    await storage.setPlaylists(updated);
  }

  Future<(int, int)> _pruneUnlisted(
      String table, List<XtreamCategory> listed) async {
    if (listed.isEmpty) return (0, 0);
    try {
      return await catalogDb.pruneUnlistedCategories(
          table, profile.id, {for (final c in listed) c.name});
    } catch (e) {
      debugPrint('CatalogPrune: $table skipped: $e');
      return (0, 0);
    }
  }

  Future<void> connectOnly() async {
    _listLoading = true;
    error = null;
    lastLoadSummary = null;
    loadingPhase = tr('Connecting to server...');
    onNotify();
    try {
      final api = await _connectWithFallback();
      xtreamApi = api;
      _forgetLiveFailures();
      await _applyLogin(api);
      loadingPhase = tr('Account validated');
    } catch (e) {
      error = e.toString();
      debugPrint('PlaylistSession[${profile.id}] error: $e');
    } finally {
      _listLoading = false;
      onNotify();
    }
  }

  Future<void> pullThreeCatalogs({Future<bool>? liveFromCloud}) async {
    final api = xtreamApi;
    if (api == null) return;
    catalogLanes = true;
    livePercent = 0;
    moviePercent = 0;
    showPercent = 0;
    liveCount = 0;
    movieCount = 0;
    showCount = 0;
    loadingPhase = tr('Account validated');
    _listLoading = true;
    onNotify();
    XtreamBulkList? vodList;
    XtreamBulkList? seriesList;
    List<XtreamCategory>? vodListed;
    List<XtreamCategory>? seriesListed;
    try {
      await Future.wait([
        () async {
          try {
            final ready = await (liveFromCloud ?? Future<bool>.value(false));
            if (ready && liveChannels.isNotEmpty) {
              _finishLane('live', liveChannels.length);
              return;
            }
            await _pullLive(api);
          } catch (e) {
            debugPrint('PlaylistSession[${profile.id}] live: $e');
          }
        }(),
        () async {
          try {
            final listed = api.getVodCategories();
            final file = _downloadList(api, 'get_vod_streams', () => false,
                lane: 'movies');
            vodListed = await listed;
            vodList = await file;
          } catch (e) {
            debugPrint('PlaylistSession[${profile.id}] movies: $e');
          }
        }(),
        () async {
          try {
            final listed = api.getSeriesCategories();
            final file =
                _downloadList(api, 'get_series', () => false, lane: 'shows');
            seriesListed = await listed;
            seriesList = await file;
          } catch (e) {
            debugPrint('PlaylistSession[${profile.id}] shows: $e');
          }
        }(),
      ]);
      if (vodListed != null) await _commitVodCategories(vodListed!);
      if (seriesListed != null) await _commitSeriesCategories(seriesListed!);
      if (moviePercent < 100) _finishLane('movies', movieCount);
      if (showPercent < 100) _finishLane('shows', showCount);
      lastLoaded = DateTime.now();
      _loadViewerScopedState();

      final vod = vodList;
      final series = seriesList;
      vodList = null;
      seriesList = null;
      unawaited(_saveCatalogsAfterHome(readyVod: vod, readySeries: series));
    } finally {
      catalogLanes = false;
      _listLoading = false;
      onNotify();
    }
  }

  Future<void> _saveCatalogsAfterHome({
    XtreamBulkList? readyVod,
    XtreamBulkList? readySeries,
  }) async {
    try {
      for (var i = 0; i < 2; i++) {
        await Future.any([
          SchedulerBinding.instance.endOfFrame,
          Future<void>.delayed(const Duration(milliseconds: 250)),
        ]);
      }
      await _warmCategories(
        force: false,
        readyVod: readyVod,
        readySeries: readySeries,
        listsReady: true,
      );
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}] catalog save: $e');
      await readyVod?.dispose();
      await readySeries?.dispose();
    }
  }

  Future<void> _pullLive(XtreamApiService api) async {
    final categories = await api.getLiveCategories();
    final names = {for (final c in categories) c.id: c.name};
    final list =
        await _downloadList(api, 'get_live_streams', () => false, lane: 'live');
    final List<Channel> channels;
    if (list != null) {
      try {
        channels = Channel.withUniqueIds(
            await api.liveChannelsFromList(list, names));
      } finally {
        await list.dispose();
      }
    } else {
      channels = Channel.withUniqueIds(
          await api.getLiveStreams(categoryNames: names));
      _finishLane('live', channels.length);
    }
    await _commitLive(categories, channels);
    if (livePercent < 100) _finishLane('live', channels.length);
  }

  Future<void> _applyLogin(XtreamApiService api) async {

    if (api.expiryDate != profile.expiresAt) {
      profile.expiresAt = api.expiryDate;
      final updated = storage
          .getPlaylists()
          .map((p) => p.id == profile.id ? profile : p)
          .toList();
      await storage.setPlaylists(updated);
    }
    if (api.maxConnections != profile.maxConnections ||
        api.unlimitedConnections != profile.unlimitedConnections) {
      profile.maxConnections = api.maxConnections;
      profile.unlimitedConnections = api.unlimitedConnections;
      final updated = storage
          .getPlaylists()
          .map((p) => p.id == profile.id ? profile : p)
          .toList();
      await storage.setPlaylists(updated);
    }

    final offset = api.serverTimeOffset?.inMinutes;
    if (offset != null && offset != profile.serverTimeOffsetMinutes) {
      profile.serverTimeOffsetMinutes = offset;
      final updated = storage
          .getPlaylists()
          .map((p) => p.id == profile.id ? profile : p)
          .toList();
      await storage.setPlaylists(updated);
    }
  }

  Future<void> _commitLive(
      List<XtreamCategory> categories, List<Channel> loadedLive) async {
    liveCategories = categories;
    await storage.writeCacheFile(
      _cacheName(AppConstants.cacheFileLiveCategories),
      await compute(
          _encodeJsonList, liveCategories.map((c) => c.toJson()).toList()),
    );
    for (final channel in loadedLive) {
      channel.isFavorite = favoriteIds().contains(channel.id);
      channel.epgIdOverride = epgIdOverrides[channel.rawId];
    }
    liveChannels = loadedLive;
    _liveStamp = _stampLiveList(liveCategories, loadedLive);
    liveListFetchedAt = DateTime.now();
    unawaited(storage.bumpLiveListGen(profile.id));
    applyEdits();
    await storage.writeCacheFile(
      _cacheName(AppConstants.cacheFileLiveChannels),
      await compute(
          _encodeJsonList, loadedLive.map((c) => c.toJson()).toList()),
    );
  }

  Future<(int, int)> _commitVodCategories(List<XtreamCategory> listed) async {
    vodCategories = listed;
    vodCategoryIdByName
      ..clear()
      ..addEntries(vodCategories.map((c) => MapEntry(c.name, c.id)));
    final pruned = await _pruneUnlisted('vod_channels', vodCategories);
    vodByCategoryName
        .removeWhere((name, _) => !vodCategoryIdByName.containsKey(name));
    await storage.writeCacheFile(
      _cacheName(AppConstants.cacheFileVodCategories),
      await compute(
          _encodeJsonList, vodCategories.map((c) => c.toJson()).toList()),
    );
    return pruned;
  }

  Future<(int, int)> _commitSeriesCategories(
      List<XtreamCategory> listed) async {
    seriesCategories = listed;
    seriesCategoryIdByName
      ..clear()
      ..addEntries(seriesCategories.map((c) => MapEntry(c.name, c.id)));
    final pruned = await _pruneUnlisted('series_items', seriesCategories);
    seriesByCategoryName
        .removeWhere((name, _) => !seriesCategoryIdByName.containsKey(name));
    await storage.writeCacheFile(
      _cacheName(AppConstants.cacheFileSeriesCategories),
      await compute(
          _encodeJsonList, seriesCategories.map((c) => c.toJson()).toList()),
    );
    return pruned;
  }

  Future<void> loadFromXtream() async {
    _listLoading = true;
    error = null;
    lastLoadSummary = null;
    loadingPhase = tr('Connecting to server...');
    onNotify();

    try {
      final api = await _connectWithFallback();
      xtreamApi = api;

      _forgetLiveFailures();
      await _applyLogin(api);

      loadingPhase = tr('Loading live TV, movies, and shows...');
      onNotify();

      late final List<XtreamCategory> pulledLiveCategories;
      late final List<Channel> loadedLive;
      late final List<XtreamCategory> pulledVodCategories;
      late final List<XtreamCategory> pulledSeriesCategories;
      await Future.wait([
        () async {
          final categories = await api.getLiveCategories();
          final names = {for (final c in categories) c.id: c.name};
          final channels = Channel.withUniqueIds(
              await api.getLiveStreams(categoryNames: names));
          pulledLiveCategories = categories;
          loadedLive = channels;
        }(),
        () async {
          pulledVodCategories = await api.getVodCategories();
        }(),
        () async {
          pulledSeriesCategories = await api.getSeriesCategories();
        }(),
      ]);

      await _commitLive(pulledLiveCategories, loadedLive);
      final liveCategoryNames = {for (final c in liveCategories) c.id: c.name};
      final prunedVod = await _commitVodCategories(pulledVodCategories);
      final prunedSeries = await _commitSeriesCategories(pulledSeriesCategories);
      if (prunedVod.$2 + prunedSeries.$2 > 0) {
        debugPrint('CatalogPrune: playlist ${profile.id}: removed '
            '${prunedVod.$1} movies / ${prunedSeries.$1} shows in '
            '${prunedVod.$2 + prunedSeries.$2} unlisted categories');
      }

      lastLoadSummary = {
        'tv': loadedLive.length,
        'vod': vodCategories.length,
        'series': seriesCategories.length,
      };
      lastLoaded = DateTime.now();

      debugPrint('PlaylistSession[${profile.id}] loaded live '
          '${loadedLive.length} (${liveCategoryNames.length} groups), '
          'movies ${vodCategories.length}, shows ${seriesCategories.length}');

      loadingPhase = tr('Playlist added');
      onNotify();
    } catch (e) {
      error = e.toString();
      debugPrint('PlaylistSession[${profile.id}] error: $e');
    } finally {
      _listLoading = false;
      loadingPhase = null;
      onNotify();
    }

    _loadViewerScopedState();

  }

  CatalogSort _rowSort(String tabCategory) =>
      catalogSortFrom(storage.getCatalogSort(tabCategory));

  void dropLoadedCategories(String tabCategory) {
    if (tabCategory == 'vod') vodByCategoryName.clear();
    if (tabCategory == 'series') seriesByCategoryName.clear();
  }

  Future<void> ensureCategoryLoaded(
      String categoryName, String tabCategory) async {
    if (tabCategory == 'tv') return;
    if (tabCategory == 'vod' && vodByCategoryName.containsKey(categoryName))
      return;
    if (tabCategory == 'series' &&
        seriesByCategoryName.containsKey(categoryName)) return;
    final key = _loadKey(tabCategory, categoryName);
    if (loadingCategoryNames.contains(key)) return;
    if ((categoryFailureCounts[key] ?? 0) >= _maxCategoryFailures) return;

    final first = loadingCategoryNames.isEmpty;
    loadingCategoryNames.add(key);
    _categoryLoads++;
    if (first && _gentleLoads == 0) onNotify();

    try {
      if (tabCategory == 'vod') {
        final cached = await catalogDb.getVodCategory(profile.id, categoryName,
            limit: _maxItemsPerCategory, orderBy: _rowSort('vod').orderBy);
        if (cached.isNotEmpty) {
          vodByCategoryName[categoryName] = cached;
          vodCategoryTotalCount[categoryName] =
              await catalogDb.getVodCategoryCount(profile.id, categoryName);
          return;
        }
        final api = xtreamApi;
        final categoryId = vodCategoryIdByName[categoryName];
        if (!isXtream || api == null || categoryId == null || serverDown) {
          return;
        }
        final items = await api.getVodStreams(categoryId, categoryName);
        _noteFetch(null);
        for (final channel in items) {
          channel.isFavorite = favoriteIds().contains(channel.id);
          channel.epgIdOverride = epgIdOverrides[channel.rawId];
        }
        await _persistVodCategory(categoryName, items);
        vodByCategoryName[categoryName] =
            sortCatalogChannels(items, _rowSort('vod'))
                .take(_maxItemsPerCategory)
                .toList();
        vodCategoryTotalCount[categoryName] = items.length;
      } else {
        final cached = await catalogDb.getSeriesCategory(
            profile.id, categoryName,
            limit: _maxItemsPerCategory, orderBy: _rowSort('series').orderBy);
        if (cached.isNotEmpty) {
          seriesByCategoryName[categoryName] = cached;
          seriesCategoryTotalCount[categoryName] =
              await catalogDb.getSeriesCategoryCount(profile.id, categoryName);
          return;
        }
        final api = xtreamApi;
        final categoryId = seriesCategoryIdByName[categoryName];
        if (!isXtream || api == null || categoryId == null || serverDown) {
          return;
        }
        final items = await api.getSeriesForCategory(categoryId);
        _noteFetch(null);
        for (final series in items) {
          series.isFavorite = favoriteSeriesIds().contains(series.id);
        }
        await _persistSeriesCategory(categoryName, items);
        seriesByCategoryName[categoryName] =
            sortCatalogSeries(items, _rowSort('series'))
                .take(_maxItemsPerCategory)
                .toList();
        seriesCategoryTotalCount[categoryName] = items.length;
      }
    } catch (e) {
      error = e.toString();
      debugPrint(
          'PlaylistSession[${profile.id}] CatLoad[$tabCategory] "$categoryName" FAILED: $e');
      categoryFailureCounts[key] = (categoryFailureCounts[key] ?? 0) + 1;
      _noteFetch(e);
    } finally {
      loadingCategoryNames.remove(key);
      _categoryLoads--;
      _notifyCategoryLoaded();
    }
  }

  DateTime? _lastCategoryNotify;
  Timer? _categoryNotifyTimer;

  void _notifyCategoryLoaded() {
    if (_categoryNotifyTimer != null) return;
    final now = DateTime.now();
    final since = _lastCategoryNotify == null
        ? null
        : now.difference(_lastCategoryNotify!);
    final window = _gentleLoads > 0
        ? const Duration(seconds: 2)
        : const Duration(milliseconds: 400);
    if (since == null || since >= window) {
      _lastCategoryNotify = now;
      onNotify();
      return;
    }
    _categoryNotifyTimer = Timer(window - since, () {
      _categoryNotifyTimer = null;
      _lastCategoryNotify = DateTime.now();
      onNotify();
    });
  }

  String _loadKey(String tabCategory, String categoryName) =>
      '$tabCategory:$categoryName';

  Future<void> ensureCategoriesLoaded(
      Iterable<String> categoryNames, String tabCategory,
      {bool gentle = false}) async {
    if (categoriesLoadingActive.contains(tabCategory)) return;
    final namesList = categoryNames.toList();
    if (namesList.isEmpty) return;

    categoriesLoadingActive.add(tabCategory);

    final maxConcurrent = gentle ? 1 : _categoryConcurrency;
    if (gentle) _gentleLoads++;
    final watch = Stopwatch()..start();
    var loaded = 0, slowest = 0;
    try {
      final loadedMap =
          tabCategory == 'vod' ? vodByCategoryName : seriesByCategoryName;
      var index = 0;
      Future<void> worker() async {
        while (index < namesList.length) {
          final name = namesList[index++];
          final key = _loadKey(tabCategory, name);
          if (loadedMap.containsKey(name) ||
              (categoryFailureCounts[key] ?? 0) >= _maxCategoryFailures) {
            continue;
          }
          final one = Stopwatch()..start();
          await ensureCategoryLoaded(name, tabCategory);
          loaded++;
          if (one.elapsedMilliseconds > slowest) {
            slowest = one.elapsedMilliseconds;
          }
          if (gentle) {
            await Future<void>.delayed(const Duration(milliseconds: 80));

            await StartupJobs.whenRemoteRests(max: const Duration(seconds: 3));
          }
        }
      }

      await Future.wait(List.generate(
          maxConcurrent.clamp(1, namesList.length), (_) => worker()));
    } finally {
      categoriesLoadingActive.remove(tabCategory);
      if (gentle) {
        _gentleLoads--;
        debugPrint('Preload: $tabCategory $loaded categories in '
            '${watch.elapsedMilliseconds} ms (slowest $slowest ms)');
      }
    }
  }

  int _gentleLoads = 0;

  Future<void> _loadOneVodCategory(XtreamApiService api, XtreamCategory cat,
      {bool force = false, XtreamBulkList? list}) async {
    final key = _loadKey('vod', cat.name);
    final fromList = list != null && list.countOf(cat.id) > 0;
    if ((!force && vodByCategoryName.containsKey(cat.name)) ||
        loadingCategoryNames.contains(key) ||
        (categoryFailureCounts[key] ?? 0) >= _maxCategoryFailures ||
        (serverDown && !fromList)) {
      return;
    }
    loadingCategoryNames.add(key);
    try {
      final fetch = Stopwatch()..start();
      final List<Channel> items;
      final String source;
      if (fromList) {
        items = await api.vodFromList(list, cat.id, cat.name);
        source = 'list ${list.sigOf(cat.id)}';
      } else {
        final (got, sig) = await api.getVodStreamsSigned(cat.id, cat.name);
        items = got;
        source = 'one $sig';
        _noteFetch(null);
      }
      _syncFetchMs += fetch.elapsedMilliseconds;
      _syncItems += items.length;
      for (final channel in items) {
        channel.isFavorite = favoriteIds().contains(channel.id);
        channel.epgIdOverride = epgIdOverrides[channel.rawId];
      }
      final save = Stopwatch()..start();
      final written = await _persistVodCategory(cat.name, items,
          sig: _rowsSig(api, source, cat.name, [
            for (final c in items)
              if (c.isFavorite) c.id
          ]));
      if (!written) _syncUnchanged++;
      _syncSaveMs += save.elapsedMilliseconds;
      vodByCategoryName[cat.name] = sortCatalogChannels(items, _rowSort('vod'))
          .take(_maxItemsPerCategory)
          .toList();
      vodCategoryTotalCount[cat.name] = items.length;
    } catch (e) {
      debugPrint(
          'PlaylistSession[${profile.id}]: background load failed for movies "${cat.name}": $e');
      categoryFailureCounts[key] = (categoryFailureCounts[key] ?? 0) + 1;
      _noteFetch(e);
    } finally {
      loadingCategoryNames.remove(key);
    }
  }

  Future<void> _loadOneSeriesCategory(XtreamApiService api, XtreamCategory cat,
      {bool force = false, XtreamBulkList? list}) async {
    final key = _loadKey('series', cat.name);
    final fromList = list != null && list.countOf(cat.id) > 0;
    if ((!force && seriesByCategoryName.containsKey(cat.name)) ||
        loadingCategoryNames.contains(key) ||
        (categoryFailureCounts[key] ?? 0) >= _maxCategoryFailures ||
        (serverDown && !fromList)) {
      return;
    }
    loadingCategoryNames.add(key);
    try {
      final fetch = Stopwatch()..start();
      final List<XtreamSeries> items;
      final String source;
      if (fromList) {
        items = await api.seriesFromList(list, cat.id);
        source = 'list ${list.sigOf(cat.id)}';
      } else {
        final (got, sig) = await api.getSeriesForCategorySigned(cat.id);
        items = got;
        source = 'one $sig';
        _noteFetch(null);
      }
      _syncFetchMs += fetch.elapsedMilliseconds;
      _syncItems += items.length;
      for (final series in items) {
        series.isFavorite = favoriteSeriesIds().contains(series.id);
      }
      final save = Stopwatch()..start();
      final written = await _persistSeriesCategory(cat.name, items,
          sig: _rowsSig(api, source, cat.name, [
            for (final s in items)
              if (s.isFavorite) s.id
          ]));
      if (!written) _syncUnchanged++;
      _syncSaveMs += save.elapsedMilliseconds;
      seriesByCategoryName[cat.name] =
          sortCatalogSeries(items, _rowSort('series'))
              .take(_maxItemsPerCategory)
              .toList();
      seriesCategoryTotalCount[cat.name] = items.length;
    } catch (e) {
      debugPrint(
          'PlaylistSession[${profile.id}]: background load failed for TV shows "${cat.name}": $e');
      categoryFailureCounts[key] = (categoryFailureCounts[key] ?? 0) + 1;
      _noteFetch(e);
    } finally {
      loadingCategoryNames.remove(key);
    }
  }

  void _notifyWarmupProgress({bool force = false}) {
    if (!force) return;
    onNotify();
  }

  static bool _isHostUnreachable(Object e) =>
      e is SocketException ||
      e is ClientException ||
      e is TimeoutException ||
      e is HandshakeException;

  static const _pauseFor = Duration(minutes: 2);
  DateTime? _serverDownUntil;
  int _failedInARow = 0;

  bool get serverDown =>
      _serverDownUntil != null && DateTime.now().isBefore(_serverDownUntil!);

  static bool _isRefused(Object e) =>
      RegExp(r'HTTP (401|403|429)').hasMatch('$e');

  void _noteFetch(Object? error) {
    if (error == null) {
      _failedInARow = 0;
      _serverDownUntil = null;
      return;
    }
    final unreachable = _isHostUnreachable(error);
    if (!unreachable && !_isRefused(error)) {
      _failedInARow = 0;
      return;
    }
    if (++_failedInARow < 2) return;
    _failedInARow = 0;
    _serverDownUntil = DateTime.now().add(_pauseFor);
    debugPrint('PlaylistSession[${profile.id}]: server '
        '${unreachable ? 'unreachable' : 'refused'}, '
        'catalog requests paused for ${_pauseFor.inMinutes} min');
  }

  Future<void> warmAllCategories() => _warmCategories(force: false);

  Future<bool> refreshAllCategories({bool Function()? stop}) =>
      _warmCategories(force: true, stop: stop);

  bool needsFullSync({Duration? early}) {
    if (!isXtream) return false;
    final last = storage.getLastFullSyncAt(profile.id);
    if (last == null) return true;
    return DateTime.now().add(early ?? Duration.zero).difference(last) >=
        profile.syncInterval;
  }

  Future<bool> runFullCatalogSync({bool Function()? stop}) async {
    if (!isXtream) return false;
    GoneSeries.forget(profile.id);
    await loadFromXtream();
    if (stop?.call() ?? false) return false;
    return refreshAllCategories(stop: stop);
  }

  int _syncFetchMs = 0;
  int _syncSaveMs = 0;
  int _syncItems = 0;

  int _syncUnchanged = 0;
  String _syncLists = '';

  static const _listMinCategories = 10;

  static const _listOffFor = Duration(days: 7);

  Future<XtreamBulkList?> _downloadList(
      XtreamApiService api, String action, bool Function() stopped,
      {String? lane}) async {
    final failed = storage.getXtreamListFailedAt(profile.id);
    if (failed != null && DateTime.now().difference(failed) < _listOffFor) {
      _syncLists += ' $action=off';
      return null;
    }
    if (stopped()) return null;
    final watch = Stopwatch()..start();
    _downloadLive = lane == null;
    try {
      final list = await api.downloadList(action,
          stop: stopped,
          detail: (received, total, items) {
            if (lane == null) {
              _noteDownload(received, total, items);
            } else {
              _noteLane(lane, received, total, items);
            }
          });
      if (lane != null) _finishLane(lane, list.entries);
      _noteFetch(null);
      _syncLists += ' $action=${list.entries} in '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s '
          '(${list.bytes >> 20} MB, ${list.categories} categories)';
      if (failed != null) await storage.setXtreamListFailedAt(profile.id, null);
      return list;
    } on XtreamListStopped {
      return null;
    } on XtreamListUnavailable catch (e) {
      _syncLists += ' $action=failed(${e.reason})';

      if (!e.reason.contains('FileSystem') &&
          !e.reason.startsWith('no folder')) {
        await storage.setXtreamListFailedAt(profile.id, DateTime.now());
      }
      return null;
    } catch (e) {

      _syncLists += ' $action=failed(${e.runtimeType})';
      return null;
    } finally {
      if (lane == null) {
        _clearDownloadProgress();
        loadingPhase = null;
      }
      _pingProgress();
    }
  }

  Future<bool> _warmCategories(
      {required bool force,
      bool Function()? stop,
      XtreamBulkList? readyVod,
      XtreamBulkList? readySeries,
      bool listsReady = false}) async {
    bool stopped() => stop?.call() ?? false;
    if (isWarmingCatalog) {
      if (!force) return false;

      while (isWarmingCatalog) {
        if (stopped()) return false;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }

    final api = xtreamApi;
    if (api == null) return false;

    if (force) {
      categoryFailureCounts.clear();
      _serverDownUntil = null;
    }

    try {
      final vodTodo = vodCategories
          .where((c) =>
              (force || !vodByCategoryName.containsKey(c.name)) &&
              !hiddenGroups.contains(c.name))
          .toList();
      final seriesTodo = seriesCategories
          .where((c) =>
              (force || !seriesByCategoryName.containsKey(c.name)) &&
              !hiddenGroups.contains(c.name))
          .toList();
      final total = vodTodo.length + seriesTodo.length;
      final pass = Stopwatch()..start();
      _syncFetchMs = 0;
      _syncSaveMs = 0;
      _syncItems = 0;
      _syncUnchanged = 0;
      _syncLists = '';
      if (total > 0) {
        isWarmingCatalog = true;
        warmCatalogDone = 0;
        warmCatalogTotal = total;
        vodCatalogDone = 0;
        vodCatalogTotal = vodTodo.length;
        seriesCatalogDone = 0;
        seriesCatalogTotal = seriesTodo.length;
        _notifyWarmupProgress(force: true);

        final vodList = listsReady
            ? readyVod
            : (vodTodo.length >= _listMinCategories
                ? await _downloadList(api, 'get_vod_streams', stopped)
                : null);
        final seriesList = listsReady
            ? readySeries
            : (seriesTodo.length >= _listMinCategories
                ? await _downloadList(api, 'get_series', stopped)
                : null);

        await catalogDb.beginBulkWrite();
        try {
          final maxConcurrent = _categoryConcurrency;

          final vodWorkers =
              vodList != null ? math.max(2, maxConcurrent) : maxConcurrent;
          final seriesWorkers =
              seriesList != null ? math.max(2, maxConcurrent) : maxConcurrent;
          var vodIndex = 0;
          Future<void> vodWorker() async {
            while ((vodList != null || !serverDown) &&
                !stopped() &&
                vodIndex < vodTodo.length) {
              final cat = vodTodo[vodIndex++];
              await _loadOneVodCategory(api, cat, force: force, list: vodList);
              vodCatalogDone++;
              warmCatalogDone++;
              _notifyWarmupProgress();
            }
          }

          var seriesIndex = 0;
          Future<void> seriesWorker() async {
            while ((seriesList != null || !serverDown) &&
                !stopped() &&
                seriesIndex < seriesTodo.length) {
              final cat = seriesTodo[seriesIndex++];
              await _loadOneSeriesCategory(api, cat,
                  force: force, list: seriesList);
              seriesCatalogDone++;
              warmCatalogDone++;
              _notifyWarmupProgress();
            }
          }

          await Future.wait([
            ...List.generate(
                vodTodo.isEmpty ? 0 : vodWorkers.clamp(1, vodTodo.length),
                (_) => vodWorker()),
            ...List.generate(
                seriesTodo.isEmpty
                    ? 0
                    : seriesWorkers.clamp(1, seriesTodo.length),
                (_) => seriesWorker()),
          ]);
          debugPrint('CatalogSync: $warmCatalogDone/$total categories, '
              '$_syncItems titles in ${(pass.elapsedMilliseconds / 1000).toStringAsFixed(1)} s '
              '(${vodWorkers.clamp(1, 3)} at a time; downloads '
              '${(_syncFetchMs / 1000).toStringAsFixed(1)} s, saves '
              '${(_syncSaveMs / 1000).toStringAsFixed(1)} s, summed; '
              'unchanged $_syncUnchanged; lists:'
              '${_syncLists.isEmpty ? ' none' : _syncLists})'
              '${serverDown ? ' server down' : ''}${stopped() ? ' stopped' : ''}');
        } finally {
          await vodList?.dispose();
          await seriesList?.dispose();
          await catalogDb.endBulkWrite();
        }
      } else if (listsReady) {
        await readyVod?.dispose();
        await readySeries?.dispose();
      }

      if (serverDown || stopped()) return false;
      await storage.setLastFullSyncAt(profile.id, DateTime.now());
      return true;
    } catch (e) {
      debugPrint('PlaylistSession[${profile.id}]: catalog warm-up failed: $e');
      return false;
    } finally {
      isWarmingCatalog = false;
      _notifyWarmupProgress(force: true);
    }
  }

  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
      {bool plotOnly = false}) async {
    if (!isXtream && m3uCatalogInDb) {

      final episodes = plotOnly
          ? <int, List<Channel>>{}
          : await catalogDb.getM3uEpisodes(profile.id, series.seriesId);
      for (final list in episodes.values) {
        for (final channel in list) {
          channel.isFavorite = favoriteIds().contains(channel.id);
          channel.seriesId = series.seriesId;
          channel.seriesName = series.name;
          channel.seriesCoverUrl = series.coverUrl;
        }
      }
      return (episodes: episodes, plot: null, details: null);
    }
    final api = xtreamApi;
    if (api == null) {
      return (episodes: <int, List<Channel>>{}, plot: null, details: null);
    }
    final result = await api.getSeriesEpisodes(series.seriesId, series.name,
        plotOnly: plotOnly);
    _noteFetch(null);
    for (final list in result.episodes.values) {
      for (final channel in list) {
        channel.isFavorite = favoriteIds().contains(channel.id);
        channel.epgIdOverride = epgIdOverrides[channel.rawId];
        channel.seriesId = series.seriesId;
        channel.seriesName = series.name;
        channel.seriesCoverUrl = series.coverUrl;
      }
    }
    return result;
  }

  Future<String?> getVodDescription(String rawStreamId) async {
    final api = xtreamApi;
    if (api == null) return null;
    return api.getVodDescription(rawStreamId);
  }

  Future<VodDetails> getVodInfo(String rawStreamId) async {
    final api = xtreamApi;
    if (api == null) return VodDetails.empty;
    return api.getVodInfo(rawStreamId);
  }

  Future<void> setGroupLayout(String type,
      {List<String>? order,
      Set<String>? hidden,
      bool loadNewlyShown = true}) async {
    if (type == 'tv') return setTvGroupLayout(order: order, hidden: hidden);
    final titles = {
      for (final g
          in type == 'vod' ? _providerVodGroups : _providerSeriesGroups)
        g.title
    };
    if (order != null) {
      final kept = [
        for (final t in order)
          if (titles.contains(t)) t
      ];
      groupOrder[type] = kept;
      await storage.setGroupOrder(profile.id, type, kept);
    }
    final shownAgain = <String>[];
    if (hidden != null && !isRestrictedViewer()) {
      for (final t in titles) {
        if (_savedHidden.contains(t) && !hidden.contains(t)) shownAgain.add(t);
      }
      hiddenGroups = {
        ..._savedHidden.where((t) => !titles.contains(t)),
        ...hidden.where(titles.contains),
      };
      await storage.setHiddenGroups(profile.id, _savedHidden);
    }
    onNotify();
    if (loadNewlyShown) {
      for (final t in shownAgain) {
        unawaited(_loadIfNewlyShown(t));
      }
    }
  }

  List<M3uGroup> _ordered(String type, List<M3uGroup> groups) {
    final order = groupOrder[type];
    if (order == null || order.isEmpty) return groups;
    final byTitle = <String, List<M3uGroup>>{};
    for (final g in groups) {
      (byTitle[g.title] ??= []).add(g);
    }
    final result = <M3uGroup>[];
    for (final title in order) {
      final matches = byTitle.remove(title);
      if (matches != null) result.addAll(matches);
    }
    for (final g in groups) {
      if (byTitle.containsKey(g.title)) result.add(g);
    }
    return result;
  }

  List<String> groupTitlesInOrder(String type) => switch (type) {
        'tv' => tvGroups,
        'vod' => vodGroups,
        _ => seriesGroups,
      }
          .map((g) => g.title)
          .toSet()
          .toList();

  Future<int?> moveGroup(String type, String title, int delta,
      {List<String>? shown}) async {
    final all = switch (type) {
      'tv' => tvGroups,
      'vod' => vodGroups,
      _ => seriesGroups,
    }
        .map((g) => g.title)
        .toSet()
        .toList();

    final shownSet = shown?.toSet();
    final visible = all
        .where((t) =>
            shownSet != null ? shownSet.contains(t) : !hiddenGroups.contains(t))
        .toList();
    final from = visible.indexOf(title);
    if (from < 0) return null;
    final to = (from + delta).clamp(0, visible.length - 1);
    if (to == from) return from;
    final anchor = visible[to];
    all.remove(title);
    final anchorIndex = all.indexOf(anchor);
    all.insert(delta < 0 ? anchorIndex : anchorIndex + 1, title);
    groupOrder[type] = all;
    await storage.setGroupOrder(profile.id, type, all);
    onNotify();
    return to;
  }

  List<M3uGroup> get tvGroups {
    final ordered = _ordered('tv', _providerTvGroups);

    final groups = [
      for (final g in ordered)
        if (!isDispatcharrFavoritesGroup(g.title)) g
    ];
    if (mergeHiddenGroups.isEmpty) return groups;
    return [
      for (final g in groups)
        mergeHiddenGroups.contains(g.title) && !g.isHidden
            ? M3uGroup(
                title: g.title,
                playlistId: g.playlistId,
                channels: g.channels,
                isHidden: true)
            : g
    ];
  }

  List<Channel> get mappedFavoriteChannels {
    if (!isXtream) {
      return [
        for (final c in allLiveChannels)
          if (isDispatcharrFavoritesGroup(liveGroupOf(c))) c
      ];
    }
    final titles = <String>{};
    for (final raw in sourceTvGroupTitles) {
      final shown = edits.groupTitle(raw);
      if (isDispatcharrFavoritesGroup(raw) ||
          isDispatcharrFavoritesGroup(shown)) {
        titles.add(shown);
      }
    }
    if (titles.isEmpty) {
      return [
        for (final c in liveChannels)
          if (isDispatcharrFavoritesGroup(liveGroupOf(c))) c
      ];
    }
    return [for (final title in titles) ...liveChannelsInGroup(title)];
  }

  List<M3uGroup> get _providerTvGroups {

    final byTitle = <String, M3uGroup>{};
    for (final g in _sourceTvGroups) {
      final title = edits.groupTitle(g.title);
      final prev = byTitle[title];
      byTitle[title] = M3uGroup(
        title: title,
        playlistId: profile.id,
        channels: prev == null ? g.channels : [...prev.channels, ...g.channels],
        isHidden: hiddenGroups.contains(title),
      );
    }
    return byTitle.values.toList();
  }

  List<String> get sourceTvGroupTitles =>
      [for (final g in _sourceTvGroups) g.title];

  List<M3uGroup> get _sourceTvGroups {
    if (isXtream) {

      if (liveCategories.isEmpty && liveChannels.isNotEmpty) {
        final titles = <String>{for (final c in liveChannels) c.group};
        return [
          for (final t in titles)
            if (t.isNotEmpty)
              M3uGroup(
                title: t,
                playlistId: profile.id,
                channels: const [],
                isHidden: hiddenGroups.contains(t),
              )
        ];
      }
      return liveCategories
          .map((c) => M3uGroup(
                title: c.name,
                playlistId: profile.id,
                channels: const [],
                isHidden: hiddenGroups.contains(c.name),
              ))
          .toList();
    }
    return _m3uGroupsOf('tv');
  }

  List<M3uGroup> get vodGroups => _ordered('vod', _providerVodGroups);

  List<M3uGroup> get _providerVodGroups {
    if (catalogInDb) {
      return vodCategories
          .map((c) => M3uGroup(
                title: c.name,
                playlistId: profile.id,
                channels: vodByCategoryName[c.name] ?? const [],
                isHidden: hiddenGroups.contains(c.name),
              ))
          .toList();
    }
    return _m3uGroupsOf('vod');
  }

  List<M3uGroup> get seriesGroups => _ordered('series', _providerSeriesGroups);

  List<M3uGroup> get _providerSeriesGroups {
    if (catalogInDb) {
      return seriesCategories
          .map((c) => M3uGroup(
                title: c.name,
                playlistId: profile.id,
                channels: const [],
                isHidden: hiddenGroups.contains(c.name),
              ))
          .toList();
    }
    return _m3uGroupsOf('series');
  }

  List<Channel> visibleChannels(
      {String? groupTitle, required String category}) {

    if (groupTitle != null && isGroupLockedNow(groupTitle)) return const [];

    if (m3uCatalogInDb && category == 'vod') return _vodRows(groupTitle);
    if (m3uCatalogInDb && category == 'series') return const [];
    if (isXtream) {
      switch (category) {
        case 'tv':
          final grouped = groupTitle != null
              ? _orderedChannels(groupTitle, _liveChannelsOfGroup(groupTitle))
              : liveChannels
                  .where((c) => !hiddenGroups.contains(liveGroupOf(c)));
          final list = grouped.toList();

          final savedOrder = groupTitle == null ? null : channelOrder[groupTitle];
          if (groupTitle == kLive247Channels &&
              (savedOrder == null || savedOrder.isEmpty) &&
              list.length > 1) {
            list.sort((a, b) =>
                a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          }
          list.removeWhere((c) => isLiveHidden(c.rawId));
          return list;
        case 'vod':
          return _vodRows(groupTitle);
        default:
          return const [];
      }
    }

    if (groupTitle != null) {
      final inGroup = _m3uGroupEntries(groupTitle, category).where(
          (c) => (category == 'tv' ? liveGroupOf(c) : c.group) == groupTitle);
      final list =
          category == 'tv' ? _orderedChannels(groupTitle, inGroup) : inGroup;
      return (category == 'tv'
              ? list.where((c) => !isLiveHidden(c.rawId))
              : list)
          .toList();
    }
    return m3uEntriesOf(category)
        .where((c) =>
            !hiddenGroups
                .contains(category == 'tv' ? liveGroupOf(c) : c.group) &&
            (category != 'tv' || !isLiveHidden(c.rawId)))
        .toList();
  }

  List<Channel> _vodRows(String? groupTitle) => groupTitle != null
      ? (vodByCategoryName[groupTitle] ?? const [])
      : vodByCategoryName.entries
          .where((e) => !hiddenGroups.contains(e.key))
          .expand((e) => e.value)
          .toList();

  Iterable<Channel> _m3uGroupEntries(String groupTitle, String category) {
    final bucket = _m3uList.groupsOf[category]?[groupTitle];
    if (category != 'tv') return bucket ?? const [];
    if (bucket == null || edits.renamesGroups) {
      return m3uEntriesOf('tv');
    }
    return bucket;
  }

  List<Channel> hiddenLiveChannels({bool groups = true}) {
    final live = isXtream ? liveChannels : m3uEntriesOf('tv');
    return live
        .where((c) =>
            (groups && hiddenGroups.contains(liveGroupOf(c))) ||
            isLiveHidden(c.rawId))
        .toList();
  }

  List<Channel> liveChannelsOfHiddenGroups() {
    if (_savedHidden.isEmpty) return const [];
    return allLiveChannels
        .where((c) =>
            _savedHidden.contains(liveGroupOf(c)) &&
            !isLiveHidden(c.rawId) &&
            !isChannelLockedNow(c))
        .toList();
  }

  Iterable<Channel> _orderedChannels(
      String groupTitle, Iterable<Channel> inGroup) {
    final order = channelOrder[groupTitle];
    if (order == null || order.isEmpty) return inGroup;
    final byRawId = {for (final c in inGroup) c.rawId: c};
    return [
      for (final rawId in order)
        if (byRawId.remove(rawId) case final c?) c,
      ...inGroup.where((c) => byRawId.containsKey(c.rawId)),
    ];
  }

  Future<int?> moveChannel(String groupTitle, String rawId, int delta) async {
    final source = isXtream ? liveChannels : channels;
    final all = _orderedChannels(
            groupTitle, source.where((c) => liveGroupOf(c) == groupTitle))
        .map((c) => c.rawId)
        .toList();
    final visible = all.where((id) => !isLiveHidden(id)).toList();
    final from = visible.indexOf(rawId);
    if (from < 0) return null;
    final to = (from + delta).clamp(0, visible.length - 1);
    if (to == from) return from;
    final anchor = visible[to];
    all.remove(rawId);
    final anchorIndex = all.indexOf(anchor);
    all.insert(delta < 0 ? anchorIndex : anchorIndex + 1, rawId);
    channelOrder[groupTitle] = all;
    channelOrderVersion++;
    await storage.setChannelOrder(profile.id, channelOrder);
    onNotify();
    return to;
  }

  Future<void> setChannelOrder(String groupTitle, List<String> rawIds) async {
    final source = isXtream ? liveChannels : channels;
    final current = _orderedChannels(
            groupTitle, source.where((c) => liveGroupOf(c) == groupTitle))
        .map((c) => c.rawId)
        .toList();
    final inGroup = current.toSet();
    final first = <String>[
      for (final id in rawIds.toSet())
        if (inGroup.contains(id)) id,
    ];
    final firstSet = first.toSet();
    channelOrder[groupTitle] = [
      ...first,
      ...current.where((id) => !firstSet.contains(id)),
    ];
    channelOrderVersion++;
    await storage.setChannelOrder(profile.id, channelOrder);
    onNotify();
  }

  String liveGroupOf(Channel c) =>
      myGroupOf?.call(c) ?? edits.groupTitle(c.group);

  int Function()? liveGroupsToken;
  Map<String, List<Channel>>? _liveByGroup;
  int? _liveByGroupToken;

  List<Channel> liveChannelsInGroup(String groupTitle) =>
      _liveChannelsOfGroup(groupTitle);

  List<Channel> _liveChannelsOfGroup(String groupTitle) {
    final token = Object.hash(identityHashCode(liveChannels),
        liveChannels.length, identityHashCode(edits), liveGroupsToken?.call());
    var index = _liveByGroup;
    if (index == null || _liveByGroupToken != token) {
      final sw = Stopwatch()..start();
      index = <String, List<Channel>>{};
      for (final c in liveChannels) {
        (index[liveGroupOf(c)] ??= <Channel>[]).add(c);
      }
      PerfDiagnostics.part('groupIndex', sw.elapsedMicroseconds);
      _liveByGroup = index;
      _liveByGroupToken = token;
    }
    return index[groupTitle] ?? const <Channel>[];
  }

  Future<int> setChannelsHidden(Iterable<String> rawIds, bool hidden) async {
    var changed = 0;
    for (final id in rawIds) {
      if (hidden ? hiddenChannels.add(id) : hiddenChannels.remove(id)) {
        changed++;
      }
    }
    if (changed == 0) return 0;
    await storage.setHiddenChannels(profile.id, hiddenChannels);
    onNotify();
    return changed;
  }

  Future<void> toggleChannelHidden(String rawId) async {
    if (hiddenChannels.contains(rawId)) {
      hiddenChannels.remove(rawId);
    } else {
      hiddenChannels.add(rawId);
    }
    await storage.setHiddenChannels(profile.id, hiddenChannels);
    onNotify();
  }

  Future<void> setEpgIdOverride(String rawId, String? epgId,
      {bool isAuto = false}) async {
    if (epgId == null || epgId.isEmpty) {
      epgIdOverrides.remove(rawId);
    } else {
      epgIdOverrides[rawId] = epgId;
    }
    if (isAuto && epgId != null && epgId.isNotEmpty) {
      autoPairedEpgOverrides.add(rawId);
    } else {
      autoPairedEpgOverrides.remove(rawId);
    }
    await storage.setEpgIdOverrides(profile.id, epgIdOverrides);
    await storage.setAutoPairedEpgOverrides(profile.id, autoPairedEpgOverrides);
    for (final channel in channels) {
      if (channel.rawId == rawId) channel.epgIdOverride = epgIdOverrides[rawId];
    }
    for (final channel in liveChannels) {
      if (channel.rawId == rawId) channel.epgIdOverride = epgIdOverrides[rawId];
    }
    guideLinksVersion++;
    onNotify();
  }

  Future<void> setEpgIdOverridesBulk(Map<String, String> newOverrides) async {
    if (newOverrides.isEmpty) return;
    epgIdOverrides.addAll(newOverrides);
    autoPairedEpgOverrides.addAll(newOverrides.keys);
    await storage.setEpgIdOverrides(profile.id, epgIdOverrides);
    await storage.setAutoPairedEpgOverrides(profile.id, autoPairedEpgOverrides);
    for (final channel in channels) {
      final id = newOverrides[channel.rawId];
      if (id != null) channel.epgIdOverride = id;
    }
    for (final channel in liveChannels) {
      final id = newOverrides[channel.rawId];
      if (id != null) channel.epgIdOverride = id;
    }
    guideLinksVersion++;
    onNotify();
  }

  Future<void> restoreEpgIdOverrides(Map<String, String?> values,
      {bool isAuto = true}) async {
    if (values.isEmpty) return;
    for (final e in values.entries) {
      final id = e.value;
      if (id == null || id.isEmpty) {
        epgIdOverrides.remove(e.key);
        autoPairedEpgOverrides.remove(e.key);
      } else {
        epgIdOverrides[e.key] = id;
        if (isAuto) {
          autoPairedEpgOverrides.add(e.key);
        } else {
          autoPairedEpgOverrides.remove(e.key);
        }
      }
    }
    await storage.setEpgIdOverrides(profile.id, epgIdOverrides);
    await storage.setAutoPairedEpgOverrides(profile.id, autoPairedEpgOverrides);
    for (final channel in [...channels, ...liveChannels]) {
      if (values.containsKey(channel.rawId)) {
        channel.epgIdOverride = epgIdOverrides[channel.rawId];
      }
    }
    guideLinksVersion++;
    onNotify();
  }

  Future<void> setChannelLink(String rawId, ChannelLink? link,
      {bool isAuto = false}) async {
    if (link == null) {
      channelLinks.remove(rawId);
    } else {
      channelLinks[rawId] = link;
    }
    if (isAuto && link != null) {
      autoPairedChannelLinks.add(rawId);
    } else {
      autoPairedChannelLinks.remove(rawId);
    }
    await storage.setChannelLinks(profile.id, channelLinks);
    await storage.setAutoPairedChannelLinks(profile.id, autoPairedChannelLinks);
    onNotify();
  }

  Future<void> setChannelLinksBulk(Map<String, ChannelLink> newLinks) async {
    if (newLinks.isEmpty) return;
    channelLinks.addAll(newLinks);
    autoPairedChannelLinks.addAll(newLinks.keys);
    await storage.setChannelLinks(profile.id, channelLinks);
    await storage.setAutoPairedChannelLinks(profile.id, autoPairedChannelLinks);
    onNotify();
  }

  List<XtreamSeries> visibleSeries(String? categoryName) {

    if (categoryName != null && isGroupLockedNow(categoryName)) {
      return const [];
    }
    if (categoryName != null) {
      return GoneSeries.without(
          seriesByCategoryName[categoryName] ?? const [], (s) => s.id);
    }
    return GoneSeries.without(
        seriesByCategoryName.entries
            .where((e) => !hiddenGroups.contains(e.key))
            .expand((e) => e.value)
            .toList(),
        (s) => s.id);
  }

  Future<void> setGroupColor(String title, String? colorId) =>
      setGroupColorMany([title], colorId);

  Future<void> setGroupColorMany(
      Iterable<String> titles, String? colorId) async {
    final next = {...groupColors};
    for (final title in titles) {
      if (colorId == null) {
        next.remove(title);
      } else {
        next[title] = colorId;
      }
    }
    groupColors = next;
    await storage.setGroupColors(profile.id, next);
    onNotify();
  }

  Future<void> setGroupFavorited(String title, bool favorited) async {
    if (favorited) {
      favoritedGroups.add(title);
    } else {
      favoritedGroups.remove(title);
    }
    await storage.setFavoritedGroups(profile.id, favoritedGroups);
    onNotify();
  }

  Future<void> toggleGroupHidden(String groupTitle) async {
    final hidden = !hiddenGroups.contains(groupTitle);
    await _applyGroupHiddenChange([groupTitle], hidden);
    onNotify();
  }

  Future<void> setGroupHidden(String groupTitle, bool hidden,
      {bool loadImmediately = true}) async {
    await _applyGroupHiddenChange([groupTitle], hidden);
    onNotify();
    if (!hidden && loadImmediately) unawaited(_loadIfNewlyShown(groupTitle));
  }

  Future<void> setGroupsHidden(Iterable<String> groupTitles, bool hidden,
      {bool loadImmediately = true}) async {
    await _applyGroupHiddenChange(groupTitles, hidden);
    onNotify();
    if (!hidden && loadImmediately) {
      for (final title in groupTitles) {
        unawaited(_loadIfNewlyShown(title));
      }
    }
  }

  Future<void> _loadIfNewlyShown(String groupTitle) async {
    if (!isXtream) return;
    if (vodCategoryIdByName.containsKey(groupTitle)) {
      await ensureCategoryLoaded(groupTitle, 'vod');
    } else if (seriesCategoryIdByName.containsKey(groupTitle)) {
      await ensureCategoryLoaded(groupTitle, 'series');
    }
  }
}

class _EditsIds {
  _EditsIds.of(PlaylistEdits e)
      : names = Map.of(e.names),
        logos = Map.of(e.logos),
        hidden = Set.of(e.hidden),
        shown = Set.of(e.shown),
        fallbacks = {
          for (final f in e.fallbacks.entries) f.key: List.of(f.value)
        };

  final Map<String, String> names, logos;
  final Set<String> hidden, shown;
  final Map<String, List<String>> fallbacks;

  Set<String> touched(PlaylistEdits next, String prefix) {
    final raw = <String>{};
    for (final pair in [(names, next.names), (logos, next.logos)]) {
      for (final k in {...pair.$1.keys, ...pair.$2.keys}) {
        if (pair.$1[k] != pair.$2[k]) raw.add(k);
      }
    }
    for (final pair in [(hidden, next.hidden), (shown, next.shown)]) {
      raw
        ..addAll(pair.$1.difference(pair.$2))
        ..addAll(pair.$2.difference(pair.$1));
    }
    final ids = <String>{};
    for (final k in {...fallbacks.keys, ...next.fallbacks.keys}) {
      final a = fallbacks[k] ?? const <String>[];
      final b = next.fallbacks[k] ?? const <String>[];
      if (a.length != b.length ||
          [for (var i = 0; i < a.length; i++) a[i] != b[i]].any((x) => x)) {
        raw.add(k);
      }
      for (final id in b) {
        if (!a.contains(id)) ids.add(id);
      }
    }
    return {for (final r in raw) '$prefix$r', ...ids};
  }
}

List<XtreamCategory> _decodeCategoryList(String raw) =>
    (jsonDecode(raw) as List)
        .map((e) => XtreamCategory.fromJson(e as Map<String, dynamic>))
        .toList();

List<Channel> _readM3uChannelsFile(String path) =>
    _readChannelsFile(path).map(M3uParser.withCatalogType).toList();

Map<String, int> _readFirstSeen(String path) => {
      for (final e
          in (jsonDecode(File(path).readAsStringSync()) as Map).entries)
        if (e.value is int) e.key as String: e.value as int
    };

String _encodeFirstSeen(Map<String, int> seen) => jsonEncode(seen);

({List<Channel> channels, Set<String> hidden, Map<String, String> keys})
    _readLiveChannelsFile((String, String) args) {
  final (path, editsJson) = args;
  final channels = _readChannelsFile(path);
  final hidden = PlaylistEdits.decode(editsJson).apply(channels);
  return (
    channels: channels,
    hidden: hidden,
    keys: channelCopyKeysOf(channels.map((c) => c.name)),
  );
}

List<Channel> _readChannelsFile(String path) => Channel.withUniqueIds(
    _decodeLiveChannelsBatch(File(path).readAsStringSync()));

List<Channel> _decodeLiveChannelsBatch(String raw) => (jsonDecode(raw) as List)
    .map((e) => Channel.fromJson(e as Map<String, dynamic>))
    .toList();

String _encodeJsonList(List<Map<String, dynamic>> maps) => jsonEncode(maps);

String _hostLabel(String server) {
  final host = Uri.tryParse(server)?.host ?? '';
  return host.isEmpty ? server : host;
}

bool _isAccountRejection(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('invalid xtream username') ||
      text.contains('account is not active');
}

class _LockTitles {
  Set<String>? _entries;
  PlaylistEdits? _edits;
  Set<String> _titles = const {};

  Set<String> of(Set<String> entries, PlaylistEdits edits) {
    if (identical(entries, _entries) && identical(edits, _edits)) {
      return _titles;
    }
    _entries = entries;
    _edits = edits;
    return _titles = {
      ...entries,
      if (edits.renamesGroups)
        for (final e in entries) edits.groupTitle(e),
    };
  }
}

class _HiddenAndLocked extends SetBase<String> {
  _HiddenAndLocked(this._session, this._saved);

  final PlaylistSession _session;
  final Set<String> _saved;

  Set<String> get _locked => _session.lockedNowTitles;

  @override
  bool contains(Object? element) =>
      _saved.contains(element) || _locked.contains(element);

  @override
  bool add(String value) => _saved.add(value);

  @override
  bool remove(Object? value) => _saved.remove(value);

  @override
  String? lookup(Object? element) =>
      contains(element) ? element as String : null;

  @override
  Iterator<String> get iterator => toSet().iterator;

  @override
  int get length => toSet().length;

  @override
  Set<String> toSet() => {..._saved, ..._locked};
}

class _KidsHiddenGroups extends SetBase<String> {
  _KidsHiddenGroups(this._session, Set<String> allowed)
      : _allowed = {
          for (final g in allowed)
            if (!isAdultGroupName(g)) g
        } {
    _known = _session._allKnownGroupTitles();
    _hidden = {
      for (final t in _known)
        if (contains(t)) t
    };
  }

  final PlaylistSession _session;
  final Set<String> _allowed;
  late final Set<String> _known;
  late final Set<String> _hidden;

  PlaylistEdits? _editsSeen;
  Set<String> _allowedRenamed = const {};

  bool _allowedUnderEditorName(String title) {
    final edits = _session.edits;
    if (!identical(edits, _editsSeen)) {
      _editsSeen = edits;
      _allowedRenamed = !edits.renamesGroups
          ? const {}
          : {for (final g in _allowed) edits.groupTitle(g)};
    }
    return _allowedRenamed.contains(title);
  }

  @override
  bool contains(Object? element) {
    if (element is! String) return false;
    if (isAdultGroupName(element)) return true;
    if (_allowed.contains(element) || _allowedUnderEditorName(element)) {
      return false;
    }

    if (_known.contains(element)) return true;
    if (element.startsWith('\u0000')) return false;
    return !(_session.isOwnGroup?.call(element) ?? false);
  }

  @override
  Iterator<String> get iterator => _hidden.iterator;

  @override
  int get length => _hidden.length;

  @override
  String? lookup(Object? element) =>
      contains(element) ? element as String : null;

  @override
  bool add(String value) =>
      throw UnsupportedError('A kids profile hides groups by its allowlist');

  @override
  bool remove(Object? value) =>
      throw UnsupportedError('A kids profile hides groups by its allowlist');

  @override
  Set<String> toSet() => {..._hidden};
}
