import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'package:http/http.dart' as http;
import '../models/channel.dart';
import '../models/m3u_group.dart';
import '../models/playlist_profile.dart';
import '../models/series_details.dart';
import '../models/vod_details.dart';
import '../models/xtream_series.dart';
import '../l10n/l10n.dart';
import '../utils/adult_groups.dart';
import '../utils/channel_name_matching.dart';
import '../utils/constants.dart';
import '../utils/favorite_live_sort.dart';
import '../utils/group_colors.dart';
import 'catalog_database.dart';
import 'cloud_catalog.dart';
import 'gone_series.dart';
import 'xtream_api_service.dart' show XtreamGuideListing, XtreamHttpError;
import 'content_updates.dart';
import 'channel_name_events.dart';
import 'epg_service.dart';
import 'live_stream_format.dart';
import 'playlist_session.dart';
import 'saved_live_channels.dart';
import 'storage_service.dart';
import 'local_playlist_files.dart';
import 'tmdb_enrichment_service.dart';
import 'user_groups.dart';
import 'xtream_switch.dart';
import '../utils/xtream.dart';
import 'channel_copy_fallback.dart';
import 'connection_check.dart';
import 'playlist_edits.dart';
import 'perf_diagnostics.dart';
import 'trending_match.dart';
import '../utils/title_search.dart';

class PlaylistManager extends ChangeNotifier {
  PlaylistManager(this._storage, this._catalogDb);

  final StorageService _storage;
  final CatalogDatabase _catalogDb;

  final ValueNotifier<int> laneClock = ValueNotifier(0);

  bool _deferredNotifyPending = false;

  int get notifyCount => _notifyCount;
  int _notifyCount = 0;

  int get favoritesVersion => _favoritesVersion;
  int _favoritesVersion = 0;

  @override
  void notifyListeners() {
    PerfDiagnostics.notifies++;
    _notifyCount++;

    _liveCounts = null;
    _placedCache = null;
    _visibleCache.clear();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_deferredNotifyPending) return;
      _deferredNotifyPending = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _deferredNotifyPending = false;
        PerfDiagnostics.timedSync('notify', super.notifyListeners);
      });
      return;
    }

    PerfDiagnostics.timedSync('notify', super.notifyListeners);
  }

  Set<String> _favoriteIds = {};
  Set<String> _favoriteSeriesIds = {};

  final Map<String, Channel> _favoriteVod = {};
  final Map<String, XtreamSeries> _favoriteShows = {};
  String? _favoriteCatalogKey;
  Future<void>? _favoriteCatalogFuture;
  int _favoriteCatalogGeneration = 0;

  void _invalidateFavoriteCatalog({bool clear = false}) {
    _favoriteCatalogGeneration++;
    _favoritesVersion++;
    _favoriteCatalogKey = null;
    _favoriteCatalogFuture = null;
    if (clear) {
      _favoriteVod.clear();
      _favoriteShows.clear();
    }
  }

  @override
  void dispose() {
    _favoriteCatalogGeneration++;
    _eventRefreshTimer?.cancel();
    _shownCountsTimer?.cancel();
    liveCountsShown.dispose();
    super.dispose();
  }

  static const eventListMaxAge = Duration(hours: 1);
  Timer? _eventRefreshTimer;
  Future<void>? _eventRefreshRun;

  Future<void> startEventChannelRefresh() {
    _eventRefreshTimer ??= Timer.periodic(const Duration(minutes: 10),
        (_) => unawaited(refreshEventChannelsIfStale()));
    return refreshEventChannelsIfStale();
  }

  Future<void> refreshEventChannelsIfStale() => _eventRefreshRun ??=
      _refreshEventChannels().whenComplete(() => _eventRefreshRun = null);

  Future<void> _refreshEventChannels() async {
    if (CloudCatalog.instance.isConfigured) {
      await refreshLiveLists();
      return;
    }
    for (final s in _loadedSessionsSorted) {
      final state = SchedulerBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      if (!s.isXtream ||
          !s.liveListOlderThan(eventListMaxAge) ||
          !s.hasEventChannels) {
        continue;
      }
      await s.refreshLiveList();
    }
  }

  Future<void> refreshLiveLists() async {
    final sessions = [
      for (final s in _enabledSessionsSorted)
        if (s.isXtream) s
    ];
    if (CloudCatalog.instance.isConfigured) {
      await CloudCatalog.instance.syncLive(sessions);
      return;
    }
    for (final s in sessions) {
      await s.refreshLiveList();
    }
  }

  Future<void> refreshLiveNumbers() async {
    for (final s in _enabledSessionsSorted) {
      if (!s.isXtream ||
          s.liveChannels.isEmpty ||
          s.liveChannels.any((c) => c.number != null)) {
        continue;
      }
      final done = await s.refreshLiveList();
      debugPrint('ChannelNumbers: live list of ${s.profile.id} fetched '
          'again for its numbers: $done');
    }
  }

  bool _activeViewerRestricted = false;

  Set<String> _viewerOff = const {};

  bool get activeViewerRestricted => _activeViewerRestricted;

  final List<PlaylistSession> _sessions = [];

  PlaylistSession? _foregroundSession;

  bool _initializing = false;
  final Completer<void> _profilesReady = Completer<void>();

  Future<void> get profilesReady => _profilesReady.future;

  void _noteProfilesReady() {
    if (!_profilesReady.isCompleted) _profilesReady.complete();
  }

  bool get isLoading =>
      _initializing || (_foregroundSession?.isLoading ?? false);
  String? get error => _foregroundSession?.error;
  DateTime? get lastLoaded => _foregroundSession?.lastLoaded;
  String? get loadingPhase => _foregroundSession?.loadingPhase;
  int? get downloadPercent => _foregroundSession?.downloadPercent;
  int get downloadCount => _foregroundSession?.downloadCount ?? 0;
  bool get catalogLanes => _foregroundSession?.catalogLanes ?? false;
  int get catalogPercent => _foregroundSession?.catalogPercent ?? 0;
  int get livePercent => _foregroundSession?.livePercent ?? 0;
  int get liveCount => _foregroundSession?.liveCount ?? 0;
  int get moviePercent => _foregroundSession?.moviePercent ?? 0;
  int get movieCount => _foregroundSession?.movieCount ?? 0;
  int get showPercent => _foregroundSession?.showPercent ?? 0;
  int get showCount => _foregroundSession?.showCount ?? 0;
  Map<String, int>? get lastLoadSummary => _foregroundSession?.lastLoadSummary;
  bool get isWarmingCatalog => _foregroundSession?.isWarmingCatalog ?? false;
  int get warmCatalogDone => _foregroundSession?.warmCatalogDone ?? 0;
  int get warmCatalogTotal => _foregroundSession?.warmCatalogTotal ?? 0;
  int get vodCatalogDone => _foregroundSession?.vodCatalogDone ?? 0;
  int get vodCatalogTotal => _foregroundSession?.vodCatalogTotal ?? 0;
  int get seriesCatalogDone => _foregroundSession?.seriesCatalogDone ?? 0;
  int get seriesCatalogTotal => _foregroundSession?.seriesCatalogTotal ?? 0;

  List<PlaylistProfile> get profiles => _sessions.map((s) => s.profile).toList()
    ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  bool _shown(PlaylistSession s) =>
      s.profile.enabled && !_viewerOff.contains(s.profile.id);

  List<PlaylistSession> get _enabledSessionsSorted =>
      _sessions.where(_shown).toList()
        ..sort((a, b) => a.profile.sortOrder.compareTo(b.profile.sortOrder));

  List<PlaylistSession> get _loadedSessionsSorted =>
      _sessions.where((s) => s.profile.enabled).toList()
        ..sort((a, b) => a.profile.sortOrder.compareTo(b.profile.sortOrder));

  List<PlaylistSession> _enabledSessionsSortedFor(String tabCategory) =>
      _sessions.where(_shown).toList()
        ..sort((a, b) => a.profile
            .sortOrderFor(tabCategory)
            .compareTo(b.profile.sortOrderFor(tabCategory)));

  PlaylistSession? _sessionFor(String playlistId) {
    for (final s in _sessions) {
      if (s.profile.id == playlistId) return s;
    }
    return null;
  }

  bool isPlaylistEnabled(String playlistId) {
    final s = _sessionFor(playlistId);
    return s != null && _shown(s);
  }

  Future<List<Channel>> visibleVodByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await _catalogDb.getVodByIds(ids);
    final loaded = {for (final c in allCachedVod) c.id: c};
    final byId = {for (final c in rows) c.id: loaded[c.id] ?? c};
    return [
      for (final id in ids)
        if (byId[id] case final c?)
          if (canSeeMovie(c)) c,
    ];
  }

  bool canSeeMovie(Channel movie) =>
      isPlaylistEnabled(movie.playlistId) &&
      !_isHiddenForActiveViewer(movie.playlistId, movie.group);

  bool isPlaylistOffForViewer(String playlistId) =>
      _viewerOff.contains(playlistId);

  bool isPlaylistLoaded(String playlistId) =>
      _sessionFor(playlistId)?.profile.enabled ?? false;

  List<PlaylistProfile> get shownProfiles => [
        for (final p in profiles)
          if (p.enabled && !_viewerOff.contains(p.id)) p,
      ];

  Future<void> setPlaylistShown(String playlistId, bool shown) async {
    final ids = playlistViewers(playlistId);
    final active = _storage.getActiveViewerId();
    shown ? ids.add(active) : ids.remove(active);
    await setPlaylistProfiles(playlistId, ids);
  }

  Set<String> playlistViewers(String playlistId) => {
        for (final v in _viewerIds())
          if (_onFor(v, playlistId)) v,
      };

  Future<void> setPlaylistProfiles(
      String playlistId, Set<String> viewerIds) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    final viewers = _viewerIds();
    final anyone = viewers.any(viewerIds.contains);
    for (final v in viewers) {
      final off = _storage.getPlaylistsOff(viewerId: v);
      final want = anyone && !viewerIds.contains(v);
      if (off.contains(playlistId) == want) continue;
      await _storage.setPlaylistsOff(
          want ? {...off, playlistId} : (off..remove(playlistId)),
          viewerId: v);
    }
    _viewerOff = _storage.getPlaylistsOff();
    debugPrint('PlaylistManager: playlist ..${_tail(playlistId)} shown to '
        '${viewerIds.where(viewers.contains).length} of ${viewers.length} '
        'profile(s)');

    _invalidateFavoriteCatalog(clear: true);
    if (session.profile.enabled != anyone) {
      await setPlaylistEnabled(playlistId, anyone);
    } else {
      notifyListeners();
    }
    unawaited(ensureFavoriteCatalogLoaded());
  }

  bool _onFor(String viewerId, String playlistId) =>
      isPlaylistLoaded(playlistId) && !_offFor(viewerId, playlistId);

  bool _offFor(String viewerId, String playlistId) =>
      _storage.getPlaylistsOff(viewerId: viewerId).contains(playlistId);

  List<String> _viewerIds() => [
        AppConstants.mainViewerId,
        for (final p in _storage.getViewerProfiles())
          if (p.id != AppConstants.mainViewerId) p.id,
      ];

  static String _tail(String id) =>
      id.length > 4 ? id.substring(id.length - 4) : id;

  bool get isXtream => _enabledSessionsSorted.any((s) => s.isXtream);

  bool get hasCatalogDb => _enabledSessionsSorted.any((s) => s.catalogInDb);

  bool catalogInDbFor(String playlistId) =>
      _sessionFor(playlistId)?.catalogInDb ?? false;

  Future<void> init() async {
    _invalidateFavoriteCatalog(clear: true);
    LiveStreamFormat.hlsAccounts = () => [
          for (final s in _sessions)
            if (s.profile.isXtream &&
                s.profile.liveHls &&
                (s.profile.xtreamUsername ?? '').isNotEmpty)
              '/live/${s.profile.xtreamUsername}/${s.profile.xtreamPassword}/',
        ];

    _initializing = true;
    notifyListeners();
    try {
      await _migrateLegacySinglePlaylist();
      await _reconcileFavoritesFromDbOnce();

      _catalogDb.isVodFavorite = (id) => _favoriteIds.contains(id);
      _catalogDb.isSeriesFavorite = (id) => _favoriteSeriesIds.contains(id);

      _favoriteIds = _storage.getFavorites();
      _favoritesViewer = _storage.getActiveViewerId();
      _favoriteSeriesIds = _storage.getFavoriteSeries();
      _activeViewerRestricted = _activeViewerIsRestricted();
      _viewerOff = _storage.getPlaylistsOff();
      _myGroups.load(_storage.getMyGroups());
      _myGroupColors = _storage.getGroupColors(GroupColor.ownScope);
      _logFavorites('start');

      _sessions
        ..clear()
        ..addAll(_storage.getPlaylists().map(_newSession));

      _noteProfilesReady();
      notifyListeners();

      await Future.wait(_loadedSessionsSorted.map((s) => s.restoreOrLoad()));
      unawaited(ensureFavoriteCatalogLoaded());
    } finally {
      _noteProfilesReady();
      _initializing = false;
      notifyListeners();
    }
  }

  Future<void> retryFailedConnections() async {
    await Future.wait(_loadedSessionsSorted
        .where((s) => s.error != null)
        .map((s) => s.restoreOrLoad()));
    _invalidateFavoriteCatalog(clear: true);
    await ensureFavoriteCatalogLoaded();
  }

  Future<void> _migrateLegacySinglePlaylist() async {
    if (_storage.getMigratedToMultiPlaylist()) return;
    if (_storage.getPlaylists().isNotEmpty) {

      await _storage.setMigratedToMultiPlaylist(true);
      return;
    }

    const migratedId = 'migrated_default';
    final mode = _storage.getLegacyPlaylistMode();
    final m3uUrl = _storage.getLegacyM3uUrl();
    final xtreamServer = _storage.getLegacyXtreamServer();
    final hasLegacyPlaylist =
        (mode == 'xtream' && xtreamServer != null && xtreamServer.isNotEmpty) ||
            (mode == 'm3u' && m3uUrl != null && m3uUrl.isNotEmpty);

    if (hasLegacyPlaylist) {
      final profile = PlaylistProfile(
        id: migratedId,
        name: 'My Playlist',
        mode: mode,
        m3uUrl: m3uUrl,
        epgUrl: _storage.getLegacyEpgUrl(),
        xtreamServer: xtreamServer,
        xtreamUsername: _storage.getLegacyXtreamUsername(),
        xtreamPassword: _storage.getLegacyXtreamPassword(),
        enabled: _storage.getLegacyPlaylistEnabled(),
        sortOrder: 0,
        syncFrequencyDays: _storage.getLegacySyncFrequencyDays(),
        createdAt: DateTime.now(),
      );
      await _storage.setPlaylists([profile]);
      await _storage.setHiddenGroups(
          migratedId, _storage.getLegacyHiddenGroups());
      await _storage.setFavoritedGroups(
          migratedId, _storage.getLegacyFavoritedGroups());
      final legacyLastSync = _storage.getLegacyLastFullSyncAt();
      if (legacyLastSync != null) {
        await _storage.setLastFullSyncAt(migratedId, legacyLastSync);
      }

      final oldFavorites = _storage.getFavorites();
      await _storage
          .setFavorites(oldFavorites.map((id) => '$migratedId::$id').toSet());
      final oldSeriesFavorites = _storage.getFavoriteSeries();
      await _storage.setFavoriteSeries(
          oldSeriesFavorites.map((id) => '$migratedId::series_$id').toSet());
    }

    await _storage.setMigratedToMultiPlaylist(true);
  }

  void _logFavorites(String when) {
    final viewer = _favoritesViewer;
    final here = {for (final p in _storage.getPlaylists()) p.id};
    final per = <String, int>{};
    var elsewhere = 0;
    for (final id in _favoriteIds) {
      final at = id.indexOf('::');
      final p = at < 0 ? '' : id.substring(0, at);
      if (here.contains(p)) {
        per[p] = (per[p] ?? 0) + 1;
      } else {
        elsewhere++;
      }
    }
    debugPrint('Favorites: $when '
        'viewer=${viewer == AppConstants.mainViewerId ? 'main' : 'profile ..${viewer.length > 4 ? viewer.substring(viewer.length - 4) : viewer}'} '
        'n=${_favoriteIds.length}'
        '${per.entries.map((e) => ' ${e.key}:${e.value}').join()}'
        '${elsewhere == 0 ? '' : ' elsewhere=$elsewhere'}');
  }

  bool _activeViewerIsRestricted() {
    final activeId = _storage.getActiveViewerId();
    if (activeId == AppConstants.mainViewerId) return false;
    for (final profile in _storage.getViewerProfiles()) {
      if (profile.id == activeId) return profile.isRestricted;
    }
    return false;
  }

  void applyActiveViewer() {
    _invalidateFavoriteCatalog(clear: true);
    _activeViewerRestricted = _activeViewerIsRestricted();
    _viewerOff = _storage.getPlaylistsOff();
    _favoriteIds = _storage.getFavorites();
    _favoritesViewer = _storage.getActiveViewerId();
    _logFavorites('reload');
    _savedLiveChecked.clear();
    _favoriteSeriesIds = _storage.getFavoriteSeries();
    _myGroups.load(_storage.getMyGroups());
    _myGroupColors = _storage.getGroupColors(GroupColor.ownScope);
    _reloadingViewer = true;
    try {
      for (final session in _sessions) {

        session.closeGroupLocks();
        session.reloadViewerState();
        session.restampFavorites();
      }
    } finally {
      _reloadingViewer = false;
    }

    for (final session in _sessions) {
      _checkSavedLive(session);
    }
    unawaited(ensureFavoriteCatalogLoaded());
    notifyListeners();
  }

  Future<List<(String, String)>> catalogMovieTmdbIds() async {
    final ids = _sessions.map((s) => s.profile.id).toList();
    try {
      return await _catalogDb.vodTmdbIds(ids);
    } catch (e) {
      debugPrint('PlaylistManager: catalog TMDB ids failed: $e');
      return const [];
    }
  }

  Future<void> _reconcileFavoritesFromDbOnce() async {
    if (_storage.getFavoritesDbReconciled()) return;
    final playlistIds = _storage.getPlaylists().map((p) => p.id).toList();
    if (playlistIds.isNotEmpty) {
      final dbVod = await _catalogDb.getAllFavoriteVod(playlistIds);
      final dbSeries = await _catalogDb.getAllFavoriteSeries(playlistIds);
      if (dbVod.isNotEmpty || dbSeries.isNotEmpty) {
        final favorites = _storage.getFavorites()
          ..addAll(dbVod.map((c) => c.id));
        final seriesFavorites = _storage.getFavoriteSeries()
          ..addAll(dbSeries.map((s) => s.id));
        await _storage.setFavorites(favorites);
        await _storage.setFavoriteSeries(seriesFavorites);
      }
    }
    await _storage.setFavoritesDbReconciled(true);
  }

  Future<void> addPlaylist(PlaylistProfile profile) async {
    final updated = [..._storage.getPlaylists(), profile];
    await _storage.setPlaylists(updated);
    _sessions.add(_newSession(profile));
    notifyListeners();
  }

  PlaylistSession _newSession(PlaylistProfile profile) {
    late final PlaylistSession session;
    session = PlaylistSession(
      profile: profile,
      storage: _storage,
      catalogDb: _catalogDb,
      favoriteIds: () => _favoriteIds,
      favoriteSeriesIds: () => _favoriteSeriesIds,
      isRestrictedViewer: () => _activeViewerRestricted,
      onNotify: notifyListeners,
      onLane: () => laneClock.value++,
      myGroupOf: _myGroupOf,
    )
      ..beforeM3uDownload = _startThroughXtream
      ..isOwnGroup = ((title) => _myGroups.contains(title))
      ..liveGroupsToken = _liveCountsSignature
      ..onEditsApplied = () {
        recomputeMerge();
        _checkSavedLive(session);
      }
      ..onPlaylistGuides =
          (urls) => unawaited(_keepPlaylistGuides(session, urls));
    return session;
  }

  void Function(List<EpgSource> sources)? onGuidesFound;

  Future<void> _keepPlaylistGuides(
      PlaylistSession session, List<String> urls) async {
    final before = session.profile.playlistEpgUrls;
    if (before != null && listEquals(before, urls)) return;
    if (_sessionFor(session.profile.id) != session) return;
    final profile = session.profile.copyWith(playlistEpgUrls: urls);
    await updatePlaylist(profile);
    debugPrint('PlaylistGuides: ${profile.id} names ${urls.length} '
        'guide(s)${profile.epgUrl?.isNotEmpty ?? false ? ' (typed one used)' : ''}');
    if (!profile.enabled || (profile.epgUrl?.isNotEmpty ?? false)) return;
    final added = [
      for (final url in urls)
        if (!(before ?? const <String>[]).contains(url)) url
    ];
    if (added.isEmpty) return;
    onGuidesFound?.call([
      for (final url in added)
        (url: url, knownChannelIds: knownChannelIdsFor(profile.id))
    ]);
  }

  Future<void> switchPlaylistType(PlaylistProfile profile) async {
    await _sessionFor(profile.id)?.deleteM3uFiles();
    await _catalogDb.clearForPlaylist(profile.id);
    await _storage.setPlaylists([
      for (final p in _storage.getPlaylists()) p.id == profile.id ? profile : p
    ]);
    final index = _sessions.indexWhere((s) => s.profile.id == profile.id);
    final fresh = _newSession(profile);
    if (index >= 0) {
      _sessions[index] = fresh;
    } else {
      _sessions.add(fresh);
    }
    if (_foregroundSession?.profile.id == profile.id) _foregroundSession = null;
    notifyListeners();
  }

  final _xtreamAsked = <String>{};

  static const xtreamRecheckAfter = Duration(days: 7);

  String? xtreamSwitchBlocker(PlaylistProfile profile,
      {bool userAsked = false}) {
    if (!userAsked) {
      if (profile.localFile) return 'a file playlist';
      if (_storage.getWireGuardPlaylists().containsKey(profile.id)) {
        return 'its WireGuard tunnel';
      }
      final dns = _storage.getPlaylistDns()[profile.id];
      if (dns != null && dns != 'system') return 'its DNS choice';
    }
    final kept = _storage.channelDataFor(profile.id);
    return kept.isEmpty
        ? null
        : 'saved under its channel ids (${kept.join(', ')})';
  }

  Future<bool> _switchToXtream(PlaylistSession session) async {
    final profile = session.profile;
    final link = profile.m3uUrl ?? '';
    if (profile.isXtream ||
        profile.localFile ||
        link.isEmpty ||
        !_xtreamAsked.add(profile.id)) {
      return false;
    }
    final getPhp = XtreamHelper.fromM3uUrl(link) != null;
    if (getPhp && !XtreamSwitch.plainExport(link)) return false;
    final hash = XtreamSwitch.linkHash(link);
    final checked = _storage.getXtreamSwitchChecked(profile.id);
    if (checked != null &&
        checked.link == hash &&
        DateTime.now().difference(checked.at) < xtreamRecheckAfter) {
      return false;
    }
    final blocker = xtreamSwitchBlocker(profile);
    if (blocker != null) {
      if (getPhp) {
        debugPrint('XtreamSwitch: playlist ${_shortId(profile.id)} stays an '
            'M3U: $blocker');
      }
      return false;
    }
    final xtream = await XtreamSwitch.profileFor(profile,
        timeout: const Duration(seconds: 15), plainOnly: true);
    if (xtream == null) {
      await _storage.setXtreamSwitchChecked(profile.id, hash);
      return false;
    }
    debugPrint('XtreamSwitch: playlist ${_shortId(profile.id)} now reads '
        'through its Xtream login');
    await switchPlaylistType(xtream);
    return true;
  }

  static String _shortId(String id) =>
      id.length > 4 ? '..${id.substring(id.length - 4)}' : id;

  Future<bool> _startThroughXtream(PlaylistSession session) async {
    if (!await _switchToXtream(session)) return false;
    await _sessionFor(session.profile.id)?.restoreOrLoad();
    return true;
  }

  Future<void> updatePlaylist(PlaylistProfile profile) async {
    final updated = _storage
        .getPlaylists()
        .map((p) => p.id == profile.id ? profile : p)
        .toList();
    await _storage.setPlaylists(updated);
    final session = _sessionFor(profile.id);
    if (session != null) session.profile = profile;
    notifyListeners();
  }

  Future<void> setCategoryPriority(
      String tabCategory, List<String> orderedPlaylistIds) async {
    final all = _storage.getPlaylists();
    final updated = all.map((p) {
      final index = orderedPlaylistIds.indexOf(p.id);
      if (index == -1) return p;
      return switch (tabCategory) {
        'tv' => p.copyWith(liveSortOrder: index),
        'vod' => p.copyWith(vodSortOrder: index),
        'series' => p.copyWith(seriesSortOrder: index),
        _ => p,
      };
    }).toList();
    await _storage.setPlaylists(updated);
    for (final profile in updated) {
      final session = _sessionFor(profile.id);
      if (session != null) session.profile = profile;
    }
    notifyListeners();
  }

  Future<void> removePlaylist(String playlistId) async {
    final removed =
        _storage.getPlaylists().where((p) => p.id == playlistId).firstOrNull;
    if (removed != null) {
      await LocalPlaylistFiles().delete(removed.m3uUrl);
    }
    final updated =
        _storage.getPlaylists().where((p) => p.id != playlistId).toList();
    await _storage.setPlaylists(updated);
    await _sessionFor(playlistId)?.deleteM3uFiles();
    _sessions.removeWhere((s) => s.profile.id == playlistId);
    for (final v in _viewerIds()) {
      final off = _storage.getPlaylistsOff(viewerId: v);
      if (off.remove(playlistId)) {
        await _storage.setPlaylistsOff(off, viewerId: v);
      }
    }
    _viewerOff = _storage.getPlaylistsOff();
    await _catalogDb.clearForPlaylist(playlistId);
    if (_foregroundSession?.profile.id == playlistId) _foregroundSession = null;
    notifyListeners();
  }

  Future<void> setPlaylistEnabled(String playlistId, bool enabled) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    session.profile = session.profile.copyWith(enabled: enabled);
    await updatePlaylist(session.profile);
    if (enabled && session.channels.isEmpty && session.liveChannels.isEmpty) {
      await session.restoreOrLoad();
    }
    notifyListeners();
  }

  Future<void> addBackupServer(String playlistId, String server) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    final normalized = server.trim();
    if (normalized.isEmpty) return;
    final profile = session.profile;
    if (normalized == profile.xtreamServer ||
        profile.backupServers.contains(normalized)) {
      return;
    }
    profile.backupServers = [...profile.backupServers, normalized];
    await updatePlaylist(profile);
  }

  Future<void> rememberWorkingServer(String playlistId, String server) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    if (session.profile.lastWorkingServer == server) return;
    session.profile.lastWorkingServer = server;
    await updatePlaylist(session.profile);
  }

  Future<void> removeBackupServer(String playlistId, String server) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    final profile = session.profile;
    profile.backupServers =
        profile.backupServers.where((s) => s != server).toList();

    if (profile.lastWorkingServer == server) profile.lastWorkingServer = null;
    await updatePlaylist(profile);
  }

  Future<void> connectPlaylist(String playlistId) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    _foregroundSession = session;
    if (session.isXtream) {
      await session.connectOnly();
    } else {
      await loadPlaylist(playlistId);
    }
    notifyListeners();
  }

  Future<void> pullThreeCatalogs(String playlistId) async {
    final session = _sessionFor(playlistId);
    if (session == null || !session.isXtream) return;
    _foregroundSession = session;
    session.catalogLanes = true;
    session.loadingPhase = tr('Account validated');
    notifyListeners();
    final liveFromCloud = CloudCatalog.instance.isConfigured
        ? CloudCatalog.instance.syncLive([session])
        : null;
    await session.pullThreeCatalogs(liveFromCloud: liveFromCloud);
    _invalidateFavoriteCatalog(clear: true);
    await ensureFavoriteCatalogLoaded();
    notifyListeners();
  }

  Future<void> loadPlaylist(String playlistId) async {
    final session = _sessionFor(playlistId);
    if (session == null) return;
    _foregroundSession = session;
    if (session.isXtream) {
      await session.loadFromXtream();
    } else {
      final url = session.profile.m3uUrl;
      if (url == null || url.isEmpty) {

      } else if (await _switchToXtream(session)) {

        return loadPlaylist(playlistId);
      } else {
        await session.loadFromUrl(url);
      }
    }
    _invalidateFavoriteCatalog(clear: true);
    await ensureFavoriteCatalogLoaded();
    notifyListeners();
  }

  List<Channel> get channels => _enabledSessionsSortedFor('tv')
      .expand((s) => s.isXtream ? s.liveChannels : s.channels)
      .toList();

  List<Channel> get allCachedVod =>
      _enabledSessionsSortedFor('vod').expand((s) => s.allCachedVod).toList();
  List<XtreamSeries> get allCachedSeries => _enabledSessionsSortedFor('series')
      .expand((s) => s.allCachedSeries)
      .toList();

  List<M3uGroup> get tvGroups =>
      _enabledSessionsSortedFor('tv').expand((s) => s.tvGroups).toList();
  List<M3uGroup> get vodGroups =>
      _enabledSessionsSortedFor('vod').expand((s) => s.vodGroups).toList();
  List<M3uGroup> get seriesGroups => _enabledSessionsSortedFor('series')
      .expand((s) => s.seriesGroups)
      .toList();

  int? vodCategoryTotalCount(String playlistId, String categoryName) =>
      _sessionFor(playlistId)?.vodCategoryTotalCountFor(categoryName);
  int? seriesCategoryTotalCount(String playlistId, String categoryName) =>
      _sessionFor(playlistId)?.seriesCategoryTotalCountFor(categoryName);

  Future<List<Channel>> _whatsNewVodCandidates(int poolSize) async {
    final rows = await _catalogDb.getRecentlyAddedVod(_enabledXtreamPlaylistIds,
        limit: poolSize);

    final loaded = {for (final c in allCachedVod) c.id: c};
    final canonical = rows.map((c) => loaded[c.id] ?? c).toList();

    final listed = <String, Set<String>?>{};
    final visible = canonical.where((c) =>
        !_isHiddenForActiveViewer(c.playlistId, c.group) &&
        ((listed[c.playlistId] ??= listedVodCategories(c.playlistId))
                ?.contains(c.group) ??
            true));
    return _thisYearOnly(visible, (c) => c.name)
        .where((c) => _notKnownStale(c.releaseDate))
        .toList();
  }

  Future<List<Channel>> _curatedWhatsNewVod(int limit) async {
    final ids = _storage.getWhatsNewVodIds();
    if (ids.isEmpty) return const [];
    final rows = await _catalogDb.getVodByIds(ids);
    final loaded = {for (final c in allCachedVod) c.id: c};
    final byId = {for (final c in rows) c.id: loaded[c.id] ?? c};
    final picked = <Channel>[];

    for (final id in ids) {
      final c = byId[id];

      if (c != null &&
          isPlaylistEnabled(c.playlistId) &&
          !_isHiddenForActiveViewer(c.playlistId, c.group) &&
          (listedVodCategories(c.playlistId)?.contains(c.group) ?? true)) {
        picked.add(c);
      }
      if (picked.length >= limit) break;
    }
    return picked;
  }

  final Set<String> _staleWhatsNewTried = {};

  void _refreshStaleWhatsNew(List<String> savedIds) {
    if (savedIds.isEmpty) return;
    final built = _whatsNewBuiltFor();
    if (_storage.getWhatsNewBuiltFor() == built ||
        !_staleWhatsNewTried.add('${_storage.getActiveViewerId()}|$built')) {
      return;
    }
    unawaited(refreshWhatsNewTmdbIfDue(force: true));
  }

  String _whatsNewBuiltFor() {
    final now = DateTime.now();
    final playlists = _enabledXtreamPlaylistIds..sort();
    return '${now.year}-${now.month}-${now.day}|${playlists.join(',')}';
  }

  Future<List<Channel>> whatsNewVod({int limit = 5}) async {
    if (_storage.getTmdbApiKey()?.isNotEmpty ?? false) {
      final curated = await _curatedWhatsNewVod(limit);
      if (curated.isNotEmpty) return curated;
      _refreshStaleWhatsNew(_storage.getWhatsNewVodIds());
    }

    final candidates = await _whatsNewVodCandidates(limit * 40);
    final picked = _preferEnriched(candidates, limit,
        hasArt: (c) =>
            (c.backdropUrl?.isNotEmpty ?? false) ||
            (c.posterUrl?.isNotEmpty ?? false));
    if (_storage.getTmdbApiKey()?.isNotEmpty ?? false) {
      picked
          .sort((a, b) => _compareNullableDates(a.releaseDate, b.releaseDate));
    }
    return picked;
  }

  Future<List<XtreamSeries>> _whatsNewSeriesCandidates(int poolSize) async {
    final rows = await _catalogDb
        .getRecentlyAddedSeries(_enabledXtreamPlaylistIds, limit: poolSize);

    final loaded = {for (final s in allCachedSeries) s.id: s};
    final canonical = rows.map((s) => loaded[s.id] ?? s).toList();
    final listed = <String, Set<String>?>{};
    final visible = canonical.where((s) =>
        !_isHiddenForActiveViewer(s.playlistId, s.categoryId) &&
        !GoneSeries.has(s.id) &&
        ((listed[s.playlistId] ??= listedSeriesCategories(s.playlistId))
                ?.contains(s.categoryId) ??
            true));
    return _thisYearOnly(visible, (s) => s.name)
        .where((s) => _notKnownStale(s.releaseDate))
        .toList();
  }

  Future<List<XtreamSeries>> _curatedWhatsNewSeries(int limit) async {
    final ids = _storage.getWhatsNewSeriesIds();
    if (ids.isEmpty) return const [];
    final rows = await _catalogDb.getSeriesByIds(ids);
    final loaded = {for (final s in allCachedSeries) s.id: s};
    final byId = {for (final s in rows) s.id: loaded[s.id] ?? s};
    final picked = <XtreamSeries>[];
    for (final id in ids) {
      final s = byId[id];
      if (s != null &&
          isPlaylistEnabled(s.playlistId) &&
          !_isHiddenForActiveViewer(s.playlistId, s.categoryId) &&
          (listedSeriesCategories(s.playlistId)?.contains(s.categoryId) ??
              true)) {
        picked.add(s);
      }
      if (picked.length >= limit) break;
    }
    return picked;
  }

  Future<List<XtreamSeries>> whatsNewSeries({int limit = 5}) async {
    if (_storage.getTmdbApiKey()?.isNotEmpty ?? false) {
      final curated = await _curatedWhatsNewSeries(limit);
      if (curated.isNotEmpty) return curated;
      _refreshStaleWhatsNew(_storage.getWhatsNewSeriesIds());
    }
    final candidates = await _whatsNewSeriesCandidates(limit * 40);
    final picked = _preferEnriched(candidates, limit,
        hasArt: (s) =>
            (s.backdropUrl?.isNotEmpty ?? false) ||
            (s.posterUrl?.isNotEmpty ?? false));
    if (_storage.getTmdbApiKey()?.isNotEmpty ?? false) {
      picked
          .sort((a, b) => _compareNullableDates(a.releaseDate, b.releaseDate));
    }
    return picked;
  }

  static bool _notKnownStale(DateTime? releaseDate) {
    if (releaseDate == null) return true;
    return DateTime.now().difference(releaseDate).inDays <= 450;
  }

  static List<T> _preferEnriched<T>(List<T> candidates, int limit,
      {required bool Function(T) hasArt}) {
    final enriched = candidates.where(hasArt).toList();
    final unenriched = candidates.where((c) => !hasArt(c)).toList();
    return [...enriched, ...unenriched].take(limit).toList();
  }

  static int _compareNullableDates(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  static const _curatedPoolSize = 10;

  @visibleForTesting
  http.Client? tmdbClient;

  final Map<String, Future<void>> _whatsNewRunning = {};

  Future<void> refreshWhatsNewTmdbIfDue({bool force = false}) async {
    final key = _storage.getTmdbApiKey();
    if (key == null || key.isEmpty) return;
    if (!force) {
      final last = _storage.getWhatsNewTmdbLastRefreshed();
      if (last != null &&
          DateTime.now().difference(last) < const Duration(days: 7)) {
        return;
      }
    }
    final viewer = _storage.getActiveViewerId();
    return _whatsNewRunning[viewer] ??=
        _rebuildWhatsNew(viewer, key).whenComplete(() {
      _whatsNewRunning.remove(viewer);
    });
  }

  Future<void> _rebuildWhatsNew(String viewer, String key) async {
    if (_enabledXtreamPlaylistIds.isEmpty) return;
    final built = _whatsNewBuiltFor();
    final service =
        TmdbEnrichmentService(_storage, _catalogDb, client: tmdbClient);
    final oldVod = _storage.getOwnWhatsNewVodIds();
    final oldSeries = _storage.getOwnWhatsNewSeriesIds();
    final trendingVod = <String, TmdbTrendingItem>{};
    final trendingSeries = <String, TmdbTrendingItem>{};
    final vodIds = await _matchTrendingVod(
        service, key, viewer, _curatedPoolSize, trendingVod);
    final seriesIds = await _matchTrendingSeries(
        service, key, viewer, _curatedPoolSize, trendingSeries);

    if (trendingVod.isEmpty && trendingSeries.isEmpty) return;

    if (_storage.getActiveViewerId() != viewer) return;
    final undone = await _undoWrongStamps(service, key,
        movies: oldVod.where((id) => !vodIds.contains(id)).toList(),
        shows: oldSeries.where((id) => !seriesIds.contains(id)).toList(),
        trendingMovies: trendingVod,
        trendingShows: trendingSeries);
    debugPrint('WhatsNew: ${vodIds.length} movie(s), ${seriesIds.length} '
        'show(s) matched; $undone wrong earlier match(es) undone');
    await _storage.setWhatsNewVodIds(vodIds, viewerId: viewer);
    await _storage.setWhatsNewSeriesIds(seriesIds, viewerId: viewer);
    await _storage.setWhatsNewTmdbLastRefreshed(DateTime.now(),
        viewerId: viewer);
    await _storage.setWhatsNewBuiltFor(built, viewerId: viewer);
    notifyListeners();
  }

  Future<int> _undoWrongStamps(TmdbEnrichmentService service, String apiKey,
      {required List<String> movies,
      required List<String> shows,
      required Map<String, TmdbTrendingItem> trendingMovies,
      required Map<String, TmdbTrendingItem> trendingShows}) async {
    Future<bool> wrong(String name, String? tmdbId, bool isMovie,
        Map<String, TmdbTrendingItem> trending) async {
      if (tmdbId == null || tmdbId.isEmpty) return false;
      final t = trending[tmdbId];
      final tmdb = t != null
          ? (
              title: t.title,
              originalTitle: t.originalTitle,
              year: t.releaseDate?.year
            )
          : await service.fetchTitle(tmdbId, apiKey, isMovie: isMovie);
      if (tmdb == null) return false;

      return !TmdbEnrichmentService.sameTitle(
          tmdbId: tmdbId,
          tmdbTitle: tmdb.title,
          originalTitle: tmdb.originalTitle,
          tmdbYear: tmdb.year,
          name: name);
    }

    var undone = 0;
    if (movies.isNotEmpty) {
      final loaded = {for (final c in allCachedVod) c.id: c};
      for (final row in await _catalogDb.getVodByIds(movies)) {
        if (!await wrong(row.name, row.tmdbId, true, trendingMovies)) continue;
        await _catalogDb.clearVodTmdb(row.id);
        final c = loaded[row.id];
        if (c != null) {
          c.tmdbId = null;
          c.releaseDate = null;
          c.posterUrl = null;
          c.backdropUrl = null;
        }
        undone++;
      }
    }
    if (shows.isNotEmpty) {
      final loaded = {for (final s in allCachedSeries) s.id: s};
      for (final row in await _catalogDb.getSeriesByIds(shows)) {
        if (!await wrong(row.name, row.tmdbId, false, trendingShows)) continue;
        await _catalogDb.clearSeriesTmdb(row.id);
        final s = loaded[row.id];
        if (s != null) {
          s.tmdbId = null;
          s.releaseDate = null;
          s.posterUrl = null;
          s.backdropUrl = null;
        }
        undone++;
      }
    }
    return undone;
  }

  Future<List<String>> _matchTrendingVod(
      TmdbEnrichmentService service,
      String apiKey,
      String viewer,
      int target,
      Map<String, TmdbTrendingItem> seen) async {
    final matched = <String>[];
    final loaded = {for (final c in allCachedVod) c.id: c};
    for (var page = 1; page <= 3 && matched.length < target; page++) {
      final trending = await service.fetchTrendingMovies(apiKey, page: page);
      if (trending.isEmpty) break;
      final items = [
        for (final item in trending)
          if (!seen.containsKey(item.tmdbId)) item
      ];
      for (final item in trending) {
        seen[item.tmdbId] = item;
      }
      final terms = _trendingTerms(service, items);
      final rows =
          await _catalogDb.vodTitleCandidates(terms, _enabledXtreamPlaylistIds);
      final listed = <String, Set<String>?>{
        for (final id in _enabledXtreamPlaylistIds) id: listedVodCategories(id),
      };
      if (_storage.getActiveViewerId() != viewer) break;
      final picks = await matchTrending(
          items: items,
          terms: terms,
          rows: rows,
          claimed: matched.toSet(),

          hidden: (r) =>
              _isHiddenForActiveViewer(r.playlistId, r.group) ||
              !(listed[r.playlistId]?.contains(r.group) ?? true));
      for (final (:item, :row) in picks.take(target - matched.length)) {
        matched.add(row.id);

        final canonical = loaded[row.id];
        canonical?.tmdbId = item.tmdbId;
        unawaited(_catalogDb.setVodTmdbId(row.id, item.tmdbId));
        if (item.releaseDate != null) {
          canonical?.releaseDate = item.releaseDate;
          unawaited(_catalogDb.setVodReleaseDate(row.id, item.releaseDate!));
        }
        if (item.posterUrl != null) {
          canonical?.posterUrl = item.posterUrl;
          unawaited(_catalogDb.setVodPosterUrl(row.id, item.posterUrl!));
        }
        if (item.backdropUrl != null) {
          canonical?.backdropUrl = item.backdropUrl;
          unawaited(_catalogDb.setVodBackdropUrl(row.id, item.backdropUrl!));
        }
      }
    }
    return matched;
  }

  Future<List<String>> _matchTrendingSeries(
      TmdbEnrichmentService service,
      String apiKey,
      String viewer,
      int target,
      Map<String, TmdbTrendingItem> seen) async {
    final matched = <String>[];
    final loaded = {for (final s in allCachedSeries) s.id: s};
    for (var page = 1; page <= 3 && matched.length < target; page++) {
      final trending = await service.fetchTrendingSeries(apiKey, page: page);
      if (trending.isEmpty) break;
      final items = [
        for (final item in trending)
          if (!seen.containsKey(item.tmdbId)) item
      ];
      for (final item in trending) {
        seen[item.tmdbId] = item;
      }
      final terms = _trendingTerms(service, items);
      final rows = await _catalogDb.seriesTitleCandidates(
          terms, _enabledXtreamPlaylistIds);
      final listed = <String, Set<String>?>{
        for (final id in _enabledXtreamPlaylistIds)
          id: listedSeriesCategories(id),
      };
      if (_storage.getActiveViewerId() != viewer) break;
      final picks = await matchTrending(
          items: items,
          terms: terms,
          rows: rows,
          claimed: matched.toSet(),

          hidden: (r) =>
              _isHiddenForActiveViewer(r.playlistId, r.group) ||
              !(listed[r.playlistId]?.contains(r.group) ?? true));
      for (final (:item, :row) in picks.take(target - matched.length)) {
        matched.add(row.id);
        final canonical = loaded[row.id];
        canonical?.tmdbId = item.tmdbId;
        unawaited(_catalogDb.setSeriesTmdbId(row.id, item.tmdbId));
        if (item.releaseDate != null) {
          canonical?.releaseDate = item.releaseDate;
          unawaited(_catalogDb.setSeriesReleaseDate(row.id, item.releaseDate!));
        }
        if (item.posterUrl != null) {
          canonical?.posterUrl = item.posterUrl;
          unawaited(_catalogDb.setSeriesPosterUrl(row.id, item.posterUrl!));
        }
        if (item.backdropUrl != null) {
          canonical?.backdropUrl = item.backdropUrl;
          unawaited(_catalogDb.setSeriesBackdropUrl(row.id, item.backdropUrl!));
        }
      }
    }
    return matched;
  }

  static List<List<String>> _trendingTerms(
          TmdbEnrichmentService service, List<TmdbTrendingItem> items) =>
      [
        for (final item in items)
          TitleSearch(service.cleanTitleForMatching(item.title)).terms
      ];

  static final RegExp _titleYear = RegExp(r'(?:19|20)\d{2}');
  static Iterable<T> _thisYearOnly<T>(
      Iterable<T> rows, String Function(T) nameOf) {
    final currentYear = DateTime.now().year;
    return rows.where((row) {
      final matches = _titleYear.allMatches(nameOf(row));
      if (matches.isEmpty) return true;

      final year = int.parse(matches.last.group(0)!);
      return year >= currentYear;
    });
  }

  List<String> get _enabledXtreamPlaylistIds => _enabledSessionsSorted
      .where((s) => s.isXtream)
      .map((s) => s.profile.id)
      .toList();

  Map<String, int>? summaryFor(String playlistId) =>
      _sessionFor(playlistId)?.lastLoadSummary;
  DateTime? lastLoadedFor(String playlistId) =>
      _sessionFor(playlistId)?.lastLoaded;

  String playlistNameFor(String playlistId) =>
      _sessionFor(playlistId)?.profile.name ?? '';

  bool isGroupFavorited(String playlistId, String title) =>
      _sessionFor(playlistId)?.isGroupFavorited(title) ?? false;

  Set<String> hiddenGroupsFor(String playlistId) =>
      _sessionFor(playlistId)?.hiddenGroups ?? {};

  Set<String> savedHiddenGroupsFor(String playlistId) =>
      _sessionFor(playlistId)?.savedHiddenGroups ?? {};

  bool hasGroupLock(String playlistId, String title) =>
      _sessionFor(playlistId)?.hasGroupLock(title) ?? false;

  bool isGroupLockedNow(String playlistId, String title) =>
      _sessionFor(playlistId)?.isGroupLockedNow(title) ?? false;

  bool isGroupTitleLockedNow(String title) =>
      _sessions.any((s) => _shown(s) && s.isGroupLockedNow(title));

  bool listsLockedGroup(M3uGroup g) {
    if (!g.isHidden) return false;
    final s = _sessionFor(g.playlistId);
    return s != null &&
        s.isGroupLockedNow(g.title) &&
        !s.savedHiddenGroups.contains(g.title);
  }

  bool get hasGroupsLockedNow =>
      _sessions.any((s) => s.lockedNow.isNotEmpty && _shown(s));

  bool isChannelLocked(Channel c) =>
      _sessionFor(c.playlistId)?.isChannelLockedNow(c) ?? false;

  bool isChannelUnderLock(Channel c) =>
      _sessionFor(c.playlistId)?.isChannelUnderLock(c) ?? false;

  Future<void> setGroupLocked(String playlistId, String title, bool locked,
          {String tab = 'tv'}) =>
      _sessionFor(playlistId)?.setGroupLocked(title, locked, tab: tab) ??
      Future.value();

  void openGroupLock(String playlistId, String title) {
    if (_sessionFor(playlistId)?.openGroupLock(title) ?? false) {
      debugPrint('GroupLock: opened a group of $playlistId');
    }
  }

  bool get hasOpenedGroupLocks => _sessions.any((s) => s.hasOpenedLocks);

  bool closeGroupLocks() {
    var any = false;
    for (final s in _sessions) {
      if (s.closeGroupLocks()) any = true;
    }
    if (any) {
      debugPrint('GroupLock: opened groups locked again');
      notifyListeners();
    }
    return any;
  }

  bool isChannelHidden(Channel channel) =>
      _sessionFor(channel.playlistId)?.hiddenChannels.contains(channel.rawId) ??
      false;

  Future<int> setChannelsHidden(Iterable<Channel> channels, bool hidden) async {
    final byPlaylist = <String, List<String>>{};
    for (final c in channels) {
      (byPlaylist[c.playlistId] ??= []).add(c.rawId);
    }
    var changed = 0;
    for (final e in byPlaylist.entries) {
      changed +=
          await _sessionFor(e.key)?.setChannelsHidden(e.value, hidden) ?? 0;
    }
    if (changed > 0) _recordTouched([for (final c in channels) c.id]);
    return changed;
  }

  Future<void> toggleChannelHidden(Channel channel) async {
    await _sessionFor(channel.playlistId)?.toggleChannelHidden(channel.rawId);
    _recordTouched([channel.id]);
  }

  Future<void> setEpgIdOverride(Channel channel, String? epgId) =>
      _sessionFor(channel.playlistId)?.setEpgIdOverride(channel.rawId, epgId) ??
      Future.value();

  int get autoPairedEpgOverrideCount => _loadedSessionsSorted.fold(
      0, (sum, s) => sum + s.autoPairedEpgOverrides.length);

  Future<int> unpairAutoEpgOverrides() async {
    var count = 0;
    for (final session in _enabledSessionsSorted) {
      for (final rawId in session.autoPairedEpgOverrides.toList()) {
        await session.setEpgIdOverride(rawId, null);
        count++;
      }
    }
    return count;
  }

  ChannelLink? channelLinkFor(Channel channel) =>
      _sessionFor(channel.playlistId)?.channelLinks[channel.rawId];

  Future<void> setChannelLink(Channel channel, ChannelLink? link) async {
    final session = _sessionFor(channel.playlistId);
    if (session == null) return;
    await session.setChannelLink(channel.rawId, link);
    if (link == null) return;
    final targetSession = _sessionFor(link.playlistId);
    if (targetSession != null &&
        !targetSession.channelLinks.containsKey(link.rawId)) {
      await targetSession.setChannelLink(
          link.rawId, (playlistId: channel.playlistId, rawId: channel.rawId));
    }
  }

  int get autoPairedChannelLinkCount => _loadedSessionsSorted.fold(
      0, (sum, s) => sum + s.autoPairedChannelLinks.length);

  Future<int> unpairAutoChannelLinks() async {
    var count = 0;
    for (final session in _enabledSessionsSorted) {
      for (final rawId in session.autoPairedChannelLinks.toList()) {
        await session.setChannelLink(rawId, null);
        count++;
      }
    }
    return count;
  }

  List<Channel> failoverCandidatesFor(Channel channel, {bool? crossPlaylist}) {
    final session = _sessionFor(channel.playlistId);
    if (session == null) return const [];
    final out = <Channel>[];
    void add(Channel? c) {
      if (c == null || c.url.isEmpty || c.url == channel.url) return;
      if (out.any((o) => o.url == c.url)) return;
      out.add(c);
    }

    for (final id in session.edits.fallbacks[channel.rawId] ?? const []) {
      final i = id.indexOf('::');
      if (i <= 0) continue;
      add(resolveChannelLink(
          (playlistId: id.substring(0, i), rawId: id.substring(i + 2))));
    }
    final link = channelLinkFor(channel);
    if (link != null) add(resolveChannelLink(link));
    for (final c in ChannelCopyFallback.copiesOf(
        channel, session.allLiveChannels,
        rank: session.edits.copyRank)) {
      add(c);
    }

    if (crossPlaylist ?? _storage.getCrossPlaylistFallback()) {
      for (final other in _enabledSessionsSortedFor('tv')) {
        if (identical(other, session)) continue;
        for (final c in ChannelCopyFallback.copiesOf(
            channel, other.allLiveChannels,
            rank: other.edits.copyRank)) {
          add(c);
        }
      }
    }
    return out;
  }

  List<(Channel, ProbeResult?)> measuredCopiesOf(Channel channel) {
    final own = _sessionFor(channel.playlistId);
    final out = <(Channel, ProbeResult?)>[];
    final seen = <String>{channel.url};
    for (final s in [
      if (own != null) own,
      for (final o in _enabledSessionsSortedFor('tv'))
        if (!identical(o, own)) o,
    ]) {
      for (final c
          in ChannelCopyFallback.copiesOf(channel, s.allLiveChannels)) {
        if (!seen.add(c.url)) continue;
        final p = s.edits.probes[c.rawId];
        out.add((c, p != null && !p.isStale ? p : null));
      }
    }
    return out;
  }

  Future<void> recordMeasured(Channel channel, ProbeResult r) async {
    final s = _sessionFor(channel.playlistId);
    if (s == null) return;

    final old = s.edits.probes[channel.rawId];
    if (r.ok &&
        old != null &&
        old.ok &&
        old.height == r.height &&
        old.width == r.width &&
        r.at.difference(old.at) < const Duration(days: 1)) {
      return;
    }

    s.edits.probes[channel.rawId] =
        old != null && !old.isStale ? r.fillFrom(old) : r;
    await _storage.setPlaylistEditsJson(s.profile.id, s.edits.encode());
  }

  ProbeResult? measuredOf(Channel channel) {
    final p = _sessionFor(channel.playlistId)?.edits.probes[channel.rawId];
    return p != null && p.ok && p.height != null && !p.isStale ? p : null;
  }

  List<Channel> liveSourcesFor(Channel channel) {
    final own = resolveChannelLink(
            (playlistId: channel.playlistId, rawId: channel.rawId)) ??
        channel;
    final out = <Channel>[own];
    for (final c in failoverCandidatesFor(own, crossPlaylist: true)) {
      if (c.url.isNotEmpty && !out.any((o) => o.url == c.url)) out.add(c);
    }
    return out;
  }

  bool isEditorFallback(Channel channel, Channel source) =>
      _sessionFor(channel.playlistId)
          ?.edits
          .fallbacks[channel.rawId]
          ?.contains('${source.playlistId}::${source.rawId}') ??
      false;

  Future<bool> addLiveFallback(Channel channel, Channel fallback) async {
    if (activeViewerRestricted) return false;
    final session = _sessionFor(channel.playlistId);
    if (session == null || fallback.id == channel.id) return false;
    final next = PlaylistEdits.fromJson(session.edits.toJson());
    final list = [...?next.fallbacks[channel.rawId]];
    if (list.contains(fallback.id) || list.length >= 10) return false;
    next.fallbacks[channel.rawId] = [...list, fallback.id];
    await session.saveEdits(next);
    return true;
  }

  bool _merging = false;

  void recomputeMerge() {
    if (_merging) return;
    _merging = true;
    try {
      final on = _storage.getMergePlaylists();
      final seen = <String>{};
      for (final s in _sessions) {
        s.mergeHidden = {};
        s.mergeHiddenGroups = {};
      }
      if (!on) return;
      for (final s in _enabledSessionsSortedFor('tv')) {
        final hidden = <String>{};
        final own = <String>{};
        final groups = <String>{};
        final shown = <String>{};
        for (final c in s.allLiveChannels) {
          if (s.isOwnHidden(c.rawId)) continue;
          final g = s.liveGroupOf(c);
          if (s.hiddenGroups.contains(g)) continue;
          groups.add(g);
          final k = channelCopyKey(c.name);
          if (k.isNotEmpty && seen.contains(k)) {
            hidden.add(c.rawId);
            continue;
          }
          if (k.isNotEmpty) own.add(k);
          shown.add(g);
        }
        seen.addAll(own);
        s.mergeHidden = hidden;
        s.mergeHiddenGroups = groups.difference(shown);
      }
    } finally {
      _merging = false;
    }
  }

  List<Channel> recentLiveChannels({int days = 14, int limit = 300}) =>
      List.of(_visibleCache['recent/$days/$limit'] ??=
          _recentLiveChannels(days, limit));

  List<Channel> _recentLiveChannels(int days, int limit) {
    final since = DateTime.now().subtract(Duration(days: days));
    final found = <(Channel, DateTime)>[];
    for (final s in _enabledSessionsSortedFor('tv')) {
      for (final c in s.allLiveChannels) {
        final at = s.addedAtOf(c);
        if (at == null || at.isBefore(since)) continue;
        if (s.isLiveHidden(c.rawId) ||
            s.hiddenGroups.contains(s.liveGroupOf(c))) {
          continue;
        }
        found.add((c, at));
      }
    }
    found.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final f in found.take(limit)) f.$1];
  }

  PlaylistSession? editorSession(String playlistId) => _sessionFor(playlistId);

  ConnectionAccount? connectionAccountOf(String playlistId) {
    final session = _sessionFor(playlistId);
    if (session == null) return null;
    final p = session.profile;
    if (!p.isXtream) {
      return ConnectionAccount(key: 'playlist:${p.id}', name: p.name);
    }
    final host = Uri.tryParse(p.xtreamServer ?? '')?.host.toLowerCase() ?? '';
    final api = session.xtreamApi;
    return ConnectionAccount(
      key: '$host|${p.xtreamUsername ?? ''}',
      name: p.name,
      max: p.maxConnections,
      unlimited: p.unlimitedConnections,
      status: api?.connectionStatus,
    );
  }

  Channel? resolveChannelLink(ChannelLink link) {
    final session = _sessionFor(link.playlistId);
    if (session == null) return null;
    final all = session.isXtream ? session.liveChannels : session.channels;
    for (final c in all) {
      if (c.rawId == link.rawId) return c;
    }
    return null;
  }

  Map<String, List<Channel>> _channelsByKey(Iterable<Channel> source) {
    final map = <String, List<Channel>>{};
    for (final c in source) {
      final key = canonicalChannelKey(c.sourceName);
      if (key.isEmpty) continue;
      (map[key] ??= []).add(c);
    }
    return map;
  }

  Future<Set<String>> autoPairChannelLinks() async {
    final sessions = _loadedSessionsSorted;

    final visibleBySession = <PlaylistSession, List<Channel>>{
      for (final s in sessions)
        s: visibleChannels(playlistId: s.profile.id, category: 'tv'),
    };
    final byKeyPerSession = <PlaylistSession, Map<String, List<Channel>>>{
      for (final s in sessions) s: _channelsByKey(visibleBySession[s]!),
    };

    final paired = <String>{};
    for (final session in sessions) {

      final newLinks = <String, ChannelLink>{};
      for (final source in visibleBySession[session]!) {
        if (session.channelLinks.containsKey(source.rawId)) continue;
        final key = canonicalChannelKey(source.sourceName);
        if (key.isEmpty) continue;
        Channel? found;
        var ambiguous = false;
        for (final other in sessions) {
          if (identical(other, session)) continue;
          final candidates = byKeyPerSession[other]?[key];
          if (candidates == null || candidates.isEmpty) continue;
          if (found != null || candidates.length > 1) {
            ambiguous = true;
            break;
          }
          found = candidates.first;
        }
        if (found != null && !ambiguous) {
          newLinks[source.rawId] =
              (playlistId: found.playlistId, rawId: found.rawId);
          paired.add(source.id);
        }
      }
      await session.setChannelLinksBulk(newLinks);
    }
    return paired;
  }

  Future<Set<String>> autoPairEpgIds(EpgService epg) async {
    final byKey = <String, List<String>>{};
    for (final entry in epg.channelCatalog.entries) {
      final key = canonicalChannelKey(entry.value);
      if (key.isEmpty) continue;
      (byKey[key] ??= []).add(entry.key);
    }

    final paired = <String>{};
    for (final session in _loadedSessionsSorted) {

      final newOverrides = <String, String>{};
      for (final channel
          in visibleChannels(playlistId: session.profile.id, category: 'tv')) {
        if (channel.epgIdOverride != null) continue;
        if (epg.hasPrograms(channel.epgId)) continue;
        final key = canonicalChannelKey(channel.sourceName);
        if (key.isEmpty) continue;
        final candidates = byKey[key];
        if (candidates == null || candidates.length != 1) continue;
        newOverrides[channel.rawId] = candidates.first;
        paired.add(channel.id);
      }
      await session.setEpgIdOverridesBulk(newOverrides);
    }
    return paired;
  }

  List<Channel> hiddenChannelsFor(String playlistId) {
    final session = _sessionFor(playlistId);
    if (session == null) return const [];
    final rawIds = session.hiddenChannels;
    if (rawIds.isEmpty) return const [];
    final all = session.isXtream ? session.liveChannels : session.channels;
    return all.where((c) => rawIds.contains(c.rawId)).toList();
  }

  Set<String> favoritedGroupsFor(String playlistId) =>
      _sessionFor(playlistId)?.favoritedGroups ?? {};

  Set<String> get allFavoritedGroupTitles =>
      _enabledSessionsSorted.expand((s) => s.favoritedGroups).toSet();

  void applyCatalogSort(String tabCategory) {
    for (final s in _sessions) {
      s.dropLoadedCategories(tabCategory);
    }
    notifyListeners();
  }

  Future<void> ensureCategoryLoaded(
          String playlistId, String categoryName, String tabCategory) =>
      _sessionFor(playlistId)
          ?.ensureCategoryLoaded(categoryName, tabCategory) ??
      Future.value();

  Future<void> ensureCategoriesLoaded(
          String playlistId, Iterable<String> categoryNames, String tabCategory,
          {bool gentle = false}) =>
      _sessionFor(playlistId)?.ensureCategoriesLoaded(
          categoryNames, tabCategory,
          gentle: gentle) ??
      Future.value();

  final Map<String, List<Channel>> _visibleCache = {};

  List<Channel> visibleChannels(
      {String? playlistId, String? groupTitle, required String category}) {
    final key =
        '$category/${playlistId ?? '*'}/${groupTitle == null ? '*' : '=$groupTitle'}';
    final cached = _visibleCache[key] ??=
        playlistId == null && groupTitle == null

            ? PerfDiagnostics.timedSync('visibleChannels($category)',
                () => _visibleChannels(category: category))
            : PerfDiagnostics.timedPart(
                'visible',
                () => _visibleChannels(
                    playlistId: playlistId,
                    groupTitle: groupTitle,
                    category: category));
    return List.of(cached);
  }

  List<Channel> _visibleChannels(
      {String? playlistId, String? groupTitle, required String category}) {
    if (playlistId != null) {
      final s = _sessionFor(playlistId);
      final own =
          s?.visibleChannels(groupTitle: groupTitle, category: category) ??
              const <Channel>[];
      if (s == null || category != 'tv') return own;
      return groupTitle != null
          ? _withPlaced(own, GroupRef.provider(playlistId, groupTitle))
          : _flatPlaced(s, own);
    }

    final live = groupTitle != null && category == 'tv';
    final all = _enabledSessionsSortedFor(category)
        .expand((s) => live
            ? _withPlaced(
                s.visibleChannels(groupTitle: groupTitle, category: category),
                GroupRef.provider(s.profile.id, groupTitle))
            : groupTitle == null && category == 'tv'
                ? _flatPlaced(s, s.visibleChannels(category: category))
                : s.visibleChannels(groupTitle: groupTitle, category: category))
        .toList();
    return live && isUserGroup(groupTitle)
        ? _myGroups.ordered(
            groupTitle, _withPlaced(all, GroupRef.own(groupTitle)))
        : all;
  }

  List<Channel> catchupLiveChannels() =>
      List.of(_visibleCache['catchup'] ??= _enabledSessionsSortedFor('tv')
          .expand((s) => _flatPlaced(s, s.visibleChannels(category: 'tv'))
              .where((c) => c.hasCatchup))
          .toList());

  List<Channel> hiddenLiveChannels() => _activeViewerRestricted
      ? const []
      : _enabledSessionsSorted.expand((s) => s.hiddenLiveChannels()).toList();

  bool get sportsSearchesHiddenGroups =>
      !_activeViewerRestricted && _storage.getSportsSearchHiddenGroups();

  List<Channel> sportsChannels() {
    if (!sportsSearchesHiddenGroups) return visibleChannels(category: 'tv');
    return List.of(_visibleCache['tv/sports'] ??= () {
      final visible = visibleChannels(category: 'tv');
      final ids = {for (final c in visible) c.id};
      return [
        ...visible,
        for (final s in _enabledSessionsSortedFor('tv'))
          for (final c in s.liveChannelsOfHiddenGroups())
            if (ids.add(c.id)) c,
      ];
    }());
  }

  bool isInHiddenGroup(Channel c) {
    final s = _sessionFor(c.playlistId);
    return s != null && s.hiddenGroups.contains(s.liveGroupOf(c));
  }

  List<Channel> sportsHiddenChannels() => sportsSearchesHiddenGroups
      ? _enabledSessionsSorted
          .expand((s) => s.hiddenLiveChannels(groups: false))
          .toList()
      : hiddenLiveChannels();

  List<XtreamSeries> visibleSeries({String? playlistId, String? categoryName}) {
    if (playlistId != null) {
      return _sessionFor(playlistId)?.visibleSeries(categoryName) ?? const [];
    }
    return _enabledSessionsSorted
        .expand((s) => s.visibleSeries(categoryName))
        .toList();
  }

  Future<List<Channel>> searchVisibleVod(String query, List<String> playlistIds,
      {int limit = 200}) async {
    final listed = <String, Set<String>?>{
      for (final id in playlistIds) id: listedVodCategories(id),
    };
    final filtered =
        _activeViewerRestricted || listed.values.any((l) => l != null);
    final wider = filtered ? limit * 3 : limit;
    final rows = await _catalogDb.searchVod(query, playlistIds, limit: wider);
    return rows
        .where((c) =>
            !_isHiddenForActiveViewer(c.playlistId, c.group) &&
            (listed[c.playlistId]?.contains(c.group) ?? true))
        .take(limit)
        .toList();
  }

  ({
    List<String> playlists,
    Map<String, List<String>> hidden,
    Map<String, List<String>>? allowed,
    Map<String, List<String>> locks,
  }) launcherSearchScope() {
    final sessions = _enabledSessionsSorted;
    return (
      playlists: [for (final s in sessions) s.profile.id],

      hidden: _activeViewerRestricted
          ? const {}
          : {
              for (final s in sessions)
                if (s.savedHiddenGroups.isNotEmpty)
                  s.profile.id: s.savedHiddenGroups.toList(),
            },
      allowed: _activeViewerRestricted
          ? {
              for (final s in sessions)
                s.profile.id: [
                  for (final g in _storage.getShownGroups(s.profile.id))
                    if (!isAdultGroupName(g)) g,
                ],
            }
          : null,
      locks: {
        for (final s in sessions)
          if (s.groupLocks.isNotEmpty) s.profile.id: s.groupLocks.toList(),
      },
    );
  }

  Future<Channel?> launcherMovie(String id) async {
    final rows = await _catalogDb.getVodByIds([id]);
    final c = rows.firstOrNull;
    if (c == null ||
        !isPlaylistEnabled(c.playlistId) ||
        _isHiddenForActiveViewer(c.playlistId, c.group) ||
        isChannelUnderLock(c) ||
        isAdultGroupName(c.group)) {
      return null;
    }
    return c;
  }

  Future<XtreamSeries?> launcherShow(String id) async {
    final rows = await _catalogDb.getSeriesByIds([id]);
    final s = rows.firstOrNull;
    if (s == null ||
        !isPlaylistEnabled(s.playlistId) ||
        _isHiddenForActiveViewer(s.playlistId, s.categoryId) ||
        hasGroupLock(s.playlistId, s.categoryId) ||
        isAdultGroupName(s.categoryId)) {
      return null;
    }
    return s;
  }

  Set<String>? listedVodCategories(String playlistId) {
    final session = _sessionFor(playlistId);
    if (session == null || !session.isXtream) return null;
    final names = {for (final c in session.vodCategories) c.name};
    return names.isEmpty ? null : names;
  }

  Set<String>? listedSeriesCategories(String playlistId) {
    final session = _sessionFor(playlistId);
    if (session == null || !session.isXtream) return null;
    final names = {for (final c in session.seriesCategories) c.name};
    return names.isEmpty ? null : names;
  }

  Future<List<XtreamSeries>> searchVisibleSeries(
      String query, List<String> playlistIds,
      {int limit = 200}) async {
    final listed = <String, Set<String>?>{
      for (final id in playlistIds) id: listedSeriesCategories(id),
    };
    final filtered =
        _activeViewerRestricted || listed.values.any((l) => l != null);
    final wider = filtered ? limit * 3 : limit;
    final rows =
        await _catalogDb.searchSeries(query, playlistIds, limit: wider);
    return rows
        .where((s) =>
            !_isHiddenForActiveViewer(s.playlistId, s.categoryId) &&
            !GoneSeries.has(s.id) &&
            (listed[s.playlistId]?.contains(s.categoryId) ?? true))
        .take(limit)
        .toList();
  }

  Future<Channel?> visibleCatalogMovie(String id) async {
    final shown = {for (final p in shownProfiles) p.id};
    for (final c in await _catalogDb.getVodByIds([id])) {
      if (shown.contains(c.playlistId) &&
          !_isHiddenForActiveViewer(c.playlistId, c.group) &&
          !isChannelHidden(c)) {
        return c;
      }
    }
    return null;
  }

  Future<XtreamSeries?> visibleCatalogShow(String id) async {
    final shown = {for (final p in shownProfiles) p.id};
    for (final s in await _catalogDb.getSeriesByIds([id])) {
      if (shown.contains(s.playlistId) &&
          !_isHiddenForActiveViewer(s.playlistId, s.categoryId)) {
        return s;
      }
    }
    return null;
  }

  void openLocksOf(Channel c) {
    if (_sessionFor(c.playlistId)?.openLocksOf(c) ?? false) {
      debugPrint('GroupLock: opened the groups of a channel sent from a phone');
    }
  }

  List<EpgSource> epgSources() => [
        for (final p in profiles)
          if (p.enabled)
            for (final url in p.guideUrls)
              (url: url, knownChannelIds: knownChannelIdsFor(p.id)),
      ];

  Set<String> knownChannelIdsFor(String playlistId) =>
      _shownGuideIds(playlistId) ?? const {};

  Map<String, Set<String>?> guideFilters() {
    final out = <String, Set<String>?>{};
    for (final p in profiles) {
      if (!p.enabled) continue;
      final ids = _shownGuideIds(p.id);
      for (final url in p.guideUrls) {
        if (url.isEmpty) continue;
        if (ids == null) {
          out[url] = null;
        } else if (!out.containsKey(url)) {
          out[url] = {...ids};
        } else {
          out[url]?.addAll(ids);
        }
      }
    }
    return out;
  }

  Future<void> streamGuideListings(
      Future<void> Function(List<XtreamGuideListing> listings) onChunk) async {
    for (final session in _enabledSessionsSorted) {
      if (!session.isXtream) continue;
      final api = session.xtreamApi;
      if (api == null || session.liveChannels.isEmpty) continue;
      final hidden = session.hiddenGroups;
      final favoriteStreams = <String>{
        for (final channel in _favoritesOf(session))
          if (channel.streamId != null && channel.streamId!.isNotEmpty)
            channel.streamId!,
      };
      final first = <String>[];
      final rest = <String>[];
      final seen = <String>{};
      for (final channel in session.liveChannels) {
        final id = channel.streamId;
        if (id == null || id.isEmpty || !seen.add(id)) continue;
        if (hidden.contains(session.liveGroupOf(channel)) ||
            session.isLiveHidden(channel.rawId)) {
          continue;
        }
        (favoriteStreams.contains(id) ? first : rest).add(id);
      }
      if (first.isNotEmpty) {
        await onChunk(await api.shortGuide(first, workers: 20));
      }
      if (rest.isNotEmpty) {
        unawaited(api.shortGuide(rest, workers: 4).then(onChunk));
      }
    }
  }

  List<ShowGuideChannel> showGuideChannels() {
    final out = <ShowGuideChannel>[];
    for (final session in _enabledSessionsSorted) {
      if (!session.isXtream) continue;
      final server = session.xtreamApi?.server ?? '';
      if (server.isEmpty || session.liveChannels.isEmpty) continue;
      final hidden = session.hiddenGroups;
      for (final channel in session.liveChannels) {
        if (hidden.contains(session.liveGroupOf(channel))) continue;
        if (session.isLiveHidden(channel.rawId)) continue;
        final linked = session.epgIdOverrides.containsKey(channel.rawId);
        final automatic =
            session.autoPairedEpgOverrides.contains(channel.rawId);
        if (linked && !automatic) continue;
        out.add((
          server: server,
          playlistId: session.profile.id,
          rawId: channel.rawId,
          epgId: channel.epgId,
          name: channel.name,
        ));
      }
    }
    return out;
  }

  Future<void> applyShowGuideLinks(
      Map<String, Map<String, String>> links) async {
    for (final entry in links.entries) {
      final session = _sessionFor(entry.key);
      if (session == null || entry.value.isEmpty) continue;
      final updates = <String, String>{};
      for (final link in entry.value.entries) {
        final current = session.epgIdOverrides[link.key];
        final automatic = session.autoPairedEpgOverrides.contains(link.key);
        if (current != null && !automatic) continue;
        if (current == link.value) continue;
        updates[link.key] = link.value;
      }
      await session.setEpgIdOverridesBulk(updates);
    }
  }

  Set<String>? _shownGuideIds(String playlistId) {
    final session = _sessionFor(playlistId);
    if (session == null) return null;
    final live = session.isXtream ? session.liveChannels : session.channels;
    if (live.isEmpty) return null;

    return live
        .where((c) =>
            !session.hiddenGroups.contains(session.liveGroupOf(c)) &&
            !session.isLiveHidden(c.rawId))
        .map((c) => c.epgId)
        .toSet();
  }

  String? _catchupKey;
  DateTime? _catchupAt;
  Map<String, int> _catchupDays = const {};

  String _liveListsKey() => [
        for (final s in _sessions)
          if (_shown(s))
            '${s.profile.id}:${identityHashCode(s.isXtream ? s.liveChannels : s.channels)}'
                ':${(s.isXtream ? s.liveChannels : s.channels).length}'
                ':${s.hiddenGroups.length}:${s.hiddenChannels.length}'
                ':${s.editHidden.length}:${s.mergeHidden.length}'
      ].join('|');

  Map<String, int> catchupDaysByEpgId() {
    final key = _liveListsKey();
    final at = _catchupAt;
    if (key == _catchupKey &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 5)) {
      return _catchupDays;
    }
    _catchupDays =
        PerfDiagnostics.timedSync('catchupDays', _computeCatchupDaysByEpgId);
    _catchupKey = key;
    _catchupAt = DateTime.now();
    return _catchupDays;
  }

  Map<String, int> _computeCatchupDaysByEpgId() {
    final out = <String, int>{};
    for (final session in _sessions) {
      if (!_shown(session)) continue;
      for (final c
          in (session.isXtream ? session.liveChannels : session.channels)) {
        if (!c.hasCatchup ||
            session.hiddenGroups.contains(session.liveGroupOf(c)) ||
            session.isLiveHidden(c.rawId)) {
          continue;
        }
        final days = c.catchupDays.clamp(1, AppConstants.catchupEpgMaxDays);
        final id = normalizeEpgId(c.epgId);
        if ((out[id] ?? 0) < days) out[id] = days;
      }
    }
    return out;
  }

  String? _nameEventsKey;
  DateTime? _nameEventsAt;
  Map<String, ChannelNameEvent> _nameEvents = const {};
  Set<String> _idleEventIds = const {};

  Map<String, ChannelNameEvent> channelNameEventsByEpgId() {
    final key = _liveListsKey();
    final at = _nameEventsAt;
    if (key == _nameEventsKey && at != null) {

      if (DateTime.now().difference(at) >= const Duration(minutes: 5)) {
        unawaited(_refreshNameEvents(key));
      }
      return _nameEvents;
    }
    final out = <String, ChannelNameEvent>{};
    final idle = <String>{};
    PerfDiagnostics.timedSync('nameEvents', () {
      final now = DateTime.now();
      for (final session in _sessions) {
        if (!_shown(session)) continue;
        final channels =
            session.isXtream ? session.liveChannels : session.channels;
        for (var i = 0; i < channels.length; i++) {
          _readNameEvent(session, channels[i], now, out, idle);
        }
      }
    });
    _setNameEvents(key, out, idle);
    return _nameEvents;
  }

  bool _nameEventsRefreshing = false;

  Future<void> _refreshNameEvents(String key) async {
    if (_nameEventsRefreshing) return;
    _nameEventsRefreshing = true;
    try {
      final now = DateTime.now();
      final out = <String, ChannelNameEvent>{};
      final idle = <String>{};
      var n = 0;
      for (final session in List.of(_sessions)) {
        if (!_shown(session)) continue;
        final channels =
            session.isXtream ? session.liveChannels : session.channels;
        for (var i = 0; i < channels.length; i++) {
          if (++n % 2000 == 0) {
            await Future<void>.delayed(Duration.zero);
            if (_liveListsKey() != key) return;
          }
          _readNameEvent(session, channels[i], now, out, idle);
        }
      }
      if (_liveListsKey() == key) _setNameEvents(key, out, idle);
    } finally {
      _nameEventsRefreshing = false;
    }
  }

  void _readNameEvent(PlaylistSession session, Channel c, DateTime now,
      Map<String, ChannelNameEvent> out, Set<String> idle) {
    final name = c.name;
    final hasAt = name.contains('@');
    if (!hasAt && !mayBeIdleEventChannelName(name)) return;
    if (!c.isLive ||
        session.hiddenGroups.contains(session.liveGroupOf(c)) ||
        session.isLiveHidden(c.rawId)) {
      return;
    }
    final event = hasAt ? parseChannelNameEvent(name, now: now) : null;
    if (event != null) {
      out.putIfAbsent(normalizeEpgId(c.epgId), () => event);
    } else if (isIdleEventChannelName(name)) {
      idle.add(normalizeEpgId(c.epgId));
    }
  }

  void _setNameEvents(
      String key, Map<String, ChannelNameEvent> events, Set<String> idle) {
    _nameEvents = events;

    if (!setEquals(idle, _idleEventIds)) _idleEventIds = idle;
    _nameEventsKey = key;
    _nameEventsAt = DateTime.now();
  }

  Set<String> idleEventChannelEpgIds() {
    channelNameEventsByEpgId();
    return _idleEventIds;
  }

  Future<void> ensureLiveChannelsLoaded() => Future.wait(
      _loadedSessionsSorted.map((s) => s.ensureLiveChannelsLoaded()));

  bool _isHiddenForActiveViewer(String playlistId, String group) =>
      _sessionFor(playlistId)?.hiddenGroups.contains(group) ?? false;

  bool _isFavoriteGroupVisible(String playlistId, String group) =>
      !_isHiddenForActiveViewer(playlistId, group) &&
      (!_activeViewerRestricted ||
          _storage.getShownGroups(playlistId).contains(group));

  List<Channel> get favoriteChannels => _enabledSessionsSorted
          .expand((s) => s.catalogInDb
              ? [
                  ...(s.isXtream ? s.liveChannels : s.channels),
                  ...s.allCachedVod
                ]
              : s.channels)
          .where((c) {
        if (_isHiddenForActiveViewer(c.playlistId, c.group)) return false;
        final favoritedGroups = _sessionFor(c.playlistId)?.favoritedGroups;
        return c.isFavorite || (favoritedGroups?.contains(c.group) ?? false);
      }).toList();

  List<Channel> get favoriteLiveChannelsWithGroups => List.of(
      _visibleCache['favoritesWithGroups'] ??= _favoriteLiveChannelsWithGroups);

  List<Channel> get _favoriteLiveChannelsWithGroups =>
      PerfDiagnostics.timedPart('favourites',
          () => _enabledSessionsSortedFor('tv').expand(_favoritesOf).toList());

  List<Channel> _favoritesOf(PlaylistSession s) {
    if (!s.isXtream) return _favoritesScanned(s);
    final live = s.liveChannels;
    final starred = [
      for (final c in live)
        if (c.isFavorite &&
            !_isHiddenForActiveViewer(c.playlistId, s.liveGroupOf(c)))
          c,
    ];
    final groups = [
      for (final g in s.favoritedGroups)
        if (!_isHiddenForActiveViewer(s.profile.id, g)) g,
    ];
    final starredIds = {for (final c in starred) c.id};
    final mapped = s.mappedFavoriteChannels;
    final mappedIds = {for (final c in mapped) c.id};
    final inGroups = Set<Channel>.identity()
      ..addAll([for (final g in groups) ...s.liveChannelsInGroup(g)]);
    return [
      ...starred,
      for (final c in mapped)
        if (!starredIds.contains(c.id) &&
            !_isHiddenForActiveViewer(c.playlistId, s.liveGroupOf(c)))
          c,
      for (final c in live)
        if (inGroups.contains(c) &&
            !starredIds.contains(c.id) &&
            !mappedIds.contains(c.id))
          c,
    ];
  }

  List<Channel> _favoritesScanned(PlaylistSession s) {
    final live = s.allLiveChannels;
    final visible = live
        .where((c) => !_isHiddenForActiveViewer(c.playlistId, s.liveGroupOf(c)))
        .toList();
    final starred = visible.where((c) => c.isFavorite).toList();
    final starredIds = {for (final c in starred) c.id};
    final mappedIds = {for (final c in s.mappedFavoriteChannels) c.id};
    return [
      ...starred,
      ...visible.where((c) =>
          !starredIds.contains(c.id) && mappedIds.contains(c.id)),
      ...visible.where((c) =>
          !starredIds.contains(c.id) &&
          !mappedIds.contains(c.id) &&
          s.favoritedGroups.contains(s.liveGroupOf(c))),
    ];
  }

  FavoriteLiveSort get favoriteLiveSort =>
      FavoriteLiveSort.values
          .where((sort) => sort.name == _storage.getFavoriteLiveSort())
          .firstOrNull ??
      FavoriteLiveSort.original;

  Future<void> setFavoriteLiveSort(FavoriteLiveSort value) async {
    await _storage.setFavoriteLiveSort(value.name);
    notifyListeners();
  }

  List<Channel> orderedFavoriteLiveChannels({bool mixPlaylists = false}) {
    var channels = favoriteLiveChannelsWithGroups;
    final sort = favoriteLiveSort;
    if (mixPlaylists && sort != FavoriteLiveSort.original) {
      final indexed = channels.indexed.toList()
        ..sort((a, b) {
          final name =
              a.$2.name.toLowerCase().compareTo(b.$2.name.toLowerCase());
          return name == 0
              ? a.$1.compareTo(b.$1)
              : sort == FavoriteLiveSort.zToA
                  ? -name
                  : name;
        });
      return indexed.map((entry) => entry.$2).toList();
    }
    if (mixPlaylists) {
      final starred = channels.where((c) => c.isFavorite).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      channels = [...starred, ...channels.where((c) => !c.isFavorite)];
    }
    final order = _storage.getFavoriteLiveOrder();
    if (order.isEmpty) return channels;
    final byId = {for (final c in channels) c.id: c};
    return [
      for (final id in order)
        if (byId.containsKey(id)) byId.remove(id)!,
      for (final c in channels)
        if (byId.containsKey(c.id)) c,
    ];
  }

  Future<int?> moveFavoriteLiveChannel(Channel channel, int delta,
      {bool mixPlaylists = false}) async {
    final shown = orderedFavoriteLiveChannels(mixPlaylists: mixPlaylists);
    final viewer = _storage.getActiveViewerId();
    final from = shown.indexWhere((c) => c.id == channel.id);
    if (from < 0) return null;
    final to = (from + delta).clamp(0, shown.length - 1);
    if (from == to) return null;
    var order = _storage.getFavoriteLiveOrder().toSet().toList();
    if (mixPlaylists && favoriteLiveSort != FavoriteLiveSort.original) {

      final visible = shown.map((c) => c.id).toSet();
      var next = 0;
      order = [
        for (final id in order)
          if (visible.contains(id)) shown[next++].id else id
      ];
      order.addAll(shown.skip(next).map((c) => c.id));
    }
    final known = order.toSet();
    order.addAll(shown.map((c) => c.id).where((id) => known.add(id)));
    final a = order.indexOf(channel.id);
    final b = order.indexOf(shown[to].id);
    order[a] = shown[to].id;
    order[b] = channel.id;
    await _storage.setFavoriteLiveOrder(order, viewerId: viewer);
    await _storage.setFavoriteLiveSort(FavoriteLiveSort.original.name,
        viewerId: viewer);
    notifyListeners();
    return to;
  }

  Future<int?> placeFavoriteLiveChannel(Channel channel, int index,
      {bool mixPlaylists = false}) async {
    final shown = orderedFavoriteLiveChannels(mixPlaylists: mixPlaylists);
    final from = shown.indexWhere((c) => c.id == channel.id);
    if (from < 0) return null;
    final to = index.clamp(0, shown.length - 1);
    if (from == to) return to;
    await _saveFavoriteLiveSequence(shown.map((c) => c.id).toList()
      ..removeAt(from)
      ..insert(to, channel.id));
    return to;
  }

  Future<List<Channel>> orderFavoriteLiveChannels(List<String> first,
      {bool mixPlaylists = false}) async {
    final shown = orderedFavoriteLiveChannels(mixPlaylists: mixPlaylists);
    final known = {for (final c in shown) c.id};
    final lead = [
      for (final id in first.toSet())
        if (known.contains(id)) id
    ];
    final leading = lead.toSet();
    await _saveFavoriteLiveSequence([
      ...lead,
      for (final c in shown)
        if (!leading.contains(c.id)) c.id
    ]);
    return orderedFavoriteLiveChannels(mixPlaylists: mixPlaylists);
  }

  Future<void> _saveFavoriteLiveSequence(List<String> ids) async {
    final viewer = _storage.getActiveViewerId();
    final visible = ids.toSet();
    var next = 0;
    final order = [
      for (final id in _storage.getFavoriteLiveOrder().toSet())
        if (visible.contains(id)) ids[next++] else id
    ];
    order.addAll(ids.skip(next));
    await _storage.setFavoriteLiveOrder(order, viewerId: viewer);
    await _storage.setFavoriteLiveSort(FavoriteLiveSort.original.name,
        viewerId: viewer);
    notifyListeners();
  }

  List<Channel> get favoriteLiveChannels =>
      List.of(_visibleCache['favorites'] ??= _enabledSessionsSortedFor('tv')
          .expand((s) => s.allLiveChannels.where((c) => c.isFavorite))
          .where((c) => !_isHiddenForActiveViewer(c.playlistId, c.group))
          .toList());

  Future<void> ensureFavoriteCatalogLoaded() {
    final playlists =
        _enabledSessionsSorted.where((s) => s.catalogInDb).toList();

    final vodIds = _favoriteIds
        .where((id) => playlists.any((s) => id.startsWith(
            s.isXtream ? '${s.profile.id}::xt_vod_' : '${s.profile.id}::')))
        .toList();
    final seriesIds = _favoriteSeriesIds
        .where((id) => playlists.any((s) => id.startsWith('${s.profile.id}::')))
        .toList();
    final key = jsonEncode([
      _storage.getActiveViewerId(),
      playlists.map((s) => s.profile.id).toList(),
      vodIds,
      seriesIds,
    ]);
    if (_favoriteCatalogKey == key && _favoriteCatalogFuture != null) {
      return _favoriteCatalogFuture!;
    }
    _favoriteCatalogKey = key;
    final generation = ++_favoriteCatalogGeneration;
    return _favoriteCatalogFuture =
        _loadFavoriteCatalog(generation, vodIds, seriesIds);
  }

  Future<List<T>> _favoriteRows<T>(
      List<String> ids, Future<List<T>> Function(List<String>) read) async {
    final rows = <T>[];
    for (var offset = 0; offset < ids.length; offset += 400) {
      rows.addAll(
          await read(ids.sublist(offset, (offset + 400).clamp(0, ids.length))));
    }
    return rows;
  }

  Future<void> _loadFavoriteCatalog(
      int generation, List<String> vodIds, List<String> seriesIds) async {
    try {
      final (movies, shows) = await (
        _favoriteRows(vodIds, _catalogDb.getVodByIds),
        _favoriteRows(seriesIds, _catalogDb.getSeriesByIds),
      ).wait;
      if (generation != _favoriteCatalogGeneration) return;
      _favoriteVod
        ..clear()
        ..addEntries(movies.where((c) => _favoriteIds.contains(c.id)).map((c) {
          c.isFavorite = true;
          return MapEntry(c.id, c);
        }));
      _favoriteShows
        ..clear()
        ..addEntries(
            shows.where((s) => _favoriteSeriesIds.contains(s.id)).map((s) {
          s.isFavorite = true;
          return MapEntry(s.id, s);
        }));
      notifyListeners();
    } catch (e) {

      if (generation == _favoriteCatalogGeneration) _favoriteCatalogKey = null;
      debugPrint('Favourite catalog load failed: $e');
    }
  }

  List<Channel> get favoriteMovies =>
      List.of(_visibleCache['favoriteMovies'] ??=
          _enabledSessionsSorted.expand((s) {
        final byId = <String, Channel>{
          if (s.catalogInDb)
            for (final c in _favoriteVod.values)
              if (c.playlistId == s.profile.id) c.id: c,
          for (final c
              in s.catalogInDb ? s.allCachedVod : s.m3uEntriesOf('vod'))
            c.id: c,
        };
        return byId.values.where((c) =>
            _favoriteIds.contains(c.id) &&
            _isFavoriteGroupVisible(c.playlistId, c.group));
      }).toList());

  List<XtreamSeries> get favoriteSeries => _enabledSessionsSorted
      .where((s) => s.catalogInDb)
      .expand((s) => <String, XtreamSeries>{
            for (final item in _favoriteShows.values)
              if (item.playlistId == s.profile.id) item.id: item,
            for (final item in s.allCachedSeries) item.id: item,
          }.values.where((item) =>
              _favoriteSeriesIds.contains(item.id) &&
              _isFavoriteGroupVisible(item.playlistId, item.categoryId)))
      .toList();

  List<Channel> get favoriteShowChannels =>
      List.of(_visibleCache['favoriteShows'] ??= _enabledSessionsSorted
          .where((s) => !s.catalogInDb)
          .expand((s) => s.m3uEntriesOf('series'))
          .where((c) =>
              c.isFavorite && !_isHiddenForActiveViewer(c.playlistId, c.group))
          .toList());

  Future<int> setLiveFavorites(
      Iterable<Channel> channels, bool favorite) async {
    final changed = <Channel>[];
    for (final c in channels) {
      c.isFavorite = favorite;
      if (_favoriteIds.contains(c.id) == favorite) continue;
      favorite ? _favoriteIds.add(c.id) : _favoriteIds.remove(c.id);
      changed.add(c);
    }
    if (changed.isEmpty) return 0;
    if (favorite) _rememberSavedLive(changed);
    final ids = {for (final c in changed) c.id};
    _invalidateFavoriteCatalog();
    for (final session in _sessions) {
      for (final list in [session.channels, session.liveChannels]) {
        for (final copy in list) {
          if (ids.contains(copy.id)) copy.isFavorite = favorite;
        }
      }
    }
    await _storage.setFavorites(_favoriteIds);
    notifyListeners();
    return changed.length;
  }

  Future<void> toggleFavorite(Channel channel) async {
    channel.isFavorite = !_favoriteIds.contains(channel.id);
    if (channel.isFavorite) {
      _favoriteIds.add(channel.id);
      _rememberSavedLive([channel]);
    } else {
      _favoriteIds.remove(channel.id);
    }
    final owner = _sessionFor(channel.playlistId);
    if (channel.isFavorite &&
        (owner?.catalogInDb ?? false) &&
        (channel.rawId.startsWith('xt_vod_') ||

            (!owner!.isXtream &&
                channel.onDemand &&
                channel.seriesId == null))) {
      _favoriteVod[channel.id] = channel;
    } else {
      _favoriteVod.remove(channel.id);
    }
    _invalidateFavoriteCatalog();
    for (final session in _sessions) {
      for (final list in [
        session.channels,
        session.liveChannels,
        ...session.vodByCategoryName.values,
      ]) {
        for (final copy in list) {
          if (copy.id == channel.id) copy.isFavorite = channel.isFavorite;
        }
      }
    }
    await _storage.setFavorites(_favoriteIds);

    if (_storage.getActiveViewerId() == AppConstants.mainViewerId) {
      await _catalogDb.setVodFavorite(channel.id, channel.isFavorite);
    }
    notifyListeners();
  }

  bool isSeriesFavorited(String seriesId) =>
      _favoriteSeriesIds.contains(seriesId);

  bool isChannelFavorited(String channelId) => _favoriteIds.contains(channelId);

  Future<void> toggleSeriesFavorite(XtreamSeries series) async {
    series.isFavorite = !_favoriteSeriesIds.contains(series.id);
    if (series.isFavorite) {
      _favoriteSeriesIds.add(series.id);
    } else {
      _favoriteSeriesIds.remove(series.id);
    }
    if (series.isFavorite) {
      _favoriteShows[series.id] = series;
    } else {
      _favoriteShows.remove(series.id);
    }
    _invalidateFavoriteCatalog();
    for (final session in _sessions) {
      for (final list in session.seriesByCategoryName.values) {
        for (final copy in list) {
          if (copy.id == series.id) copy.isFavorite = series.isFavorite;
        }
      }
    }
    await _storage.setFavoriteSeries(_favoriteSeriesIds);

    if (_storage.getActiveViewerId() == AppConstants.mainViewerId) {
      await _catalogDb.setSeriesFavorite(series.id, series.isFavorite);
    }
    notifyListeners();
  }

  Future<void> clearFavorites(
      String tab, Iterable<({String playlistId, String title})> groups) async {
    final enabled = _enabledSessionsSorted.map((s) => '${s.profile.id}::');
    bool ofEnabled(String id) => enabled.any(id.startsWith);
    final channelIds = <String>{
      ...switch (tab) {
        'Movies' => favoriteMovies,
        'TV Shows' => favoriteShowChannels,
        _ => favoriteLiveChannels,
      }
          .map((c) => c.id),
      if (tab == 'Movies')
        ..._favoriteIds
            .where((id) => ofEnabled(id) && id.contains('::xt_vod_')),
      if (tab == 'TV Shows')
        ..._favoriteIds.where((id) => ofEnabled(id) && id.contains('::xt_ep_')),
    };
    final seriesIds = tab == 'TV Shows'
        ? {
            ...favoriteSeries.map((s) => s.id),
            ..._favoriteSeriesIds.where(ofEnabled),
          }
        : const <String>{};
    _favoriteIds.removeAll(channelIds);
    _favoriteSeriesIds.removeAll(seriesIds);
    _favoriteVod.removeWhere((id, _) => channelIds.contains(id));
    _favoriteShows.removeWhere((id, _) => seriesIds.contains(id));
    _invalidateFavoriteCatalog();
    await _storage.setFavorites(_favoriteIds);
    await _storage.setFavoriteSeries(_favoriteSeriesIds);

    if (_storage.getActiveViewerId() == AppConstants.mainViewerId) {
      for (final id in channelIds) {
        await _catalogDb.setVodFavorite(id, false);
      }
      for (final id in seriesIds) {
        await _catalogDb.setSeriesFavorite(id, false);
      }
    }
    for (final g in groups) {
      await _sessionFor(g.playlistId)?.setGroupFavorited(g.title, false);
    }

    for (final session in _sessions) {
      session.restampFavorites();
    }
    notifyListeners();
  }

  Future<void> toggleGroupHidden(String playlistId, String groupTitle) =>
      _sessionFor(playlistId)?.toggleGroupHidden(groupTitle) ?? Future.value();

  Future<void> setGroupHidden(String playlistId, String groupTitle, bool hidden,
          {bool loadImmediately = true}) =>
      _sessionFor(playlistId)?.setGroupHidden(groupTitle, hidden,
          loadImmediately: loadImmediately) ??
      Future.value();

  Future<void> setGroupsHidden(
          String playlistId, Iterable<String> groupTitles, bool hidden,
          {bool loadImmediately = true}) =>
      _sessionFor(playlistId)?.setGroupsHidden(groupTitles, hidden,
          loadImmediately: loadImmediately) ??
      Future.value();

  Future<void> setGroupFavorited(
      String playlistId, String title, bool favorited) {
    final session = _sessionFor(playlistId);
    if (session == null) return Future.value();
    _favoritesVersion++;
    return session.setGroupFavorited(title, favorited);
  }

  String? groupColorOf(String? playlistId, String title) => playlistId == null
      ? _myGroupColors[title]
      : _sessionFor(playlistId)?.groupColors[title];

  Future<void> setGroupColor(
          String? playlistId, String title, String? colorId) =>
      setGroupColorMany([(playlistId, title)], colorId);

  Future<void> setGroupColorMany(
      Iterable<(String?, String)> groups, String? colorId) async {
    final byPlaylist = <String?, List<String>>{};
    for (final (playlistId, title) in groups) {
      (byPlaylist[playlistId] ??= []).add(title);
    }
    for (final MapEntry(key: playlistId, value: titles) in byPlaylist.entries) {
      if (playlistId != null) {
        await _sessionFor(playlistId)?.setGroupColorMany(titles, colorId);
        continue;
      }
      final next = {..._myGroupColors};
      for (final title in titles) {
        if (colorId == null) {
          next.remove(title);
        } else {
          next[title] = colorId;
        }
      }
      _myGroupColors = next;
      await _storage.setGroupColors(GroupColor.ownScope, next);
      notifyListeners();
    }
  }

  Map<String, String> _myGroupColors = {};

  Future<Map<String, List<String>>> moveGroupsWhere(
      String type, bool Function(String title) matches,
      {required String to, String? anchor}) async {
    final moved = <String, List<String>>{};
    for (final s in _enabledSessionsSortedFor(type)) {
      final all = s.groupTitlesInOrder(type);
      bool isAnchor(String t) =>
          anchor != null && t.toLowerCase() == anchor.toLowerCase();
      final picked = [
        for (final t in all)
          if (matches(t) && !isAnchor(t)) t
      ];
      if (picked.isEmpty) continue;
      final rest = [
        for (final t in all)
          if (!picked.contains(t)) t
      ];
      final List<String> order;
      if (to == 'before' || to == 'after') {
        final at = rest.indexWhere(isAnchor);
        if (at < 0) continue;
        final cut = to == 'after' ? at + 1 : at;
        order = [...rest.take(cut), ...picked, ...rest.skip(cut)];
      } else if (to == 'bottom') {
        order = [...rest, ...picked];
      } else {
        order = [...picked, ...rest];
      }
      await s.setGroupLayout(type, order: order);
      moved[s.profile.id] = picked;
    }
    return moved;
  }

  Future<int?> moveGroup(
          String playlistId, String type, String title, int delta,
          {List<String>? shown}) =>
      _sessionFor(playlistId)?.moveGroup(type, title, delta, shown: shown) ??
      Future.value(null);

  Future<int?> moveChannel(Channel channel, int delta,
      {String? inGroup}) async {
    final group = inGroup ?? liveGroupOf(channel);
    if (_myGroups.contains(group)) {
      final to = _myGroups.moveChannel(group, channel.id, delta,
          visibleChannels(groupTitle: group, category: 'tv'));
      if (to != null) {
        await _saveMyGroups();
        _recordTouched(_myGroups.order[group] ?? const []);
      }
      return to;
    }
    if (_placedGroupOf(channel, group) case final ref?) {
      final to = _myGroups.moveChannelIn(
          ref,
          channel.id,
          delta,
          visibleChannels(
              playlistId: ref.playlistId, groupTitle: group, category: 'tv'));
      if (to != null) {
        await _saveMyGroups();
        _recordTouched(_myGroups.porder[ref.encode()] ?? const []);
      }
      return to;
    }
    final session = _sessionFor(channel.playlistId);
    final to = await session?.moveChannel(group, channel.rawId, delta);
    if (to != null && session != null) {
      _recordTouched([
        for (final raw in session.channelOrder[group] ?? const <String>[])
          '${channel.playlistId}::$raw'
      ]);
    }
    return to;
  }

  Future<bool> setChannelOrder(
      String playlistId, String group, List<String> ids) async {
    List<String> full(List<Channel> shown) {
      final listed = {for (final c in shown) c.id};
      final first = [
        for (final id in ids.toSet())
          if (listed.contains(id)) id,
      ];
      final firstSet = first.toSet();
      return [
        ...first,
        for (final c in shown)
          if (!firstSet.contains(c.id)) c.id,
      ];
    }

    if (_myGroups.contains(group)) {
      final shown = visibleChannels(groupTitle: group, category: 'tv');
      if (shown.isEmpty) return false;
      _myGroups.order[group] = full(shown);
      await _saveMyGroups();
      _recordTouched(_myGroups.order[group]!);
      return true;
    }
    final shown = visibleChannels(
        playlistId: playlistId, groupTitle: group, category: 'tv');
    if (shown.isEmpty) return false;
    for (final c in shown) {
      final ref = _placedGroupOf(c, group);
      if (ref != null && ref.playlistId == playlistId) {
        _myGroups.porder[ref.encode()] = full(shown);
        await _saveMyGroups();
        _recordTouched(_myGroups.porder[ref.encode()]!);
        return true;
      }
    }
    final session = _sessionFor(playlistId);
    if (session == null) return false;
    await session.setChannelOrder(group, [
      for (final id in full(shown))
        for (final c in shown)
          if (c.id == id && c.playlistId == playlistId) c.rawId,
    ]);
    _recordTouched([
      for (final raw in session.channelOrder[group] ?? const <String>[])
        '$playlistId::$raw'
    ]);
    return true;
  }

  GroupRef? _placedGroupOf(Channel c, String title) {
    if (!_myGroups.hasPlacements && _myGroups.porder.isEmpty) return null;
    final to = _myGroups.providerMoveOf(c.id);
    if (to != null && to.title == title && isPlaylistEnabled(to.playlistId!)) {
      return to;
    }
    for (final r in _myGroups.copiesOf(c.id)) {
      if (!r.isOwn && r.title == title) return r;
    }
    final home = GroupRef.provider(c.playlistId, title);
    return _myGroups.ordersHere(home) ? home : null;
  }

  final UserGroups _myGroups = UserGroups();

  String _favoritesViewer = AppConstants.mainViewerId;

  final Map<String, int> _savedLiveChecked = {};

  bool _reloadingViewer = false;

  void _checkSavedLive(PlaylistSession s) {
    if (_reloadingViewer) return;
    final live = s.allLiveChannels;

    if (live.isEmpty || _favoritesViewer != _storage.getActiveViewerId()) {
      return;
    }

    if (!s.viewerStateLoaded) return;
    final mark = identityHashCode(live);
    if (_savedLiveChecked[s.profile.id] == mark) {

      _recordTouched(s.takeTouched());
      return;
    }
    _savedLiveChecked[s.profile.id] = mark;
    final viewer = _favoritesViewer;
    final pid = s.profile.id;
    final gen = _storage.getLiveListGen(pid);
    final checked = _storage.getSavedLiveGen(viewer, pid);
    final prefix = '$pid::';
    bool followed(String id) =>
        SavedLiveKey.isFollowedId(id.substring(prefix.length));
    final saved = {
      for (final id in _favoriteIds)
        if (id.startsWith(prefix)) id,
      for (final id in _myGroups.channelIds)
        if (id.startsWith(prefix)) id,
    };
    final lines = {
      ..._savedLines(s),
      for (final id in saved)
        if (followed(id)) id,
    };
    final keys = SavedLiveChannels.decode(_storage.getSavedLiveKeys(viewer));
    final lineKeys =
        SavedLiveChannels.decode(_storage.getSavedLineKeys(viewer));

    final fresh = checked == null
        ? gen > 0 || !lineKeys.keys.any((id) => id.startsWith(prefix))
        : checked != gen;
    if (saved.isEmpty &&
        lines.isEmpty &&
        !keys.keys.any((id) => id.startsWith(prefix)) &&
        !lineKeys.keys.any((id) => id.startsWith(prefix))) {
      unawaited(_storage.setSavedLiveGen(viewer, pid, gen));
      return;
    }
    var keysChanged = false, lineKeysChanged = false;
    void record(String id, SavedLiveKey k) {
      if (saved.contains(id) && keys[id] != k) {
        keys[id] = k;
        keysChanged = true;
      }
      if (lines.contains(id) && lineKeys[id] != k) {
        lineKeys[id] = k;
        lineKeysChanged = true;
      }
    }

    final here = <String>{};

    final reused = <String, SavedLiveKey>{};
    final onLine = <String, Channel>{};

    final copies = <String, SavedLiveKey>{};
    for (final c in live) {
      final inSaved = saved.contains(c.id);
      if (!inSaved && !lines.contains(c.id)) continue;
      here.add(c.id);
      final k = SavedLiveKey.of(c);
      if (!SavedLiveKey.isLineId(c.rawId)) {

        record(c.id, k);
        continue;
      }
      final legacy = inSaved ? keys[c.id] : null;
      final old = lineKeys[c.id] ??
          (legacy != null && !legacy.mayNotBe(c) ? legacy : null);
      if (old == null) {

        if (fresh) record(c.id, k);
        continue;
      }
      if (old == k) {
        record(c.id, k);
        continue;
      }
      onLine[c.id] = c;
      if (old.mayNotBe(c)) {
        reused[c.id] = old;
      } else if (old.sameNameOtherStream(c)) {
        copies[c.id] = old;
      } else if (fresh) {
        record(c.id, k);
      }
    }
    if (!fresh) {
      reused.clear();
      copies.clear();
    }
    if (copies.isNotEmpty) {

      final want = {for (final k in copies.values) k.stream};
      final byStream = <String, List<Channel>>{};
      for (final c in live) {
        final stream = SavedLiveKey.streamKeyOf(c);
        if (want.contains(stream)) (byStream[stream] ??= []).add(c);
      }
      for (final e in copies.entries) {
        final c = onLine[e.key]!;
        final copy = [
          for (final o in byStream[e.value.stream] ?? const <Channel>[])
            if (o.id != c.id && e.value.sameName(o)) o
        ];
        if (copy.length == 1) {
          reused[e.key] = e.value;
        } else {
          record(e.key, SavedLiveKey.of(c));
        }
      }
    }
    final everything = {...saved, ...lines};

    final missing = <String, SavedLiveKey>{};
    for (final id in everything) {
      if (here.contains(id)) continue;
      final line = followed(id);
      if (line && !fresh) continue;
      final k = line ? (lineKeys[id] ?? keys[id]) : keys[id];
      if (k != null) missing[id] = k;
    }
    final found = SavedLiveChannels.rescue({...missing, ...reused}, live);
    final moves = <String, String>{
      for (final e in found.entries)
        if (e.value.id != e.key) e.key: e.value.id,
    };
    final parked = <String, SavedLiveKey>{};
    for (final e in reused.entries) {
      if (moves.containsKey(e.key)) continue;
      final c = onLine[e.key]!;
      if (!found.containsKey(e.key) && e.value.clearlyNot(c)) {

        moves[e.key] = '$prefix${SavedLiveKey.parkedId(e.value)}';
        parked[e.key] = e.value;
        continue;
      }

      record(e.key, SavedLiveKey.of(c));
    }
    final order = List.of(_storage.getFavoriteLiveOrder());
    var favoritesChanged = false, orderChanged = false;
    if (moves.isNotEmpty) {
      if (moves.keys.any(_favoriteIds.contains)) {
        final next = {...SavedLiveChannels.followSet(_favoriteIds, moves)};
        _favoriteIds
          ..clear()
          ..addAll(next);
        favoritesChanged = true;
      }
      final nextOrder = SavedLiveChannels.followList(order, moves);
      if (!identical(nextOrder, order)) {
        order
          ..clear()
          ..addAll(nextOrder);
        orderChanged = true;
      }
      _myGroups.renameIds(moves);

      for (final from in moves.keys) {
        if (keys.remove(from) != null) keysChanged = true;
        if (lineKeys.remove(from) != null) lineKeysChanged = true;
      }
      for (final e in moves.entries) {
        final k = parked[e.key] ?? SavedLiveKey.of(found[e.key]!);
        if (saved.contains(e.key)) {
          keys[e.value] = k;
          keysChanged = true;
        }
        if (lines.contains(e.key) && followed(e.value)) {
          lineKeys[e.value] = k;
          lineKeysChanged = true;
        }
      }
    }
    if (fresh) {

      Set<String> after(Set<String> ids) =>
          {for (final id in ids) moves[id] ?? id};
      int prune(Map<String, SavedLiveKey> m, Set<String> keep) {
        final before = m.length;
        m.removeWhere((id, _) => id.startsWith(prefix) && !keep.contains(id));
        return before - m.length;
      }

      if (prune(keys, after(saved)) > 0) keysChanged = true;
      if (prune(lineKeys, after(lines)) > 0) lineKeysChanged = true;
    }
    final lost = [
      for (final e in missing.entries)
        if (!found.containsKey(e.key) &&
            !SavedLiveKey.isParkedId(e.key.substring(prefix.length)))
          e.value.name
    ];

    if (keysChanged) {
      unawaited(
          _storage.setSavedLiveKeys(SavedLiveChannels.encode(keys), viewer));
    }
    if (lineKeysChanged) {
      unawaited(_storage.setSavedLineKeys(
          SavedLiveChannels.encode(lineKeys), viewer));
    }
    unawaited(_storage.setSavedLiveGen(viewer, pid, gen));
    var followedIds = (order: 0, hidden: 0, edits: 0);
    if (moves.isNotEmpty) {
      if (_storage.getActiveViewerId() == viewer) {
        if (favoritesChanged) unawaited(_storage.setFavorites(_favoriteIds));
        if (orderChanged) {
          unawaited(_storage.setFavoriteLiveOrder(order, viewerId: viewer));
        }
        unawaited(_storage.setMyGroups(_myGroups.toJson()));
      }
      followedIds = s.followIds(raw: {
        for (final e in moves.entries)
          e.key.substring(prefix.length): e.value.substring(prefix.length),
      }, ids: moves);
      for (final other in _sessions) {
        if (!identical(other, s)) other.followIds(ids: moves);
      }
      s.restampFavorites();
      notifyListeners();
    }

    if (everything.isNotEmpty) {
      final f = followedIds;
      debugPrint('SavedLive: playlist=$pid ${fresh ? 'new list' : 'same list'} '
          'saved=${saved.length} lines=${lines.length} here=${here.length} '
          'missing=${missing.length} reused=${reused.length} '
          'moved=${moves.length - parked.length} parked=${parked.length}'
          '${f.order + f.hidden + f.edits == 0 ? '' : ' followed=order ${f.order}/hidden ${f.hidden}/edits ${f.edits}'} '
          'other=${everything.length - here.length - missing.length}'
          '${lost.isEmpty ? '' : ' lost=${lost.take(5).join(' | ')}'}');
    }
  }

  Set<String> _savedLines(PlaylistSession s) {
    final prefix = '${s.profile.id}::';
    bool mine(String id) =>
        id.startsWith(prefix) &&
        SavedLiveKey.isFollowedId(id.substring(prefix.length));
    return {
      for (final raw in s.lineIdsInUse()) '$prefix$raw',
      for (final other in _sessions)
        for (final list in (other.viewerStateLoaded
                ? other.edits
                : PlaylistEdits.decode(
                    _storage.getPlaylistEditsJson(other.profile.id)))
            .fallbacks
            .values)
          for (final id in list)
            if (mine(id)) id,
      for (final list in [
        ..._myGroups.order.values,
        ..._myGroups.porder.values
      ])
        for (final id in list)
          if (mine(id)) id,
    };
  }

  void _recordTouched(Iterable<String> ids) {
    if (_favoritesViewer != _storage.getActiveViewerId()) return;
    final byPlaylist = <String, Set<String>>{};
    for (final id in ids) {
      final at = id.indexOf('::');
      if (at < 0 || !SavedLiveKey.isLineId(id.substring(at + 2))) continue;
      (byPlaylist[id.substring(0, at)] ??= {}).add(id);
    }
    if (byPlaylist.isEmpty) return;
    final viewer = _favoritesViewer;
    final lineKeys =
        SavedLiveChannels.decode(_storage.getSavedLineKeys(viewer));
    var changed = false;
    for (final e in byPlaylist.entries) {
      final s = _sessionFor(e.key);
      if (s == null) continue;
      for (final c in s.allLiveChannels) {
        if (!e.value.contains(c.id)) continue;
        final k = SavedLiveKey.of(c);
        if (lineKeys[c.id] == k) continue;
        lineKeys[c.id] = k;
        changed = true;
      }
    }
    if (changed) {
      unawaited(_storage.setSavedLineKeys(
          SavedLiveChannels.encode(lineKeys), viewer));
    }
  }

  void _rememberSavedLive(Iterable<Channel> channels) {
    final viewer = _favoritesViewer;
    final keys = SavedLiveChannels.decode(_storage.getSavedLiveKeys(viewer));
    final lineKeys =
        SavedLiveChannels.decode(_storage.getSavedLineKeys(viewer));
    var changed = false, lineChanged = false;
    for (final c in channels) {
      if (!c.isLive || _sessionFor(c.playlistId) == null) continue;
      final k = SavedLiveKey.of(c);
      if (keys[c.id] != k) {
        keys[c.id] = k;
        changed = true;
      }
      if (SavedLiveKey.isLineId(c.rawId) && lineKeys[c.id] != k) {
        lineKeys[c.id] = k;
        lineChanged = true;
      }
    }
    if (changed) {
      unawaited(
          _storage.setSavedLiveKeys(SavedLiveChannels.encode(keys), viewer));
    }
    if (lineChanged) {
      unawaited(_storage.setSavedLineKeys(
          SavedLiveChannels.encode(lineKeys), viewer));
    }
  }

  String? _myGroupOf(Channel c) {
    final own = _myGroups.groupOf(c.id);
    final to = own == null && _myGroups.pmoves.isNotEmpty
        ? _myGroups.providerMoveOf(c.id)
        : null;
    if (own == null && to == null) return null;
    if (_activeViewerRestricted && _nativeHidden(c)) return null;

    if (_sessionFor(c.playlistId)?.isChannelNativeLockedNow(c) ?? false) {
      return null;
    }
    if (own != null) return own;
    if (!isPlaylistEnabled(to!.playlistId!)) return null;
    return to.playlistId == c.playlistId
        ? to.title
        : '\u0000${to.playlistId}\u0000${to.title}';
  }

  bool _nativeHidden(Channel c) {
    final s = _sessionFor(c.playlistId);
    if (s == null) return true;
    return s.hiddenGroups.contains(c.group) ||
        s.hiddenGroups.contains(s.edits.groupTitle(c.group));
  }

  bool _placedVisible(Channel c) {
    final s = _sessionFor(c.playlistId);
    if (s == null || s.isLiveHidden(c.rawId)) return false;
    if (s.isChannelNativeLockedNow(c)) return false;
    return !_activeViewerRestricted || !_nativeHidden(c);
  }

  bool _groupShown(GroupRef r) {
    if (r.isOwn) return _myGroups.contains(r.title);
    final s = _sessionFor(r.playlistId!);
    return s != null && _shown(s) && !s.hiddenGroups.contains(r.title);
  }

  Map<String, Channel>? _placedCache;

  Map<String, Channel> _placedChannels() => _placedCache ??= () {
        final want = <String, Set<String>>{};
        for (final id in _myGroups.placedIds) {
          final at = id.indexOf('::');
          if (at <= 0) continue;
          (want[id.substring(0, at)] ??= {}).add(id.substring(at + 2));
        }
        final out = <String, Channel>{};
        for (final e in want.entries) {
          final s = _sessionFor(e.key);
          if (s == null || !_shown(s)) continue;
          for (final c in s.allLiveChannels) {
            if (e.value.contains(c.rawId)) out[c.id] = c;
          }
        }
        return out;
      }();

  List<Channel> _withPlaced(List<Channel> base, GroupRef ref) =>
      PerfDiagnostics.timedPart('withPlaced', () => _withPlacedNow(base, ref));

  List<Channel> _withPlacedNow(List<Channel> base, GroupRef ref) {
    if (!_myGroups.hasPlacements && _myGroups.porder.isEmpty) return base;
    final ids = _myGroups.idsInto(ref);
    var all = base;
    if (ids.isNotEmpty) {
      final placed = _placedChannels();
      final seen = {for (final c in base) c.id};
      final extra = [
        for (final id in ids)
          if (placed[id] case final c?)
            if (seen.add(id) && _placedVisible(c)) c
      ];
      if (extra.isNotEmpty) all = [...base, ...extra];
    }
    return ref.isOwn ? all : _myGroups.orderedIn(ref, all);
  }

  List<Channel> _flatPlaced(PlaylistSession s, List<Channel> list) {
    if (!_myGroups.hasPlacements) return list;
    Set<String>? drop;
    final add = <Channel>[];
    for (final c in _placedChannels().values) {
      if (c.playlistId != s.profile.id || s.isLiveHidden(c.rawId)) continue;
      final shownCopy = _myGroups.copiesOf(c.id).any(_groupShown);
      if (s.hiddenGroups.contains(s.liveGroupOf(c))) {
        if (shownCopy && !_activeViewerRestricted) add.add(c);
        continue;
      }

      final to = _myGroups.providerMoveOf(c.id);
      if (to != null &&
          s.liveGroupOf(c).startsWith('\u0000') &&
          !_groupShown(to) &&
          !shownCopy) {
        (drop ??= {}).add(c.id);
      }
    }
    if (drop == null && add.isEmpty) return list;
    return [
      for (final c in list)
        if (drop == null || !drop.contains(c.id)) c,
      ...add,
    ];
  }

  GroupRef _nativeRef(Channel c) => GroupRef.provider(c.playlistId,
      _sessionFor(c.playlistId)?.edits.groupTitle(c.group) ?? c.group);

  Future<({int changed, int skipped})> placeChannels(
      Iterable<Channel> channels, GroupRef dest,
      {required bool copy}) async {
    if (dest.isOwn
        ? !_myGroups.contains(dest.title)
        : !isPlaylistEnabled(dest.playlistId!)) {
      throw StateError('That group is not available.');
    }
    var changed = 0, skipped = 0;
    for (final c in channels) {
      _placeOne(c, dest, copy: copy) ? changed++ : skipped++;
    }
    _rememberSavedLive(channels);
    if (changed > 0) await _saveMyGroups();
    return (changed: changed, skipped: skipped);
  }

  bool _placeOne(Channel c, GroupRef dest, {required bool copy}) {
    final native = _nativeRef(c);
    final ownMove = _myGroups.groupOf(c.id);

    final home = ownMove != null
        ? GroupRef.own(ownMove)
        : _myGroups.providerMoveOf(c.id) ?? native;
    if (copy) {
      if (home == dest || _myGroups.copiesOf(c.id).contains(dest)) {
        return false;
      }
      _myGroups.addCopy(c.id, dest);
      return true;
    }
    if (home == dest) return false;
    if (dest == native) {
      _myGroups.move(c.id, null);
      _myGroups.removeCopy(c.id, dest);
    } else if (dest.isOwn) {
      _myGroups.move(c.id, dest.title);
    } else {
      _myGroups.moveToProvider(c.id, dest);
    }
    return true;
  }

  Future<int> unplaceChannels(Iterable<Channel> channels) async {
    var n = 0;
    for (final c in channels) {
      if (_myGroups.groupOf(c.id) == null &&
          !_myGroups.pmoves.containsKey(c.id) &&
          !_myGroups.copies.containsKey(c.id)) {
        continue;
      }
      _myGroups.clearPlacement(c.id);
      n++;
    }
    if (n > 0) await _saveMyGroups();
    return n;
  }

  String placementLabel(GroupRef r, {String? fromPlaylistId}) => r.isOwn
      ? '${r.title} (my group)'
      : r.playlistId == fromPlaylistId
          ? r.title
          : '${playlistNameFor(r.playlistId!)} › ${r.title}';

  ({String? moved, List<String> copies})? placementOf(Channel c) {
    final ownMove = _myGroups.groupOf(c.id);
    final to = ownMove != null
        ? GroupRef.own(ownMove)
        : _myGroups.providerMoveOf(c.id);
    final copies = _myGroups.copiesOf(c.id);
    if (to == null && copies.isEmpty) return null;
    return (
      moved:
          to == null ? null : placementLabel(to, fromPlaylistId: c.playlistId),
      copies: [
        for (final r in copies) placementLabel(r, fromPlaylistId: c.playlistId)
      ],
    );
  }

  bool isCopyIn(Channel c, String title) =>
      _myGroups.copiesOf(c.id).any((r) => r.title == title);

  Future<void> removeCopyFrom(Channel c, String title) {
    for (final r in _myGroups.copiesOf(c.id)) {
      if (r.title == title) _myGroups.removeCopy(c.id, r);
    }
    return _saveMyGroups();
  }

  Future<void> _saveMyGroups() async {
    await _storage.setMyGroups(_myGroups.toJson());
    notifyListeners();
  }

  static String _countKey(String? playlistId, String title) =>
      '${playlistId ?? ''}\u0000$title';

  Map<String, int>? _liveCounts;

  int liveGroupCount(String? playlistId, String title) {
    final counts = _liveCounts ??= () {
      final sw = Stopwatch()..start();
      final out = <String, int>{};
      for (final s in _enabledSessionsSortedFor('tv')) {
        for (final c in _flatPlaced(s, s.visibleChannels(category: 'tv'))) {
          final own = _myGroups.groupOf(c.id);
          final to = own == null ? _myGroups.providerMoveOf(c.id) : null;
          final key = own != null
              ? _countKey(null, own)
              : to != null
                  ? _countKey(to.playlistId, to.title)

                  : _countKey(s.profile.id, s.edits.groupTitle(c.group));
          out[key] = (out[key] ?? 0) + 1;
          if (_myGroups.copies.isNotEmpty) {
            for (final r in _myGroups.copiesOf(c.id)) {
              final k = _countKey(r.playlistId, r.title);
              out[k] = (out[k] ?? 0) + 1;
            }
          }
        }
      }
      PerfDiagnostics.part('counts', sw.elapsedMicroseconds);
      return out;
    }();
    return counts[_countKey(playlistId, title)] ?? 0;
  }

  int liveGroupCountShown(String? playlistId, String title) {
    final fresh = _liveCounts;
    if (fresh != null) {
      _shownLiveCounts = fresh;
      return fresh[_countKey(playlistId, title)] ?? 0;
    }
    final shown = _shownLiveCounts;
    if (shown == null) {
      final n = liveGroupCount(playlistId, title);
      _shownSignature = _liveCountsSignature();
      return n;
    }

    final signature = _liveCountsSignature();
    if (signature != _shownSignature) {
      _shownCountsTimer?.cancel();
      _shownCountsTimer = Timer(_countsQuiet, () {
        liveGroupCount(null, '');
        _shownLiveCounts = _liveCounts ?? _shownLiveCounts;
        _shownSignature = _liveCountsSignature();
        liveCountsShown.value++;
      });
    }
    return shown[_countKey(playlistId, title)] ?? 0;
  }

  int _liveCountsSignature() {
    if (_signatureAt == _notifyCount) return _signatureCached;
    _signatureAt = _notifyCount;
    return _signatureCached =
        PerfDiagnostics.timedPart('signature', _computeLiveCountsSignature);
  }

  int _signatureAt = -1;
  int _signatureCached = 0;

  int liveViewSignature() {
    if (_viewSignatureAt == _notifyCount) return _viewSignatureCached;
    _viewSignatureAt = _notifyCount;
    final parts = <String, int>{
      'viewer': _storage.getActiveViewerId().hashCode,
      'myGroups': _myGroups.toJson().hashCode,
      'liveLists': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv')) ...[
          s.profile.id,
          s.lastLoaded,
          identityHashCode(s.liveChannels),
          s.liveChannels.length,
        ],
      ]),
      'hidden': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv')) ...[
          Object.hashAllUnordered(s.hiddenGroups),
          Object.hashAllUnordered(s.hiddenChannels),
        ],
      ]),

      'locks': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv')) ...[
          Object.hashAllUnordered(s.groupLocks),
          Object.hashAllUnordered(s.lockedNow),
        ],
      ]),
      'edits': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv'))
          identityHashCode(s.edits),
      ]),
      'mergeHidden': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv'))
          Object.hashAllUnordered(s.mergeHidden),
      ]),
      'favourites': _favoritesVersion,

      'favouriteGroups': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv'))
          Object.hashAllUnordered(s.favoritedGroups),
      ]),

      'channelOrder': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv')) s.channelOrderVersion,
      ]),
      'favouriteOrder': Object.hash(
        Object.hashAll(_storage.getFavoriteLiveOrder()),
        _storage.getFavoriteLiveSort(),
      ),
      'guideLinks': Object.hashAll([
        for (final s in _enabledSessionsSortedFor('tv')) s.guideLinksVersion,
      ]),

      'groupColors': Object.hashAll([
        identityHashCode(_myGroupColors),
        for (final s in _enabledSessionsSortedFor('tv'))
          identityHashCode(s.groupColors),
      ]),
      'init': _initializing.hashCode,
      'error': error.hashCode,
      'merge': _storage.getMergePlaylists().hashCode,
      'playlists': Object.hashAll([
        for (final s in _sessions) ...[
          s.profile.id,
          s.profile.name,
          _shown(s),
          s.profile.sortOrderFor('tv'),
        ],
      ]),
      'groups': Object.hashAll([
        for (final s in _sessions) ...[
          identityHashCode(s.liveCategories),
          s.liveCategories.length,
          Object.hashAll(s.groupOrder['tv'] ?? const <String>[]),
          Object.hashAllUnordered(s.mergeHiddenGroups),
        ],
      ]),
    };

    final last = _viewSignatureParts;
    if (last != null) {
      final changed = [
        for (final e in parts.entries)
          if (last[e.key] != e.value) e.key,
      ];
      if (changed.isNotEmpty) debugPrint('LiveView: changed $changed');
    }
    _viewSignatureParts = parts;
    return _viewSignatureCached = Object.hashAll(parts.values);
  }

  Map<String, int>? _viewSignatureParts;

  int _viewSignatureAt = -1;
  int _viewSignatureCached = 0;

  int _computeLiveCountsSignature() => Object.hashAll([
        _storage.getActiveViewerId(),
        _myGroups.toJson(),
        for (final s in _enabledSessionsSortedFor('tv')) ...[
          s.profile.id,
          s.lastLoaded,
          identityHashCode(s.liveChannels),
          s.liveChannels.length,
          Object.hashAllUnordered(s.hiddenGroups),
          Object.hashAllUnordered(s.hiddenChannels),
          identityHashCode(s.edits),
          Object.hashAllUnordered(s.mergeHidden),
        ],
      ]);

  int? _shownSignature;
  Map<String, int>? _shownLiveCounts;
  Timer? _shownCountsTimer;
  static const _countsQuiet = Duration(milliseconds: 1500);
  final liveCountsShown = ValueNotifier<int>(0);

  Map<String, int> _vodCounts = const {};
  Map<String, int> _seriesCounts = const {};
  int _catalogCountsGen = -1;
  bool _catalogCountsLoading = false;
  DateTime _catalogCountsAt = DateTime.fromMillisecondsSinceEpoch(0);

  int? browseGroupCount(String category, String playlistId, String title) {
    _refreshCatalogCounts();
    final saved = (category == 'vod'
        ? _vodCounts
        : _seriesCounts)[_countKey(playlistId, title)];
    if (saved != null && saved > 0) return saved;
    if (_catalogCountsGen < 0) return null;
    final loaded = category == 'vod'
        ? visibleChannels(
                playlistId: playlistId, groupTitle: title, category: 'vod')
            .length
        : visibleSeries(playlistId: playlistId, categoryName: title).length;
    return loaded > 0 ? loaded : null;
  }

  void _refreshCatalogCounts() {
    final gen = _catalogDb.writeGeneration;
    if (_catalogCountsLoading || gen == _catalogCountsGen) return;
    final wait = const Duration(seconds: 3) -
        DateTime.now().difference(_catalogCountsAt);
    _catalogCountsLoading = true;
    Future.delayed(wait.isNegative ? Duration.zero : wait, () async {
      final gen = _catalogDb.writeGeneration;
      try {
        _vodCounts = await _catalogDb.categoryCounts('vod_channels');
        _seriesCounts = await _catalogDb.categoryCounts('series_items');
      } catch (e) {
        debugPrint('PlaylistManager: group counts failed: $e');
      }
      _catalogCountsGen = gen;
      _catalogCountsAt = DateTime.now();
      _catalogCountsLoading = false;
      notifyListeners();
    });
  }

  List<String> get userGroups => _myGroups.groups;

  bool isUserGroup(String title) => _myGroups.contains(title);

  String liveGroupOf(Channel channel) {
    final own = _myGroups.groupOf(channel.id);
    if (own != null) return own;
    final to = _myGroups.providerMoveOf(channel.id);
    if (to != null && isPlaylistEnabled(to.playlistId!)) return to.title;

    return _sessionFor(channel.playlistId)?.edits.groupTitle(channel.group) ??
        channel.group;
  }

  Future<void> moveChannelToGroup(Channel channel, String? title) {
    _myGroups.move(channel.id, title);
    if (title != null) _rememberSavedLive([channel]);
    return _saveMyGroups();
  }

  Future<String> createUserGroup(String name) async {
    final title =
        _myGroups.create(name, taken: {for (final g in tvGroups) g.title});
    await _saveMyGroups();
    return title;
  }

  bool groupNameTaken(String name, {String? except}) {
    final n = name.trim();
    if (n.isEmpty || n == except) return false;
    return _myGroups.contains(n) || tvGroups.any((g) => g.title == n);
  }

  Future<String?> renameUserGroup(String title, String name) async {
    final to = name.trim();
    if (to.isEmpty || !_myGroups.contains(title)) return null;
    if (to == title) return title;
    if (groupNameTaken(to)) return null;
    _myGroups.rename(title, to);
    if (_myGroupColors[title] case final color?) {
      _myGroupColors = {..._myGroupColors}
        ..remove(title)
        ..[to] = color;
      await _storage.setGroupColors(GroupColor.ownScope, _myGroupColors);
    }
    await _saveMyGroups();
    return to;
  }

  Future<String?> renameLiveGroup(
      String playlistId, String shown, String name) async {
    final s = _sessionFor(playlistId);
    if (s == null || _myGroups.contains(name.trim())) return null;
    final to = await s.renameLiveGroup(shown, name);
    if (to == null || to == shown) return to;
    _myGroups.renameRef(GroupRef.provider(playlistId, shown),
        GroupRef.provider(playlistId, to));
    await _saveMyGroups();
    return to;
  }

  Future<void> carryLiveGroupRename(String playlistId, String from, String to,
      {bool staysShown = false}) async {
    final s = _sessionFor(playlistId);
    if (s == null || from == to) return;
    await s.carryLiveGroupState(from, to, staysShown: staysShown);
    _myGroups.renameRef(
        GroupRef.provider(playlistId, from), GroupRef.provider(playlistId, to));
    await _saveMyGroups();
  }

  Future<void> carryRuleGroupRenames(
      String playlistId, PlaylistEdits before) async {
    final s = _sessionFor(playlistId);
    if (s == null) return;
    final moves = await s.carryRuleRenames(before);
    if (moves.isEmpty) return;
    for (final e in moves.entries) {
      _myGroups.renameRef(GroupRef.provider(playlistId, e.key),
          GroupRef.provider(playlistId, e.value));
    }
    await _saveMyGroups();
    debugPrint('PlaylistEdits: group rules retitled ${moves.length} '
        'group(s) of $playlistId');
  }

  bool isLiveGroupRenamed(String playlistId, String title) {
    final s = _sessionFor(playlistId);
    if (s == null) return false;
    return s.edits.groupNames.entries
        .any((e) => e.value == title && e.key != title);
  }

  List<String> liveGroupTitles(String playlistId) =>
      [for (final g in _sessionFor(playlistId)?.tvGroups ?? const []) g.title];

  Future<void> deleteUserGroup(String title) async {
    _myGroups.delete(title);
    if (_myGroupColors.containsKey(title)) {
      _myGroupColors = {..._myGroupColors}..remove(title);
      await _storage.setGroupColors(GroupColor.ownScope, _myGroupColors);
    }
    return _saveMyGroups();
  }

  Future<List<Channel>> orderUserGroupChannels(
      String title, List<String> first) async {
    final shown = visibleChannels(groupTitle: title, category: 'tv');
    final known = {for (final c in shown) c.id};
    final lead = [
      for (final id in first.toSet())
        if (known.contains(id)) id
    ];
    final leading = lead.toSet();
    _myGroups.order[title] = [
      ...lead,
      for (final c in shown)
        if (!leading.contains(c.id)) c.id
    ];
    await _saveMyGroups();
    return visibleChannels(groupTitle: title, category: 'tv');
  }

  Future<int?> moveUserGroup(String title, int delta) async {
    final to = _myGroups.moveGroup(title, delta);
    if (to != null) await _saveMyGroups();
    return to;
  }

  bool needsFullSync() => _loadedSessionsSorted.any((s) => s.needsFullSync());

  bool dueSyncIsAutomatic() => _loadedSessionsSorted
      .where((s) => s.needsFullSync())
      .every((s) => s.profile.autoSync);

  Future<void> runFullCatalogSync() async {
    _fullSyncStarted();
    try {
      for (final session in _loadedSessionsSorted.where((s) => s.isXtream)) {
        _foregroundSession = session;
        notifyListeners();
        await session.runFullCatalogSync();
      }
    } finally {
      _fullSyncEnded();
    }
    _invalidateFavoriteCatalog(clear: true);
    await ensureFavoriteCatalogLoaded();
  }

  int _fullSyncs = 0;
  Completer<void>? _fullSyncsIdle;

  void _fullSyncStarted() {
    if (_fullSyncs++ == 0) _fullSyncsIdle = Completer<void>();
  }

  void _fullSyncEnded() {
    if (--_fullSyncs > 0) return;
    _fullSyncsIdle?.complete();
    _fullSyncsIdle = null;
  }

  @visibleForTesting
  Future<void> debugRunAsFullSync(Future<void> Function() body) async {
    _fullSyncStarted();
    try {
      await body();
    } finally {
      _fullSyncEnded();
    }
  }

  Future<(int, int)> runDueCatalogSync(
      {bool Function()? stop, bool early = false}) async {
    bool due(PlaylistSession s) => s.needsFullSync(
        early: early ? ContentDue.earlyFor(s.profile.syncInterval) : null);
    while (_fullSyncsIdle != null) {
      if (stop?.call() ?? false) {
        return (0, _loadedSessionsSorted.where(due).length);
      }
      await Future.any([
        _fullSyncsIdle!.future,
        Future<void>.delayed(const Duration(seconds: 1)),
      ]);
    }
    final todo = _loadedSessionsSorted.where(due).toList();
    var synced = 0;
    _fullSyncStarted();
    try {
      for (final session in todo) {
        if (stop?.call() ?? false) break;
        _foregroundSession = session;
        notifyListeners();
        if (await session.runFullCatalogSync(stop: stop)) synced++;
      }
    } finally {
      _fullSyncEnded();
    }
    if (synced > 0) {
      _invalidateFavoriteCatalog(clear: true);
      await ensureFavoriteCatalogLoaded();
    }
    return (synced, todo.length);
  }

  Future<void> pingCatalog() => _catalogDb.ping();

  Future<void> logCatalogSize() async {
    final rows =
        await PerfDiagnostics.timed('rowCounts', () => _catalogDb.rowCounts());
    for (final s in _sessions) {
      final (vod, series) = rows[s.profile.id] ?? (0, 0);
      debugPrint('CatalogSize: playlist=${s.profile.id} '
          'enabled=${s.profile.enabled} xtream=${s.isXtream} '
          'live=${s.liveChannels.length} all=${s.channels.length} '
          'liveCats=${s.liveCategories.length} '
          'vodCats=${s.vodCategories.length} '
          'seriesCats=${s.seriesCategories.length} '
          'vodRows=$vod seriesRows=$series '
          'vodLoaded=${s.vodByCategoryName.length} '
          'hiddenGroups=${s.hiddenGroups.length}');
    }
  }

  Future<void> warmAllCategories(String playlistId) =>
      _sessionFor(playlistId)?.warmAllCategories() ?? Future.value();

  bool get isLoadingCategories =>
      _sessions.any((s) => s.loadingCategoryNames.isNotEmpty);

  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
      {bool plotOnly = false}) {
    final session = _sessionFor(series.playlistId);
    if (session == null) {
      return Future.value(
          (episodes: <int, List<Channel>>{}, plot: null, details: null));
    }
    return session.loadSeriesEpisodes(series, plotOnly: plotOnly).then(
        (result) {

      _stampSeriesImages(series, result.details);
      if (GoneSeries.remove(series.id)) notifyListeners();
      return result;
    }, onError: (Object e, StackTrace st) {

      if (e is XtreamHttpError && e.statusCode == 404) {
        if (GoneSeries.add(series.id)) {
          debugPrint('GoneSeries: get_series_info 404 for series '
              '${series.seriesId}, left out of TV Shows this run');
          notifyListeners();
        }
        Error.throwWithStackTrace(SeriesGoneError(e), st);
      }
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<String?> getVodDescription(Channel channel) async =>
      (await getVodDetails(channel)).plot;

  Future<VodDetails> getVodDetails(Channel channel) async {
    final cached = _vodDetailsCache[channel.id];
    if (cached != null) {
      _stampVodImages(channel);
      return cached;
    }
    final session = _sessionFor(channel.playlistId);
    if (session == null) return VodDetails.empty;
    final rawStreamId = channel.rawId.replaceFirst('xt_vod_', '');
    final info = await session.getVodInfo(rawStreamId);
    _vodDetailsCache[channel.id] = info;
    _descriptionCache[channel.id] = info.plot;
    _providerImages[channel.id] =
        (poster: info.posterUrl, backdrop: info.backdropUrl);
    _stampVodImages(channel);
    if (info.posterUrl != null || info.backdropUrl != null) {
      unawaited(_catalogDb.setVodProviderImages(channel.id,
          posterUrl: info.posterUrl, backdropUrl: info.backdropUrl));
    }
    return info;
  }

  VodDetails? peekVodDetails(String id) => _vodDetailsCache[id];

  final Map<String, VodDetails> _vodDetailsCache = {};

  final Map<String, ({String? poster, String? backdrop})> _providerImages = {};

  void _stampVodImages(Channel channel) {
    final images = _providerImages[channel.id];
    if (images == null) return;
    if (images.poster != null) channel.providerPosterUrl = images.poster;
    if (images.backdrop != null) channel.providerBackdropUrl = images.backdrop;
  }

  void _stampSeriesImages(XtreamSeries series, SeriesDetails? details) {
    final fromInfo = details?.firstBackdrop;
    if (fromInfo != null) {
      _providerImages[series.id] = (poster: null, backdrop: fromInfo);
      if (series.providerBackdropUrl != fromInfo) {
        series.providerBackdropUrl = fromInfo;
        unawaited(_catalogDb.setSeriesProviderBackdropUrl(series.id, fromInfo));
      }
      return;
    }
    final known = _providerImages[series.id]?.backdrop;
    if (known != null) series.providerBackdropUrl ??= known;
  }

  final Map<String, String?> _descriptionCache = {};

  bool hasCachedDescription(String id) => _descriptionCache.containsKey(id);
  String? peekCachedDescription(String id) => _descriptionCache[id];
  void cacheDescription(String id, String? plot) =>
      _descriptionCache[id] = plot;

  Future<String?> getHeroVodDescription(Channel channel) async {
    if (_descriptionCache.containsKey(channel.id)) {
      _stampVodImages(channel);
      return _descriptionCache[channel.id];
    }
    final plot = await getVodDescription(channel);
    _descriptionCache[channel.id] = plot;
    return plot;
  }

  Future<String?> getHeroSeriesDescription(XtreamSeries series) async {
    if (_descriptionCache.containsKey(series.id)) {
      _stampSeriesImages(series, null);
      return _descriptionCache[series.id];
    }

    final result = await loadSeriesEpisodes(series, plotOnly: true);
    _descriptionCache[series.id] = result.plot;
    return result.plot;
  }
}
