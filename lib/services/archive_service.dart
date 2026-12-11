import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../models/archive_models.dart';
import '../models/archive_library.dart';
import '../models/channel.dart';
import '../models/hub_collection.dart';
import '../utils/title_search.dart';
import '../utils/app_store.dart';
import 'archive_api_service.dart';
import 'archive_cache.dart';
import 'archive_stream_session.dart';
import 'hub_digital_releases.dart';
import 'media_server_api.dart';
import 'plex_api.dart';
import 'silo_api.dart';
import 'storage_service.dart';
import 'stream_resolver.dart';
import 'tracker_api.dart';

class ArchiveRow {
  const ArchiveRow({
    required this.source,
    required this.catalog,
    required this.items,
    this.searchQuery,
    this.itemSources,
    this.isFavorites = false,
    this.sourceLabel,
    this.continuations,
    this.upcoming = false,
    this.customTitle,
    this.collection,
    this.folders = const [],
  });

  final ArchiveSource source;
  final ArchiveCatalog catalog;
  final List<ArchiveMeta> items;
  final String? searchQuery;

  final List<ArchiveSource>? itemSources;

  final bool isFavorites;

  final String? sourceLabel;
  final List<ArchiveContinueItem>? continuations;
  final bool upcoming;
  final String? customTitle;

  final HubCollection? collection;
  final List<HubFolder> folders;

  String labelAt(int i) =>
      itemSources != null ? sourceAt(i).name : sourceLabel ?? source.name;

  ArchiveSource sourceAt(int i) => itemSources?[i] ?? source;

  bool get isSearch => searchQuery != null;
  bool get isHistory =>
      itemSources != null && !isFavorites && continuations == null;

  String get key => collection != null
      ? 'collection|${collection!.id}'
      : continuations != null
          ? '${upcoming ? 'upcoming' : 'continue'}|${catalog.type.wire}'
          : isFavorites
              ? 'favorites|${catalog.type.wire}'
              : isHistory
                  ? 'history|${catalog.type.wire}'
                  : isSearch
                      ? 'search|${ArchiveService._rowKey(source, catalog)}'
                      : ArchiveService._rowKey(source, catalog);

  String get title =>
      customTitle ?? (catalog.name.isEmpty ? source.name : catalog.name);
}

class ArchiveStreamOption {
  const ArchiveStreamOption({required this.source, required this.stream});

  final ArchiveSource source;
  final ArchiveStream stream;
}

class ArchiveService extends ChangeNotifier {

  void postersChanged() => notifyListeners();

  void reloadSources() => notifyListeners();

  ArchiveService(this._storage,
      {ArchiveApiService? api,
      ArchiveCache? cache,
      MediaServerApi? servers,
      TrackerApi? trackers,
      HubDigitalReleases? digital})
      : _api = api ?? ArchiveApiService(diagnostics: debugPrint),
        _digital = digital ?? HubDigitalReleases(),
        _cache = cache ?? ArchiveCache(),
        _servers = servers ?? MediaServerApi(),
        _trackers = trackers ?? TrackerApi() {
    _viewerState = _storage.viewerGeneration;
    _servers.silo.onLoginChanged = _keepServerLogin;
  }

  void _keepServerLogin(ArchiveSource source, MediaServerLogin login) {
    unawaited(_saveSources([
      for (final x in _storedSources)
        x.manifestUrl == source.manifestUrl ? x.copyWith(server: login) : x,
    ]));
  }

  Future<void> setMusicServerAddresses(
          String manifestUrl, List<String> addresses) =>
      updateMusicServer(manifestUrl, addresses: addresses);

  Future<void> updateMusicServer(String manifestUrl,
      {List<String>? addresses, String? serverId, bool? proves}) async {
    final source = _storedSources
        .where((s) => s.manifestUrl == manifestUrl && s.isMusicServer)
        .firstOrNull;
    final login = source?.server;
    if (source == null || login == null) return;
    if ((addresses == null || listEquals(login.addresses, addresses)) &&
        (serverId == null || serverId == login.serverId) &&
        (proves == null || proves == login.proves)) {
      return;
    }
    await _saveSources([
      for (final x in _storedSources)
        x.manifestUrl == manifestUrl
            ? x.copyWith(
                server: login.withMusic(
                    addresses: addresses, serverId: serverId, proves: proves))
            : x,
    ]);
  }

  final StorageService _storage;
  final ArchiveApiService _api;
  final ArchiveCache _cache;
  bool get autoPlayLargest => _storage.getArchiveAutoLargest();
  Future<void> setAutoPlayLargest(bool value) async {
    await _storage.setArchiveAutoLargest(value);
    _notify();
  }

  bool get iptvSources => _storage.getHubIptvSources();
  Future<void> setIptvSources(bool value) async {
    await _storage.setHubIptvSources(value);
    _notify();
  }

  Future<List<ArchiveStream>> Function(
          ArchiveMeta meta, ArchiveVideo? episode, bool Function() active)?
      iptvStreams;

  static const iptvSource =
      ArchiveSource(manifestUrl: 'vesper:iptv', name: 'IPTV');
  static bool isIptvSource(ArchiveSource s) =>
      s.manifestUrl == iptvSource.manifestUrl;

  final MediaServerApi _servers;

  final TrackerApi _trackers;

  final HubDigitalReleases _digital;

  Future<List<ArchiveMeta>> _page(ArchiveSource s, ArchiveCatalog c,
      {int skip = 0, String? search}) async {
    final watch = Stopwatch()..start();
    final kind = s.tracker != null
        ? 'tracker'
        : s.server != null
            ? 'server'
            : HubDigitalReleases.isSource(s)
                ? 'digital'
                : 'addon';
    try {
      final List<ArchiveMeta> items;
      if (HubDigitalReleases.isSource(s)) {

        if (search != null || skip > 0) return const [];
        items = await _digital.fetch(c.type, tmdbKey: _storage.getTmdbApiKey());
      } else if (s.tracker != null) {
        if (search != null) return const [];
        final login = await _freshTracker(s);
        items = await _trackers.fetchCatalog(login, c, skip: skip);
      } else {
        items = s.server != null
            ? await _servers.fetchCatalog(s, c, skip: skip, search: search)
            : await _api.fetchCatalog(s.catalogBaseUrl, c,
                skip: skip, search: search);
      }
      final art = items.where((m) => m.posterUrl?.isNotEmpty ?? false).length;
      debugPrint('ArchiveRow: source=${s.key} kind=$kind type=${c.wire} '
          'items=${items.length} posters=$art missing=${items.length - art} '
          'fetchMs=${watch.elapsedMilliseconds}');
      return items;
    } catch (error) {
      debugPrint(
          'ArchiveRow: source=${s.key} kind=$kind failed=${error.runtimeType} '
          'fetchMs=${watch.elapsedMilliseconds}');
      rethrow;
    }
  }

  Future<TrackerLogin> _freshTracker(ArchiveSource s) async {
    final login = s.tracker!;
    if (!login.needsRefresh) return login;
    final fresh = await _trackers.refresh(login);
    await _saveSources([
      for (final x in _storedSources)
        x.manifestUrl == s.manifestUrl ? x.copyWith(tracker: fresh) : x,
    ]);
    return fresh;
  }

  ArchiveSource? trackerSource(TrackerKind kind) =>
      sources.where((s) => s.tracker?.kind == kind && s.enabled).firstOrNull;

  List<ArchiveSource> trackerAccounts(TrackerKind kind) => [
        for (final s in _storedSources)
          if (s.tracker?.kind == kind) s,
      ];

  Future<List<TrackerLogin>> trackerLogins() async {
    final out = <TrackerLogin>[];
    for (final s in enabledSources) {
      if (s.tracker == null) continue;
      try {
        out.add(await _freshTracker(s));
      } catch (e) {
        debugPrint('ArchiveService: ${s.name} token refresh failed: $e');
      }
    }
    return out;
  }

  Future<ArchiveSource> addTracker(TrackerLogin login,
      {Set<String>? profileIds}) async {
    final same = sameTrackerUser(login);
    final ids = profileIds ??
        {
          _storage.getActiveViewerId(),
          if (same != null) ...profilesWith(same),
        };
    final source = same?.copyWith(tracker: login) ??
        ArchiveSource(
          manifestUrl: _newTrackerUrl(login),
          name: login.kind.label,
          description: login.userName,
          catalogs: TrackerApi.catalogsFor(login.kind),
          tracker: login,
        );
    final list = _storedSources;
    final added =
        same == null ? (await _forProfiles([source], ids)).single : source;
    await _saveSources([
      for (final s in list)
        if (s.manifestUrl == source.manifestUrl) added else s,
      if (same == null) added,
    ]);
    if (same == null) {
      await _oneTrackerPerProfile({added.manifestUrl}, ids);
    } else {
      await setSourceProfiles([source.manifestUrl], ids);
    }
    unawaited(refresh(force: true));
    return added;
  }

  ArchiveSource? sameTrackerUser(TrackerLogin login) {
    final name = login.userName.trim().toLowerCase();
    if (name.isEmpty) return null;
    return trackerAccounts(login.kind)
        .where((s) => s.tracker!.userName.trim().toLowerCase() == name)
        .firstOrNull;
  }

  String _newTrackerUrl(TrackerLogin login) {
    final taken = {for (final s in _storedSources) s.manifestUrl};
    final base = '${login.kind.name}://account';
    if (!taken.contains(base)) return base;
    final name = login.userName.trim().toLowerCase();
    var url = name.isEmpty ? '' : '$base/${Uri.encodeComponent(name)}';
    for (var n = 2; url.isEmpty || taken.contains(url); n++) {
      url = '$base/$n';
    }
    return url;
  }

  Future<void> _oneTrackerPerProfile(
      Set<String> urls, Set<String> profileIds) async {
    final kinds = {
      for (final s in _storedSources)
        if (urls.contains(s.manifestUrl) && s.tracker != null) s.tracker!.kind,
    };
    for (final kind in kinds) {
      for (final other in trackerAccounts(kind)) {
        if (urls.contains(other.manifestUrl)) continue;
        final keep = profilesWith(other).difference(profileIds);
        if (keep.isEmpty) {
          await removeSource(other);
        } else {
          await _setSourceProfiles({other.manifestUrl}, keep);
        }
      }
    }
  }

  static const playlistId = 'archive';

  static const _staleAfter = Duration(hours: 12);

  static const _trackerContinueStaleAfter = Duration(minutes: 5);

  static bool _isTrackerContinue(ArchiveSource s, ArchiveCatalog c) =>
      s.tracker != null && c.id.endsWith('.playback');

  static Duration _staleFor(ArchiveSource s, ArchiveCatalog c) =>
      _isTrackerContinue(s, c) ? _trackerContinueStaleAfter : _staleAfter;

  static const _pagesPerCatalog = 2;

  final Map<String, List<ArchiveMeta>> _items = {};
  bool _loadedFromCache = false;
  bool _refreshing = false;
  bool _refreshAgain = false;
  bool _forceRefreshAgain = false;
  String? lastError;

  bool get refreshing => _refreshing;

  int _viewerState = -1;
  void _ensureViewerState() {
    if (_viewerState == _storage.viewerGeneration) return;
    _viewerState = _storage.viewerGeneration;
    _search.clear();
    _searchingTypes.clear();
    _searchGeneration.clear();
    _focusedSearchRows.clear();
    _searchStates.clear();
    _searchNames.clear();
    _selectedSearchSource.clear();
    _genre.clear();
    _newest.clear();
  }

  List<ArchiveSource> get sources {
    _ensureViewerState();
    final prefs = _sourcePrefs();
    final kids = isKidsProfile;
    return [
      for (final s in _storedSources)

        if (appStoreBuild && s.server == null && s.tracker == null)
          ...const <ArchiveSource>[]
        else if (prefs[s.manifestUrl] case final p?)
          s.copyWith(
              enabled: p['enabled'] is bool
                  ? p['enabled'] as bool
                  : (kids ? false : null),
              otherChoice: p['other'] is bool ? p['other'] as bool : null)
        else if (kids)
          s.copyWith(enabled: false)
        else
          s,
    ];
  }

  bool get isKidsProfile {
    final generation = _storage.viewerGeneration;
    if (_kidsState != generation) {
      _kidsState = generation;
      final id = _storage.getActiveViewerId();
      _kids =
          _storage.getViewerProfiles().any((p) => p.id == id && p.isRestricted);
    }
    return _kids;
  }

  int _kidsState = -1;
  bool _kids = false;

  Map<String, Map<String, dynamic>> _sourcePrefs({String? viewerId}) {
    final raw = _storage.getArchiveSourcePrefsJson(viewerId: viewerId);
    if (raw == null) return const {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          if (e.value is Map)
            e.key.toString(): Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      return const {};
    }
  }

  Set<String> profilesWith(ArchiveSource source) {
    final stored = _storedSources
            .where((s) => s.manifestUrl == source.manifestUrl)
            .firstOrNull ??
        source;
    return {
      for (final p in _storage.getViewerProfiles())
        if (switch (_sourcePrefs(viewerId: p.id)[stored.manifestUrl]
            ?['enabled']) {
          final bool on => on,
          _ => !p.isRestricted && stored.enabled,
        })
          p.id,
    };
  }

  Future<void> setSourceProfiles(
      Iterable<String> urls, Set<String> profileIds) async {
    final links = urls.toSet();
    if (links.isEmpty) return;
    await _setSourceProfiles(links, profileIds);

    await _oneTrackerPerProfile(links, profileIds);
  }

  Future<void> _setSourceProfiles(
      Set<String> links, Set<String> profileIds) async {
    final everyone = await _writeSourceProfiles(links, profileIds);
    final list = _storedSources;
    if (list
        .any((s) => links.contains(s.manifestUrl) && s.enabled != everyone)) {
      await _saveSources([
        for (final s in list)
          links.contains(s.manifestUrl) ? s.copyWith(enabled: everyone) : s,
      ]);
    } else {
      _notify();
    }
  }

  Future<List<ArchiveSource>> addSourceProfiles(Iterable<String> links,
      [Set<String>? profileIds]) async {
    final ids = profileIds ?? {_storage.getActiveViewerId()};
    final urls = {
      for (final l in links) ArchiveApiService.normalizeManifestUrl(l)
    };
    final changed = <ArchiveSource>[];
    for (final s in _storedSources) {
      if (!urls.contains(s.manifestUrl)) continue;
      final now = profilesWith(s);
      if (now.containsAll(ids)) continue;
      await setSourceProfiles([s.manifestUrl], {...now, ...ids});
      changed.add(s);
    }
    return changed;
  }

  bool hasSourceOn(String link) {
    final url = ArchiveApiService.normalizeManifestUrl(link);
    return sources.any((s) => s.manifestUrl == url && s.enabled);
  }

  Future<bool> _writeSourceProfiles(
      Set<String> links, Set<String> profileIds) async {
    final profiles = _storage.getViewerProfiles();
    for (final p in profiles) {
      final prefs = {
        for (final e in _sourcePrefs(viewerId: p.id).entries)
          e.key: {...e.value},
      };
      for (final url in links) {
        (prefs[url] ??= {})['enabled'] = profileIds.contains(p.id);
      }
      await _storage.setArchiveSourcePrefsJson(jsonEncode(prefs),
          viewerId: p.id);
    }
    return profiles
        .where((p) => !p.isRestricted)
        .every((p) => profileIds.contains(p.id));
  }

  Future<List<ArchiveSource>> _forProfiles(
      List<ArchiveSource> added, Set<String>? profileIds) async {
    if (profileIds == null || added.isEmpty) return added;
    final everyone = await _writeSourceProfiles(
        {for (final s in added) s.manifestUrl}, profileIds);
    return [for (final s in added) s.copyWith(enabled: everyone)];
  }

  Future<void> _setSourcePref(
      ArchiveSource source, String field, bool value) async {
    final prefs = {
      for (final e in _sourcePrefs().entries) e.key: {...e.value},
    };
    (prefs[source.manifestUrl] ??= {})[field] = value;
    await _storage.setArchiveSourcePrefsJson(jsonEncode(prefs));
    _notify();
  }

  List<ArchiveSource> get _storedSources {
    final raw = _storage.getArchiveSourcesJson();
    if (raw == null) return const [];
    try {
      return [
        for (final j in jsonDecode(raw) as List)
          if (ArchiveSource.fromJson(Map<String, dynamic>.from(j as Map))
              case final s)

            s.tracker == null
                ? s
                : s.copyWith(catalogs: TrackerApi.catalogsFor(s.tracker!.kind)),
      ];
    } catch (_) {
      return const [];
    }
  }

  ArchiveSource? get musicServer {
    ArchiveSource? found;
    for (final s in sources) {
      if (s.enabled && s.isMusicServer) found = s;
    }
    return found;
  }

  List<ArchiveSource> get enabledSources {

    final list = sources.where((s) => s.enabled && !s.isMusicServer).toList();

    if (_digitalOn(list)) list.insert(0, HubDigitalReleases.source);
    return list;
  }

  Future<List<ArchiveMeta>> whatsNew(ArchiveType type) async {
    if (type != ArchiveType.movie && type != ArchiveType.series) {
      return const [];
    }
    final enabled = enabledSources;
    if (enabled.isEmpty || !HubDigitalReleases.isSource(enabled.first)) {
      return const [];
    }
    try {
      return await _digital.fetch(type, tmdbKey: _storage.getTmdbApiKey());
    } catch (e) {
      debugPrint('HubDigital: ${type.wire} unavailable ($e)');
      final source = enabled.first;
      for (final c in source.catalogs) {
        if (c.type == type) return _items[_rowKey(source, c)] ?? const [];
      }
      return const [];
    }
  }

  ArchiveSource? get whatsNewSource {
    final enabled = enabledSources;
    return enabled.isNotEmpty && HubDigitalReleases.isSource(enabled.first)
        ? enabled.first
        : null;
  }

  bool _digitalOn(List<ArchiveSource> enabled) =>
      HubDigitalReleases.available &&
      whatsNewOn &&
      !isKidsProfile &&
      ((iptvStreams != null && iptvSources) ||
          enabled.any((s) => appStoreBuild
              ? s.server != null &&
                  !s.underOther &&
                  s.catalogs.any((c) =>
                      c.type == ArchiveType.movie ||
                      c.type == ArchiveType.series)
              : s.streamOnly || s.supportsImdb('stream', 'movie')));

  bool get showCinemetaCatalog => _storage.getArchiveCinemetaCatalog();

  bool get whatsNewOn => _storage.getHubWhatsNewRow();

  Future<void> setWhatsNewOn(bool on) async {
    await _storage.setHubWhatsNewRow(on);
    _notify();
    if (on) await refresh();
  }

  Future<void> setShowCinemetaCatalog(bool on) async {
    await _storage.setArchiveCinemetaCatalog(on);
    _search.clear();
    _genre.clear();
    _newest.clear();
    _notify();
    if (on) await refresh();
  }

  bool _showCatalogs(ArchiveSource source) =>
      !source.isLiveTv &&
      (!source.streamOnly ||

          (!kAppStoreBinary &&
              (showCinemetaCatalog ||
                  source.catalogProviderUrl !=
                      ArchiveCatalogProvider.baseUrl)));

  List<ArchiveSource> get liveTvSources =>
      enabledSources.where((s) => s.isLiveTv).toList();

  bool get hasLiveTv => enabledSources.any((s) => s.isLiveTv);

  Future<void> setLiveTv(ArchiveSource source, bool on) => _saveSources([
        for (final s in _storedSources)
          s.manifestUrl == source.manifestUrl
              ? s.copyWith(liveTvChoice: on)
              : s,
      ]);

  Future<List<ArchiveMeta>> liveCatalog(
          ArchiveSource source, ArchiveCatalog catalog) =>
      _page(source, catalog);

  final Map<String, (ArchiveSource, ArchiveMeta)> _liveById = {};

  Channel liveChannelFor(ArchiveSource source, ArchiveMeta meta,
      {String group = ''}) {
    final hash = sha1.convert(utf8.encode(meta.id)).toString().substring(0, 16);
    final rawId = 'hublive_${source.key}_$hash';
    final channel = Channel(
      id: '$playlistId::$rawId',
      rawId: rawId,
      playlistId: playlistId,
      name: meta.name,
      group: group,
      url: '',
      logoUrl: meta.logoUrl ?? meta.posterUrl,
      posterUrl: meta.posterUrl,
      backdropUrl: meta.backgroundUrl,
      transientPlayback: true,
    );
    _liveById[channel.id] = (source, meta);
    return channel;
  }

  Future<List<ArchiveStreamOption>> liveStreams(String channelId) async {
    final entry = _liveById[channelId];
    if (entry == null) return const [];
    return [
      for (final o in await streams(entry.$1, entry.$2))
        if (o.stream.url.isNotEmpty && o.stream.ytId == null) o
    ];
  }

  static Future<Channel> withLiveStream(
      Channel channel, ArchiveStreamOption option) async {
    final link = await resolveLink(option.stream.url,
        headers: option.stream.requestHeaders);
    return channel.copyWith(
        url: link.url,
        httpHeaders:
            link.headers.isEmpty ? option.stream.requestHeaders : link.headers);
  }

  Future<Channel?> resolveLive(Channel channel) async {
    final options = await liveStreams(channel.id);
    if (options.isEmpty) return null;
    return withLiveStream(channel, options.first);
  }

  Future<void> _saveSources(List<ArchiveSource> list) async {

    final added = isKidsProfile
        ? {for (final s in list) s.manifestUrl}
            .difference({for (final s in _storedSources) s.manifestUrl})
        : const <String>{};
    await _storage
        .setArchiveSourcesJson(jsonEncode([for (final s in list) s.toJson()]));
    if (added.isNotEmpty) {
      final prefs = {
        for (final e in _sourcePrefs().entries) e.key: {...e.value},
      };
      for (final url in added) {

        (prefs[url] ??= {}).putIfAbsent('enabled', () => true);
      }
      await _storage.setArchiveSourcePrefsJson(jsonEncode(prefs));
    }
    _notify();
  }

  Future<void> _recheckCustomSources({bool all = false}) async {
    for (final s in sources) {
      if (all && s.enabled && s.server != null && !s.isMusicServer) {
        await _refreshLibraries(s);
      }
      if (!s.enabled || s.server != null || s.tracker != null) continue;
      if (!all &&
          (s.streamOnly ||
              s.catalogs.isEmpty ||
              !s.catalogs.any((c) => c.wireType != null))) {
        continue;
      }
      await _refreshManifest(s);
    }
  }

  Future<void> _refreshLibraries(ArchiveSource s) async {
    try {
      final fresh =
          await _servers.libraries(s).timeout(const Duration(seconds: 15));
      if (fresh.isEmpty) return;
      final current = _storedSources;
      final index = current.indexWhere((p) => p.manifestUrl == s.manifestUrl);
      if (index < 0) return;
      final saved = current[index];
      final updated = saved.copyWith(catalogs: fresh);
      if (jsonEncode(updated.toJson()) != jsonEncode(saved.toJson())) {
        current[index] = updated;
        await _saveSources(current);
      }
      debugPrint('ArchiveLibraries: source=${s.key} '
          'libraries=${fresh.length} '
          'addon=${fresh.where((c) => c.addonCatalogId != null).length}');
    } catch (e) {
      debugPrint('ArchiveLibraries: source=${s.key} '
          'failed=${e.runtimeType}; keeping saved libraries');
    }
  }

  Future<void> _refreshManifest(ArchiveSource s) async {
    try {
      final fresh = await _api
          .fetchManifest(s.manifestUrl)
          .timeout(const Duration(seconds: 10));

      final current = _storedSources;
      final index = current.indexWhere((p) => p.manifestUrl == s.manifestUrl);
      if (index < 0) return;
      final saved = current[index];
      current[index] = fresh.copyWith(
          enabled: saved.enabled,
          otherChoice: saved.otherChoice,
          liveTvChoice: saved.liveTvChoice);
      if (jsonEncode(current[index].toJson()) != jsonEncode(saved.toJson())) {
        await _saveSources(current);
      }
      debugPrint('ArchiveManifest: source=${s.key} '
          'catalogs=${fresh.catalogs.length} '
          'custom=${fresh.catalogs.where((c) => c.wireType != null).length} '
          'genres=${fresh.catalogs.expand((c) => c.genres).toSet().length} checked');
    } catch (e) {
      debugPrint('ArchiveManifest: source=${s.key} '
          'failed=${e.runtimeType}; keeping saved catalogs');
    }
  }

  final Map<String, Future<void>> _searchManifestChecks = {};

  Future<void> _upgradeSearchCatalogs(bool other) async {
    final pending = enabledSources
        .where((s) =>
            !s.searchCatalogsChecked &&
            s.server == null &&
            s.tracker == null &&
            s.underOther == other &&
            _showCatalogs(s))
        .toList();
    Future<void> worker() async {
      while (pending.isNotEmpty && !_disposed) {
        final source = pending.removeAt(0);
        await _searchManifestChecks.putIfAbsent(
            source.key, () => _refreshManifest(source));
      }
    }

    await Future.wait([worker(), worker(), worker()]);
  }

  Future<ArchiveSource> checkSource(String link) => _api.fetchManifest(link);

  Future<List<ArchiveSource>> addCheckedSources(List<ArchiveSource> found,
      {Set<String>? profiles}) async {
    final list = _storedSources;
    final have = {for (final s in list) s.manifestUrl};
    final added = await _forProfiles([
      for (final s in found)
        if (have.add(s.manifestUrl)) s,
    ], profiles);
    if (added.isEmpty) return added;
    await _saveSources([...list, ...added]);
    unawaited(refresh(force: true));
    return added;
  }

  bool hasSource(String link) {
    final url = ArchiveApiService.normalizeManifestUrl(link);
    return sources.any((s) => s.manifestUrl == url);
  }

  Future<ArchiveSource> addSource(String link, {Set<String>? profiles}) async {
    final fetched = await _api.fetchManifest(link);
    final list = _storedSources;
    if (list.any((s) => s.manifestUrl == fetched.manifestUrl)) {
      throw StateError('already added');
    }
    final source = (await _forProfiles([fetched], profiles)).single;
    await _saveSources([...list, source]);
    unawaited(refresh(force: true));
    return source;
  }

  Future<ArchiveSource> addMediaServer(
      String address, String userName, String password) async {
    final source = await _servers.connect(address, userName, password);
    return _addServerSource(source);
  }

  Future<ArchiveSource> addPlexServer(
      PlexServer server, String deviceId) async {
    final source = await _servers.connectPlex(server, deviceId);
    return _addServerSource(source);
  }

  Future<ArchiveSource> addSiloServer(ArchiveSource source) =>
      _addServerSource(source);

  Future<SiloPlay> startSiloPlayback(ArchiveSource source, String link) =>
      _servers.silo.startPlayback(source, link);

  Future<ArchiveSource> _addServerSource(ArchiveSource source) async {
    final list = _storedSources;
    final at = list.indexWhere((s) => s.key == source.key);
    if (at >= 0) {
      source = source.copyWith(
          enabled: list[at].enabled,
          otherChoice: list[at].otherChoice,
          liveTvChoice: list[at].liveTvChoice);
    }
    await _saveSources(at < 0
        ? [...list, source]
        : [for (var i = 0; i < list.length; i++) i == at ? source : list[i]]);
    unawaited(refresh(force: true));
    return source;
  }

  Future<void> setUnderOther(ArchiveSource source, bool on) =>
      _setSourcePref(source, 'other', on);

  Future<void> setEnabled(ArchiveSource source, bool on) =>
      _setSourcePref(source, 'enabled', on);

  Future<void> removeSource(ArchiveSource source) async {
    await _saveSources(_storedSources
        .where((s) => s.manifestUrl != source.manifestUrl)
        .toList());
    _items.removeWhere((k, _) => k.startsWith('${source.key}|'));
    await _cache.deleteSource(source.key);
    _notify();
  }

  Future<void> clearAll() async {
    await _saveSources(const []);
    _items.clear();
    await _cache.clear();
    _notify();
  }

  static String _rowKey(ArchiveSource s, ArchiveCatalog c) =>
      '${s.key}|${c.wire}|${c.slug}';

  List<(ArchiveSource, ArchiveCatalog)> _catalogs(ArchiveType type,
      {bool filtered = true,
      bool? underOther,
      bool includeSearchOnly = false}) {
    final other = underOther ?? _genre[type] == otherGenre;
    final newest = filtered && !other && _newest.contains(type);

    final genre = filtered && !other && !newest ? _genre[type] : null;
    final year = DateTime.now().year;
    final shown = <String>{};
    return [
      for (final s in enabledSources)
        if (_showCatalogs(s))
          for (final base in s.catalogs)
            if (base.type == type &&
                !base.homeHidden &&
                s.underOther == other &&
                (includeSearchOnly || !base.searchOnly))
              if ((newest
                      ? _newestOf(base, year)
                      : genre == null
                          ? base
                          : base.withGenre(genre))
                  case final c?)
                if (!s.streamOnly ||
                    shown.add('${s.catalogBaseUrl}|${c.wire}|${c.slug}'))
                  (s, c),
    ];
  }

  final Set<ArchiveType> _newest = {};

  bool newest(ArchiveType type) => _newest.contains(type);

  static ArchiveCatalog? _newestOf(ArchiveCatalog base, int year) {
    final y = '$year';
    if (base.id == 'year' && base.extra['genre'] == y) return base;
    if (base.searchOnly ||
        base.extra.containsKey('genre') ||
        !base.id.toLowerCase().contains('year') ||
        !base.years.contains(y)) {
      return null;
    }
    return ArchiveCatalog(
        type: base.type,
        id: base.id,
        name: 'New',
        extra: {...base.extra, 'genre': y},
        genres: base.genres,
        years: base.years,
        wireType: base.wireType,
        requestType: base.requestType);
  }

  bool canNewest(ArchiveType type) {
    final year = DateTime.now().year;
    for (final s in enabledSources) {
      if (!_showCatalogs(s) || s.underOther) continue;
      for (final c in s.catalogs) {
        if (c.homeHidden) continue;
        if (c.type == type && _newestOf(c, year) != null) return true;
      }
    }
    return false;
  }

  Future<void> setNewest(ArchiveType type, bool on) async {
    if (_newest.contains(type) == on) return;
    if (on) {
      _newest.add(type);
    } else {
      _newest.remove(type);
    }
    _notify();
    if (!on) return;
    for (final (s, c) in _catalogs(type)) {
      final key = _rowKey(s, c);
      if (_items.containsKey(key)) continue;
      try {
        _items[key] = await _cache.read(s.key, c);
      } catch (e) {
        debugPrint('ArchiveService: cache read failed: ${e.runtimeType}');
      }
    }
    _notify();
    await refresh();
  }

  List<ArchiveMeta> _inGenre(ArchiveType type, List<ArchiveMeta> items) {
    final genre = _genre[type];
    if (genre == null || genre == otherGenre || !_newest.contains(type)) {
      return items;
    }
    final want = genre.toLowerCase();
    return [
      for (final m in items)
        if (m.genres.any((g) => g.toLowerCase() == want)) m,
    ];
  }

  final Map<ArchiveType, String> _genre = {};

  static const otherGenre = '\u0001other';

  String? genre(ArchiveType type) => _genre[type];

  List<String> genres(ArchiveType type) {
    final regular = <String>{};
    var other = false;
    for (final s in enabledSources) {
      if (!_showCatalogs(s)) continue;
      for (final c in s.catalogs) {
        if (c.type != type) continue;
        if (s.underOther) {
          other = true;
        } else if (!c.searchOnly) {
          regular.addAll(c.genres);
        }
      }
    }
    return [...regular, if (other) otherGenre];
  }

  Future<void> setGenre(ArchiveType type, String? genre) async {
    if (_genre[type] == genre) return;
    if (genre == null) {
      _genre.remove(type);
    } else {
      _genre[type] = genre;
    }
    _notify();
    if (genre == null) return;
    for (final (s, c) in _catalogs(type)) {
      final key = _rowKey(s, c);
      if (_items.containsKey(key)) continue;
      try {
        _items[key] = await _cache.read(s.key, c);
      } catch (e) {
        debugPrint('ArchiveService: cache read failed: ${e.runtimeType}');
      }
    }
    _notify();
    await refresh();
  }

  final Map<ArchiveType, (String, List<ArchiveRow>)> _search = {};
  final Map<ArchiveType, int> _searchGeneration = {};
  final Map<ArchiveType, Set<String>> _focusedSearchRows = {};
  void retainSearchFocus(ArchiveRow row) {
    if (row.isSearch) {
      (_focusedSearchRows[row.catalog.type] ??= {}).add(row.key);
    }
  }

  final Set<ArchiveType> _searchingTypes = {};
  final Map<ArchiveType, Map<String, ArchiveSourceStatus>> _searchStates = {};
  final Map<ArchiveType, Map<String, String>> _searchNames = {};
  final Map<ArchiveType, String> _selectedSearchSource = {};
  bool get searching => _searchingTypes.isNotEmpty;
  String? searchQuery(ArchiveType type) => _search[type]?.$1;
  Map<String, ArchiveSourceStatus> searchStates(ArchiveType type) =>
      _searchStates[type] ?? const {};
  Map<String, String> searchSourceNames(ArchiveType type) =>
      _searchNames[type] ?? const {};
  String? selectedSearchSource(ArchiveType type) => _selectedSearchSource[type];
  void selectSearchSource(ArchiveType type, String? key) {
    key == null
        ? _selectedSearchSource.remove(type)
        : _selectedSearchSource[type] = key;
    _notify();
  }

  Future<void> search(ArchiveType type, String query) async {
    _ensureViewerState();
    final q = query.trim();
    if (q.isEmpty) return clearSearch(type);
    final viewer = _storage.viewerGeneration;
    final generation = (_searchGeneration[type] ?? 0) + 1;
    _searchGeneration[type] = generation;
    _focusedSearchRows.remove(type);
    bool current() =>
        !_disposed &&
        viewer == _storage.viewerGeneration &&
        _searchGeneration[type] == generation;
    unawaited(_rememberSearch(type, q));
    _searchingTypes.add(type);
    _search[type] = (q, const []);
    _searchStates[type] = {};
    _searchNames[type] = {};
    _selectedSearchSource.remove(type);
    _notify();
    try {
      await searchRows(type, q, isCurrent: current,
          onStatus: (key, name, status) {
        if (!current()) return;
        _searchStates[type]![key] = status;
        _searchNames[type]![key] = name;
        _notify();
      }, onRows: (incoming) {
        if (!current()) return;

        final existing = {for (final row in _search[type]!.$2) row.key: row};
        for (final row in incoming) {
          final previous = existing[row.key];
          if (previous == null ||
              !(_focusedSearchRows[type]?.contains(row.key) ?? false)) {
            existing[row.key] = row;
            continue;
          }
          final updated = {for (final meta in row.items) meta.id: meta};
          final stable = <ArchiveMeta>[
            for (final meta in previous.items) updated.remove(meta.id) ?? meta,
            ...updated.values,
          ];
          existing[row.key] = ArchiveRow(
              source: row.source,
              catalog: row.catalog,
              items: stable,
              searchQuery: row.searchQuery,
              sourceLabel: row.sourceLabel);
        }
        _search[type] = (q, existing.values.toList());
        _notify();
      });
    } finally {
      if (current()) {
        _searchingTypes.remove(type);
        _notify();
      }
    }
  }

  Future<(ArchiveSource, ArchiveMeta)?> findTitle(String name) async {
    for (final type in ArchiveType.values) {
      for (final row in await searchRows(type, name, underOther: false)) {
        if (row.items.isNotEmpty) return (row.source, row.items.first);
      }
    }
    return null;
  }

  Future<List<ArchiveRow>> searchRows(ArchiveType type, String q,
      {bool? underOther,
      void Function(List<ArchiveRow>)? onRows,
      void Function(String, String, ArchiveSourceStatus)? onStatus,
      bool Function()? isCurrent}) async {
    final search = TitleSearch(q);
    final viewer = _storage.viewerGeneration;
    bool current() =>
        !_disposed &&
        viewer == _storage.viewerGeneration &&
        (isCurrent?.call() ?? true);
    if (search.isEmpty || !current()) return const [];
    await _upgradeSearchCatalogs(underOther ?? _genre[type] == otherGenre);
    if (!current()) return const [];
    final groups = <String, List<(ArchiveSource, ArchiveCatalog)>>{};
    for (final sc in _catalogs(type,
        filtered: false, underOther: underOther, includeSearchOnly: true)) {
      final s = sc.$1;
      groups
          .putIfAbsent(
              s.streamOnly ? s.catalogBaseUrl : s.manifestUrl, () => [])
          .add(sc);
    }
    final results = <String, ArchiveRow>{};
    final entries = groups.entries.toList();
    for (final entry in entries) {
      final source = entry.value.first.$1;
      onStatus?.call(source.key, source.name, ArchiveSourceStatus.loading);
    }
    Future<void> find(
        MapEntry<String, List<(ArchiveSource, ArchiveCatalog)>> entry) async {
      final group = entry.value;
      final found = <ArchiveMeta>[], providerMatches = <ArchiveMeta>[];
      var failed = false, succeeded = false;
      final (source, catalog) =
          group.firstWhere((sc) => sc.$2.searchable, orElse: () => group.first);
      final names = [
        if (source.streamOnly)
          for (final s in enabledSources)
            if (s.streamOnly && s.catalogBaseUrl == source.catalogBaseUrl)
              s.name
      ];
      void publish() {
        if (!current()) return;
        final items = rankSearch(q, found);
        final seen = {for (final m in items) m.id};
        items.addAll(providerMatches.where((m) => seen.add(m.id)));
        if (items.isNotEmpty) {
          results[entry.key] = ArchiveRow(
              source: source,
              catalog: catalog,
              items: items,
              searchQuery: q,
              sourceLabel: names.length > 1 ? names.join(' · ') : null);
          onRows?.call([
            for (final key in groups.keys)
              if (results[key] case final row?) row
          ]);
        }
      }

      for (final (s, c) in group) {
        if (!current()) return;
        if (!c.searchOnly) {
          final key = _rowKey(s, c);
          try {
            _items[key] ??= await _cache.read(s.key, c);
          } catch (_) {}
          found.addAll(_items[key] ?? const []);
        }
      }
      publish();
      for (final (s, c) in group) {
        if (!current()) return;
        if (!c.searchable) continue;
        final variants = search.remoteQueries(q);
        final replies = await Future.wait([
          for (final variant in variants)
            (() async {
              if (!current()) return <ArchiveMeta>[];
              try {
                final items = await _page(s, c, search: variant.text);
                succeeded = true;
                return variant.broad
                    ? items.where((m) => search.matches(m.name)).toList()
                    : items;
              } catch (_) {
                failed = true;
                return <ArchiveMeta>[];
              }
            })()
        ]);
        if (!current()) return;
        for (var i = 0; i < replies.length; i++) {
          found.addAll(replies[i]);
          if (!variants[i].broad) providerMatches.addAll(replies[i]);
        }
        publish();
      }
      if (current()) {
        onStatus?.call(
            source.key,
            names.length > 1 ? names.join(' · ') : source.name,
            results.containsKey(entry.key)
                ? ArchiveSourceStatus.ready
                : failed && !succeeded
                    ? ArchiveSourceStatus.failed
                    : ArchiveSourceStatus.empty);
      }
    }

    Future<void> worker() async {
      while (entries.isNotEmpty && current()) {
        await find(entries.removeAt(0));
      }
    }

    await Future.wait([worker(), worker(), worker()]);
    return current()
        ? [
            for (final key in groups.keys)
              if (results[key] case final row?) row
          ]
        : const [];
  }

  void clearSearch(ArchiveType type) {
    _focusedSearchRows.remove(type);
    _searchGeneration[type] = (_searchGeneration[type] ?? 0) + 1;
    _searchingTypes.remove(type);
    _searchStates.remove(type);
    _searchNames.remove(type);
    _selectedSearchSource.remove(type);
    if (_search.remove(type) != null) _notify();
  }

  bool canSearch(ArchiveType type) =>
      _catalogs(type, includeSearchOnly: true).isNotEmpty;

  static const _recentSearchMax = 8;

  Map<String, dynamic> _recentSearchMap() {
    try {
      final raw = _storage.getArchiveRecentSearchesJson();
      return raw == null
          ? {}
          : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  List<String> recentSearches(ArchiveType type) => [
        for (final q in (_recentSearchMap()[type.wire] as List? ?? const []))
          '$q',
      ];

  Future<void> _rememberSearch(ArchiveType type, String query) async {
    final lower = query.toLowerCase();
    final list = [
      query,
      ...recentSearches(type).where((q) => q.toLowerCase() != lower),
    ].take(_recentSearchMax).toList();
    await _storage.setArchiveRecentSearchesJson(
        jsonEncode({..._recentSearchMap(), type.wire: list}));
  }

  Future<void> forgetRecentSearches(ArchiveType type) async {
    await _storage.setArchiveRecentSearchesJson(
        jsonEncode({..._recentSearchMap()}..remove(type.wire)));
    _notify();
  }

  static const _favoritesMax = 200;

  String? _favoritesRaw;
  List<Map<String, dynamic>> _decodedFavorites = const [];
  List<Map<String, dynamic>> _favoriteEntries() {
    final raw = _storage.getArchiveFavoritesJson();
    if (raw != _favoritesRaw) {
      _favoritesRaw = raw;
      _decodedFavorites = _decodeEntries(raw);
    }
    return List.of(_decodedFavorites);
  }

  String _titleIdentity(ArchiveSource source, ArchiveMeta meta) =>
      _storage.archiveMappedIdentity(
          'archive::arc_title_identity_${archiveTitleIdentity(source, meta)}');

  bool _sameTitle(
      Map<String, dynamic> e, ArchiveSource source, ArchiveMeta meta) {
    final raw = e['meta'];
    final old = raw is Map
        ? ArchiveMeta.fromJson(Map<String, dynamic>.from(raw))
        : null;
    if (old == null) return false;
    final oldSource = ArchiveSource(manifestUrl: '${e['src']}', name: '');
    if (e['src'] == source.manifestUrl &&
        old.id == meta.id &&
        old.wire == meta.wire) {
      return true;
    }
    if (source.server != null && meta.imdb == null) return false;
    return _titleIdentity(oldSource, old) == _titleIdentity(source, meta);
  }

  String? _favIndexRaw;
  int _favIndexRevision = -1, _favIndexViewer = -1;
  Set<String> _favExact = const {}, _favIdentities = const {};

  static String _exactFavKey(String src, ArchiveMeta meta) =>
      '$src|${meta.id}|${meta.wire}';

  void _ensureFavoriteIndex() {
    final raw = _storage.getArchiveFavoritesJson();
    final revision = _storage.archiveIdentityRevision;
    final viewer = _storage.viewerGeneration;
    if (raw == _favIndexRaw &&
        revision == _favIndexRevision &&
        viewer == _favIndexViewer) {
      return;
    }
    final exact = <String>{}, identities = <String>{};
    for (final e in _decodeEntries(raw)) {
      final m = e['meta'];
      final old =
          m is Map ? ArchiveMeta.fromJson(Map<String, dynamic>.from(m)) : null;
      if (old == null) continue;
      final src = '${e['src']}';
      exact.add(_exactFavKey(src, old));
      identities
          .add(_titleIdentity(ArchiveSource(manifestUrl: src, name: ''), old));
    }
    _favIndexRaw = raw;
    _favIndexRevision = revision;
    _favIndexViewer = viewer;
    _favExact = exact;
    _favIdentities = identities;
  }

  bool isFavorite(ArchiveSource source, ArchiveMeta meta) {
    _ensureFavoriteIndex();
    if (_favExact.contains(_exactFavKey(source.manifestUrl, meta))) {
      return true;
    }
    if (source.server != null && meta.imdb == null) return false;
    return _favIdentities.contains(_titleIdentity(source, meta));
  }

  Future<bool> toggleFavorite(ArchiveSource source, ArchiveMeta meta) async {
    registerIdentity(source, meta);
    final entries = _favoriteEntries();
    final had = entries.any((e) => _sameTitle(e, source, meta));
    final next = had
        ? entries.where((e) => !_sameTitle(e, source, meta)).toList()
        : [
            {'src': source.manifestUrl, 'meta': meta.toJson()},
            ...entries,
          ].take(_favoritesMax).toList();
    await _storage
        .setArchiveFavoritesJson(next.isEmpty ? null : jsonEncode(next));
    _notify();
    return !had;
  }

  static const _historyMax = 40;

  String? _historyRaw;
  List<Map<String, dynamic>> _decodedHistory = [];
  final Expando<ArchiveMeta> _historyMetas = Expando();
  List<Map<String, dynamic>> _historyEntries() {
    final raw = _storage.getArchiveHistoryJson();
    if (raw != _historyRaw) {
      _historyRaw = raw;
      _decodedHistory = _decodeEntries(raw);
    }
    return List.of(_decodedHistory);
  }

  ArchiveMeta? _historyMeta(Map entry) {
    final raw = entry['meta'];
    if (raw is! Map) return null;
    return _historyMetas[raw] ??=
        ArchiveMeta.fromJson(Map<String, dynamic>.from(raw));
  }

  static List<Map<String, dynamic>> _decodeEntries(String? raw) {
    try {
      if (raw == null) return [];
      return [
        for (final e in jsonDecode(raw) as List)
          if (e is Map) Map<String, dynamic>.from(e),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> recordWatched(ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode}) async {
    registerIdentity(source, meta, episode: episode);
    final entries = [
      {
        'src': source.manifestUrl,
        'meta': meta.toJson(includeVideos: true),
        'detailAt': DateTime.now().toIso8601String(),
        if (episode != null) 'lastVideo': episode.toJson()
      },
      ..._historyEntries().where((e) => !_sameTitle(e, source, meta)),
    ].take(_historyMax).toList();
    await _storage.setArchiveHistoryJson(jsonEncode(entries));
    debugPrint('ArchiveHistory: record title=${_logHash(meta.id)} '
        'type=${meta.type.wire} src=${_logHash(source.manifestUrl)} '
        'known=${enabledSources.any((s) => s.manifestUrl == source.manifestUrl)} '
        'other=${source.underOther} entries=${entries.length}');
    _notify();
  }

  static String _logHash(String value) =>
      sha256.convert(utf8.encode(value)).toString().substring(0, 10);

  String? _historyTrace;

  void _traceHistory(ArchiveType type, List<Map<String, dynamic>> entries,
      Map<String, ArchiveSource> byUrl) {
    final parts = <String>[];
    final seen = <String>{};
    for (final e in entries) {
      final source = _historySource(byUrl, e['src']);
      final m = e['meta'];
      final meta = m is Map ? _historyMeta(e) : null;
      final id = _logHash('${meta?.id ?? e['meta']}');
      final why = source == null
          ? 'unknownSrc:${_logHash('${e['src']}')}'
          : meta == null
              ? 'badMeta'
              : meta.type != type
                  ? null
                  : !seen.add(_titleIdentity(source, meta))
                      ? 'dupIdentity'
                      : source.underOther != (_genre[type] == otherGenre)
                          ? 'other'
                          : 'shown';
      if (why != null) parts.add('$id=$why');
    }
    final line = 'ArchiveHistory: ${type.wire} ${parts.join(' ')}';
    if (line == _historyTrace) return;
    _historyTrace = line;
    debugPrint(line);
  }

  void historyChanged() => _notify();

  Future<void> removeFromHistory(ArchiveSource source, ArchiveMeta meta) async {
    final entries =
        _historyEntries().where((e) => !_sameTitle(e, source, meta)).toList();
    await _storage
        .setArchiveHistoryJson(entries.isEmpty ? null : jsonEncode(entries));
    _notify();
  }

  Future<int> clearHistory() async {
    final count = _historyEntries().length;
    await _storage.setArchiveHistoryJson(null);
    _notify();
    return count;
  }

  final Expando<Set<String>> _registeredMetas = Expando();
  void registerIdentity(ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode}) {
    final identity = archiveTitleIdentity(source, meta);
    if (!identity.startsWith('${meta.type.wire}:')) return;

    final listed =
        episode == null || meta.videos.any((v) => v.id == episode.id);
    final scope = '${_storage.viewerGeneration}|${source.key}|'
        '${listed ? '' : episode.id}';
    final registered = _registeredMetas[meta] ??= <String>{};
    if (!registered.add(scope)) return;
    final tmdb = meta.wireType == null &&
            source.server == null &&
            meta.imdb != null &&
            RegExp(r'^tmdb:\d+$').hasMatch(meta.id)
        ? '${meta.type.wire}:${meta.id}'
        : null;
    final aliases = <String, String>{
      if (tmdb != null)
        '$playlistId::arc_title_identity_$tmdb':
            '$playlistId::arc_title_identity_$identity',
    };
    void alias(String id, bool episode, String suffix) {
      final canonical =
          '$playlistId::arc_${episode ? 'ep' : 'vod'}_identity_$identity$suffix';
      if (tmdb != null) {
        aliases['$playlistId::arc_${episode ? 'ep' : 'vod'}_identity_$tmdb$suffix'] =
            canonical;
      }
      aliases[channelId(source, id, episode: episode)] = canonical;
    }

    if (meta.type == ArchiveType.movie) {
      alias(meta.id, false, '');
    } else {
      for (final v in [...meta.videos, if (!listed) episode]) {
        alias(v.id, true, ':${v.season}:${v.episode}');
      }
    }
    unawaited(
        _storage.registerArchiveIdentities(aliases).catchError((Object error) {
      registered.remove(scope);
      debugPrint('ArchiveIdentity: failed=${error.runtimeType}');
    }));
  }

  ArchiveSource? _historySource(Map<String, ArchiveSource> byUrl, Object? src) {
    if (src is! String) return null;
    final exact = byUrl[src];
    if (exact != null) return exact;
    final host = Uri.tryParse(src)?.host ?? '';
    if (host.isEmpty) return null;
    final same = byUrl.values
        .where((s) =>
            s.server == null && Uri.tryParse(s.manifestUrl)?.host == host)
        .toList();
    return same.length == 1 ? same.single : null;
  }

  List<ArchiveContinueItem> continueWatching(ArchiveType type,
      {bool upcoming = false, DateTime? now}) {
    final byUrl = {for (final s in enabledSources) s.manifestUrl: s};
    final seen = <String>{};
    final result = <ArchiveContinueItem>[];
    for (final entry in _historyEntries()) {
      final source = _historySource(byUrl, entry['src']);
      final raw = entry['meta'];
      if (source == null || source.underOther || raw is! Map) continue;
      final meta = _historyMeta(entry);
      if (meta == null ||
          meta.type != type ||
          !seen.add(_titleIdentity(source, meta))) {
        continue;
      }
      registerIdentity(source, meta);
      if (type == ArchiveType.movie) {
        final id = channelId(source, meta.id, episode: false);
        if (!upcoming && !_storage.isFullyWatched(id)) {
          result.add(ArchiveContinueItem(
              source: source,
              meta: meta,
              resume: _storage.getLastPosition(id) > 0,
              progress: _storage.getWatchedFraction(id)));
        }
        continue;
      }
      final videos =
          meta.videos.where((v) => v.season > 0 && v.episode > 0).toList();
      if (videos.isEmpty) {
        if (!upcoming) {
          result.add(ArchiveContinueItem(source: source, meta: meta));
        }
        continue;
      }
      int position(ArchiveVideo v) =>
          _storage.getLastPosition(channelId(source, v.id, episode: true));
      bool finished(ArchiveVideo v) =>
          _storage.isFullyWatched(channelId(source, v.id, episode: true));
      final last = entry['lastVideo'] is Map
          ? ArchiveVideo.fromJson(Map<String, dynamic>.from(entry['lastVideo']))
          : null;
      ArchiveVideo? chosen;
      if (last != null) {
        chosen =
            videos.where((v) => v.id == last.id && !finished(v)).firstOrNull;
      }
      chosen ??=
          videos.where((v) => position(v) > 0 && !finished(v)).lastOrNull;
      final lastFinished = videos.lastIndexWhere(finished);
      chosen ??=
          videos.skip(lastFinished + 1).where((v) => !finished(v)).firstOrNull;
      if (chosen == null) continue;
      final date = DateTime.tryParse(chosen.released ?? '');
      final future = date != null && date.isAfter(now ?? DateTime.now());
      if (future != upcoming) continue;
      final id = channelId(source, chosen.id, episode: true);
      result.add(ArchiveContinueItem(
          source: source,
          meta: meta,
          episode: chosen,
          resume: position(chosen) > 0,
          progress: _storage.getWatchedFraction(id),
          upcoming: future));
    }
    return result;
  }

  final Set<String> _historyHydrated = {};
  Future<void> refreshHistoryDetails({VoidCallback? onProgress}) async {
    final generation = _storage.viewerGeneration;
    final byUrl = {for (final s in enabledSources) s.manifestUrl: s};
    final pending = _historyEntries()
        .where((e) =>
            e['meta'] is Map &&
            e['meta']['type'] == 'series' &&
            byUrl.containsKey(e['src']))
        .toList();
    Future<void> worker() async {
      while (pending.isNotEmpty &&
          generation == _storage.viewerGeneration &&
          !_disposed) {
        final entry = pending.removeAt(0);
        final source = byUrl[entry['src']]!;
        final preview =
            ArchiveMeta.fromJson(Map<String, dynamic>.from(entry['meta']));
        if (preview == null) continue;
        final key = '$generation|${source.key}|${preview.id}';
        if (!_historyHydrated.add(key)) continue;
        final at = DateTime.tryParse('${entry['detailAt'] ?? ''}');
        if (preview.videos.isNotEmpty &&
            at != null &&
            DateTime.now().difference(at) < const Duration(hours: 12)) {
          continue;
        }
        try {
          final full = await meta(source, preview);
          if (generation != _storage.viewerGeneration || _disposed) return;
          if (full == null || full.videos.isEmpty) continue;
          final current = _historyEntries();
          final index =
              current.indexWhere((e) => _sameTitle(e, source, preview));
          if (index < 0 || current[index]['src'] != source.manifestUrl) {
            continue;
          }
          current[index] = {
            ...current[index],
            'meta': full.toJson(includeVideos: true),
            'detailAt': DateTime.now().toIso8601String()
          };
          registerIdentity(source, full);
          await _storage.setArchiveHistoryJson(jsonEncode(current));
          _notify();
          onProgress?.call();
        } catch (_) {}
      }
    }

    await Future.wait([worker(), worker()]);
  }

  ArchiveRow? _continueRow(ArchiveType type, {bool upcoming = false}) {
    final items = continueWatching(type, upcoming: upcoming);
    if (items.isEmpty) return null;
    return ArchiveRow(
        source: items.first.source,
        catalog: ArchiveCatalog(
            type: type,
            id: upcoming ? 'upcoming' : 'continue',
            name: upcoming ? 'Upcoming episodes' : 'Continue watching'),
        items: [for (final item in items) item.meta],
        itemSources: [for (final item in items) item.source],
        continuations: items,
        upcoming: upcoming);
  }

  List<({ArchiveSource source, ArchiveMeta meta})> recentlyWatched() {
    final byUrl = {for (final s in enabledSources) s.manifestUrl: s};
    return [
      for (final e in _historyEntries())
        if (_historySource(byUrl, e['src']) case final source?
            when !source.underOther)
          if (e['meta'] is Map)
            if (_historyMeta(e) case final meta?) (source: source, meta: meta),
    ];
  }

  ArchiveRow? _historyRow(ArchiveType type) {
    final entries = _historyEntries();
    _traceHistory(
        type, entries, {for (final s in enabledSources) s.manifestUrl: s});
    return _savedRow(type, entries,
        ArchiveCatalog(type: type, id: 'history', name: 'Recently watched'));
  }

  ArchiveRow? _favoritesRow(ArchiveType type) => _savedRow(
      type,
      _favoriteEntries(),
      ArchiveCatalog(type: type, id: 'favorites', name: 'Favourites'),
      favorites: true);

  ArchiveRow? _savedRow(ArchiveType type, List<Map<String, dynamic>> entries,
      ArchiveCatalog catalog,
      {bool favorites = false}) {
    final byUrl = {for (final s in enabledSources) s.manifestUrl: s};
    final items = <ArchiveMeta>[];
    final sources = <ArchiveSource>[];
    final seen = <String>{};
    for (final e in entries) {
      final source = _historySource(byUrl, e['src']);
      final m = e['meta'];
      if (source == null || m is! Map) continue;

      final meta = _historyMeta(e);
      if (meta == null ||
          meta.type != type ||
          !seen.add(_titleIdentity(source, meta))) {
        continue;
      }

      if (source.underOther != (_genre[type] == otherGenre)) continue;
      items.add(meta);
      sources.add(source);
    }
    if (items.isEmpty) return null;
    return ArchiveRow(
      source: sources.first,
      catalog: catalog,
      items: items,
      itemSources: sources,
      isFavorites: favorites,
    );
  }

  static List<ArchiveMeta> rankSearch(
      String query, Iterable<ArchiveMeta> items) {
    final search = TitleSearch(query);
    if (search.isEmpty) return [];
    final ranked = <int, List<ArchiveMeta>>{};
    final seen = <String>{};
    for (final m in items) {
      final rank = search.rank(m.name);
      if (rank != null && seen.add(m.id)) {
        ranked.putIfAbsent(rank, () => []).add(m);
      }
    }
    return [for (var rank = 0; rank <= 3; rank++) ...?ranked[rank]];
  }

  Map<String, dynamic> get rowPreferences {
    try {
      return Map<String, dynamic>.from(
          jsonDecode(_storage.getArchiveOptionsJson('rows') ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  bool rowHidden(String key) =>
      (rowPreferences['hidden'] as List? ?? const []).contains(key);
  bool rowPinned(String key) =>
      (rowPreferences['pinned'] as List? ?? const []).contains(key);
  Future<void> setRowFlag(String key, String flag, bool value) async {
    final prefs = rowPreferences;
    final values = Set<String>.from(prefs[flag] as List? ?? const []);
    value ? values.add(key) : values.remove(key);
    prefs[flag] = values.toList();
    await _storage.setArchiveOptionsJson('rows', jsonEncode(prefs));
    _notify();
  }

  Future<void> renameRow(String key, String title) async {
    final prefs = rowPreferences;
    final titles =
        Map<String, dynamic>.from(prefs['titles'] as Map? ?? const {});
    title.trim().isEmpty ? titles.remove(key) : titles[key] = title.trim();
    prefs['titles'] = titles;
    await _storage.setArchiveOptionsJson('rows', jsonEncode(prefs));
    _notify();
  }

  Future<void> moveRow(ArchiveType type, String key, int direction) async {
    final all = rows(type, includeHidden: true)
        .where((r) => !r.isSearch && r.continuations == null)
        .map((r) => r.key)
        .toList();
    final index = all.indexOf(key), target = all.indexOf(key) + direction;
    if (index < 0 || target < 0 || target >= all.length) return;
    all.insert(target, all.removeAt(index));
    final prefs = rowPreferences;
    final previous = List<String>.from(prefs['order'] as List? ?? const []);
    prefs['order'] = [...all, ...previous.where((k) => !all.contains(k))];
    await _storage.setArchiveOptionsJson('rows', jsonEncode(prefs));
    _notify();
  }

  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) {
    _ensureViewerState();
    final prefs = rowPreferences;
    final titles = prefs['titles'] as Map? ?? const {};
    final hidden = prefs['hidden'] as List? ?? const [];
    final pinned = prefs['pinned'] as List? ?? const [];
    final order = prefs['order'] as List? ?? const [];
    final rawRows = <ArchiveRow>[
      for (final row in _search[type]?.$2 ?? const <ArchiveRow>[])
        if (_selectedSearchSource[type] == null ||
            row.source.key == _selectedSearchSource[type])
          row,
      if (_continueRow(type) case final resume?) resume,
      if (_continueRow(type, upcoming: true) case final upcoming?) upcoming,
      if (_favoritesRow(type) case final favorites?) favorites,
      if (_historyRow(type) case final history?) history,
      for (final (s, c) in _catalogs(type))
        if (_items[_rowKey(s, c)] case final raw? when raw.isNotEmpty)
          if (_inGenre(type, raw) case final items when items.isNotEmpty)
            ArchiveRow(source: s, catalog: c, items: items),
    ];
    final indexed = {
      for (var i = 0; i < rawRows.length; i++) rawRows[i].key: i
    };
    int group(ArchiveRow r) => r.isSearch
        ? 0
        : r.continuations != null
            ? 1
            : pinned.contains(r.key)
                ? 2
                : 3;
    int rank(ArchiveRow r) => order.contains(r.key)
        ? order.indexOf(r.key)
        : order.length + indexed[r.key]!;
    rawRows.sort((a, b) {
      final g = group(a).compareTo(group(b));
      return g != 0 ? g : rank(a).compareTo(rank(b));
    });
    return [
      for (final row in rawRows)
        if (includeHidden || !hidden.contains(row.key))
          ArchiveRow(
              source: row.source,
              catalog: row.catalog,
              items: row.items,
              searchQuery: row.searchQuery,
              itemSources: row.itemSources,
              isFavorites: row.isFavorites,
              sourceLabel: row.sourceLabel,
              continuations: row.continuations,
              upcoming: row.upcoming,
              customTitle:
                  titles[row.key] is String ? titles[row.key] : row.customTitle)
    ];
  }

  List<String> get homeRowKeys =>
      List<String>.from(rowPreferences['home'] as List? ?? const []);

  bool rowOnHome(String key) => homeRowKeys.contains(key);

  Future<void> setRowOnHome(String key, bool on) => setRowFlag(key, 'home', on);

  static bool canShowOnHome(ArchiveRow row) =>
      !row.isSearch && row.collection == null && row.continuations == null;

  List<ArchiveRow> homeRows() {
    final keys = homeRowKeys;
    if (keys.isEmpty) return const [];
    final byKey = <String, ArchiveRow>{
      for (final type in ArchiveType.values)
        for (final row in rows(type, includeHidden: true))
          if (canShowOnHome(row)) row.key: row,
    };
    return [
      for (final key in keys)
        if (byKey[key] case final row? when row.items.isNotEmpty) row,
    ];
  }

  Map<String, dynamic> get _collectionPrefs {
    try {
      return Map<String, dynamic>.from(
          jsonDecode(_storage.getArchiveOptionsJson('collections') ?? '{}')
              as Map);
    } catch (_) {
      return {};
    }
  }

  Object? _collectionsRaw = '';
  List<HubCollection> _collectionsParsed = const [];

  List<HubCollection> get collections {
    final raw = _storage.getArchiveOptionsJson('collections');
    if (!identical(raw, _collectionsRaw)) {
      _collectionsRaw = raw;
      final list = _collectionPrefs['list'];
      _collectionsParsed = [
        for (final c in list is List ? list : const [])
          if (HubCollection.fromJson(c) case final collection?) collection,
      ];
    }
    return _collectionsParsed;
  }

  bool get collectionsHideRows => _collectionPrefs['hideRows'] != false;

  Future<void> setCollectionsHideRows(bool on) async {
    final prefs = _collectionPrefs..['hideRows'] = on;
    await _storage.setArchiveOptionsJson('collections', jsonEncode(prefs));
    _notify();
  }

  Future<void> _saveCollections(List<HubCollection> list,
      {Map<String, dynamic>? removed}) async {
    final prefs = _collectionPrefs
      ..['list'] = [for (final c in list) c.toJson()];
    if (removed != null) prefs['removed'] = removed;
    await _storage.setArchiveOptionsJson('collections', jsonEncode(prefs));
    _notify();
  }

  Future<int> importCollections(String link) async {
    final url = HubCollection.rawLink(link);
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw ArchiveApiException('Not a link');
    }
    final found =
        HubCollection.parseExport(await _api.fetchAnyJson(uri), link: url);
    if (found.isEmpty) {
      throw ArchiveApiException('No collections in this file');
    }
    final list = [...collections];
    final removed = _removedCollections;
    for (final c in found) {
      final i = list.indexWhere((x) => x.id == c.id);
      if (i >= 0) {
        list[i] = c.copyWith(enabled: list[i].enabled, onHome: list[i].onHome);
      } else if (removed.remove(c.id) case final Map was) {
        list.add(c.copyWith(
            enabled: was['on'] != false, onHome: was['home'] == true));
      } else {
        list.add(c);
      }
    }
    await _saveCollections(list, removed: removed);
    return found.length;
  }

  Map<String, dynamic> get _removedCollections => Map<String, dynamic>.from(
      _collectionPrefs['removed'] as Map? ?? const {});

  Set<String> get rememberedCollectionIds => _removedCollections.keys.toSet();

  Future<void> setCollectionEnabled(String id, bool on) => _saveCollections([
        for (final c in collections) c.id == id ? c.copyWith(enabled: on) : c,
      ]);

  Future<void> setCollectionOnHome(String id, bool on) => _saveCollections([
        for (final c in collections) c.id == id ? c.copyWith(onHome: on) : c,
      ]);

  List<(HubCollection, List<HubFolder>)> homeCollections() => [
        for (final c in collections)
          if (c.enabled && c.onHome)
            if ([
              for (final f in c.folders)
                if (folderCatalogs(f).isNotEmpty) f
            ]
                case final folders when folders.isNotEmpty)
              (c, folders),
      ];

  Future<void> removeCollection(String id) async {
    final gone = collections.where((c) => c.id == id).firstOrNull;
    final removed = _removedCollections;
    if (gone != null) {
      removed.remove(id);
      removed[id] = {'on': gone.enabled, 'home': gone.onHome};

      while (removed.length > 100) {
        removed.remove(removed.keys.first);
      }
    }
    await _saveCollections([
      for (final c in collections)
        if (c.id != id) c
    ], removed: removed);
  }

  Future<void> moveCollection(String id, int direction) async {
    final list = [...collections];
    final i = list.indexWhere((c) => c.id == id);
    final to = i + direction;
    if (i < 0 || to < 0 || to >= list.length) return;
    list.insert(to, list.removeAt(i));
    await _saveCollections(list);
  }

  Object? _indexSources = '', _indexPrefs = '';
  int _indexViewer = -1;
  Map<String, List<(ArchiveSource, ArchiveCatalog)>> _byCatalogId = const {};

  Map<String, List<(ArchiveSource, ArchiveCatalog)>> get _catalogsById {
    final raw = _storage.getArchiveSourcesJson();
    final prefs = _storage.getArchiveSourcePrefsJson();
    if (!identical(raw, _indexSources) ||
        !identical(prefs, _indexPrefs) ||
        _indexViewer != _storage.viewerGeneration) {
      _indexSources = raw;
      _indexPrefs = prefs;
      _indexViewer = _storage.viewerGeneration;
      final map = <String, List<(ArchiveSource, ArchiveCatalog)>>{};
      for (final s in enabledSources) {
        if (s.tracker != null || s.isLiveTv) continue;
        for (final c in s.catalogs) {
          if (c.searchOnly) continue;

          final id = s.server == null ? c.id : c.addonCatalogId;
          if (id == null) continue;
          map.putIfAbsent('${c.wire}|$id', () => []).add((s, c));

          if (!kAppStoreBinary && s.server == null && _isAioStreams(s)) {
            if (_aioInstance.firstMatch(c.id)?[1] case final inner?) {
              map.putIfAbsent('${c.wire}|$inner', () => []).add((s, c));
            }
          }
        }
      }
      _byCatalogId = map;
    }
    return _byCatalogId;
  }

  static bool _isAioStreams(ArchiveSource s) =>
      s.addonId?.startsWith('com.aiostreams.') ?? false;
  static final _aioInstance = RegExp(r'^[0-9a-z]{4,16}\.(.+)$');

  (ArchiveSource, ArchiveCatalog)? collectionCatalog(HubCollectionSource src) {
    final found = _catalogsById['${src.type}|${src.catalogId}'];
    if (found == null || found.isEmpty) return null;
    final (s, c) = found.firstWhere((sc) => sc.$1.addonId == src.addonId,
        orElse: () => found.first);
    final genre = src.genre;
    if (genre == null || c.extra.containsKey('genre')) return (s, c);
    return (
      s,
      c.withGenre(genre) ??
          ArchiveCatalog(
              type: c.type,
              id: c.id,
              name: c.name,
              extra: {...c.extra, 'genre': genre},
              genres: c.genres,
              years: c.years,
              wireType: c.wireType,
              homeHidden: c.homeHidden,
              requestType: c.requestType,
              addonCatalogId: c.addonCatalogId),
    );
  }

  List<(ArchiveSource, ArchiveCatalog)> collectionCatalogs() => [
        for (final list in _catalogsById.values) ...list,
      ];

  Future<void> saveCollections(List<HubCollection> list) =>
      _saveCollections(list);

  List<(ArchiveSource, ArchiveCatalog)> folderCatalogs(HubFolder folder) => [
        for (final src in folder.sources)
          if (collectionCatalog(src) case final sc?) sc,
      ];

  static String _nameKey(String s) => s
      .toLowerCase()
      .replaceAll('+', ' plus')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  List<(ArchiveSource, ArchiveCatalog)> folderExtras(HubFolder folder) {
    final own = folderCatalogs(folder);
    final want = _nameKey(folder.title);
    if (own.isEmpty || want.length < 3) return const [];
    final addons = {for (final (s, _) in own) s.key};
    final have = {for (final (s, c) in own) '${s.key}|${c.wire}|${c.id}'};
    final word = RegExp('(^| )${RegExp.escape(want)}( |\$)');
    return [
      for (final list in _catalogsById.values)
        for (final (s, c) in list)
          if (addons.contains(s.key) &&
              !have.contains('${s.key}|${c.wire}|${c.id}') &&
              word.hasMatch(_nameKey(c.name)))
            (s, c),
    ];
  }

  List<(ArchiveSource, ArchiveCatalog)> folderPageCatalogs(HubFolder folder) =>
      switch (_browsed[folder.id]) {
        final sc? => [sc],
        null => [...folderCatalogs(folder), ...folderExtras(folder)],
      };

  List<(ArchiveSource, ArchiveCatalog)> browseOnlyCatalogs(ArchiveType type) {
    final other = genre(type) == otherGenre;
    bool hidden(ArchiveCatalog c) =>
        c.type == type && c.homeHidden && !c.searchOnly;
    return [

      for (final s in enabledSources)
        if (s.tracker == null &&
            s.underOther == other &&
            s.catalogs.any(hidden) &&
            _showCatalogs(s))
          for (final c in s.catalogs)
            if (hidden(c)) (s, c),
    ];
  }

  final Map<String, (ArchiveSource, ArchiveCatalog)> _browsed = {};

  HubFolder browseFolder(ArchiveSource source, ArchiveCatalog catalog) {
    final id = 'browse:${_rowKey(source, catalog)}';
    _browsed[id] = (source, catalog);
    return HubFolder(id: id, title: catalog.name, sources: const []);
  }

  (Object?, Object?, int, ArchiveType)? _tileRowsFor;
  List<ArchiveRow> _tileRows = const [];

  List<ArchiveRow> collectionRows(ArchiveType type) {
    if (searchQuery(type) != null || genre(type) != null || newest(type)) {
      return const [];
    }
    final list = collections;
    final index = _catalogsById;
    final state = (_collectionsRaw, index, _storage.viewerGeneration, type);
    if (_tileRowsFor == state) return _tileRows;
    _tileRowsFor = state;
    return _tileRows = [
      for (final c in list)
        if (c.enabled)
          if ([
            for (final f in c.folders)
              if (folderCatalogs(f).isNotEmpty) f
          ]
              case final folders when folders.isNotEmpty)
            ArchiveRow(
              source: ArchiveSource(
                  manifestUrl: 'collection://${c.id}', name: c.label),
              catalog: ArchiveCatalog(type: type, id: c.id, name: c.label),
              items: [
                for (final f in folders)
                  ArchiveMeta(
                      id: 'collection:${f.id}',
                      type: type,
                      name: f.title,
                      posterUrl: f.coverUrl,
                      backgroundUrl: f.backdropUrl,
                      logoUrl: f.logoUrl),
              ],
              collection: c,
              folders: folders,
              customTitle: c.label,
            ),
    ];
  }

  Set<String> collectionRowKeys() {
    final state = (_collectionsRaw, _catalogsById, _storage.viewerGeneration);
    if (_rowKeysFor == state) return _rowKeysCache;
    final list = collections;
    _rowKeysFor = (_collectionsRaw, _catalogsById, _storage.viewerGeneration);
    return _rowKeysCache = {
      for (final c in list)
        if (c.enabled)
          for (final f in c.folders) ...{
            for (final src in f.sources)
              if (collectionCatalog(src) case (final s, final cat)?) ...[
                _rowKey(s, cat),
                for (final (s2, base)
                    in _catalogsById['${src.type}|${src.catalogId}'] ??
                        const <(ArchiveSource, ArchiveCatalog)>[])
                  if (s2.key == s.key) _rowKey(s2, base),
              ],
            for (final (s, cat) in folderExtras(f)) _rowKey(s, cat),
          },
    };
  }

  (Object?, Object?, int)? _rowKeysFor;
  Set<String> _rowKeysCache = const {};

  List<ArchiveRow> folderRows(HubFolder folder) {
    final titles = rowPreferences['titles'] as Map? ?? const {};
    return [
      for (final (s, c) in folderPageCatalogs(folder))
        if (_items[_rowKey(s, c)] case final items? when items.isNotEmpty)
          ArchiveRow(
              source: s,
              catalog: c,
              items: items,
              customTitle: titles[_rowKey(s, c)] is String
                  ? titles[_rowKey(s, c)] as String
                  : null),
    ];
  }

  final Set<String> _loadingFolders = {};

  bool folderLoading(HubFolder folder) => _loadingFolders.contains(folder.id);

  Future<void> loadFolder(HubFolder folder) async {
    if (!_loadingFolders.add(folder.id)) return;
    final viewer = _storage.viewerGeneration;
    _notify();
    try {
      final catalogs = folderPageCatalogs(folder);
      for (final (s, c) in catalogs) {
        final key = _rowKey(s, c);
        if (_items.containsKey(key)) continue;
        try {
          _items[key] = await _cache.read(s.key, c);
        } catch (e) {
          debugPrint('ArchiveService: cache read failed: ${e.runtimeType}');
        }
      }
      _notify();
      for (final (s, c) in catalogs) {
        if (_disposed || viewer != _storage.viewerGeneration) return;
        final key = _rowKey(s, c);
        final at = await _cache.fetchedAt(s.key, c);
        if (at != null &&
            DateTime.now().difference(at) < _staleAfter &&
            (_items[key]?.isNotEmpty ?? false)) {
          continue;
        }
        try {
          final items = <ArchiveMeta>[];
          final seen = <String>{};
          for (var page = 0; page < _pagesPerCatalog; page++) {
            final batch = await _page(s, c, skip: items.length);
            final fresh = batch.where((m) => seen.add(m.id)).toList();
            if (fresh.isEmpty) break;
            items.addAll(fresh);
            if (batch.length < 50) break;
          }
          if (_disposed || viewer != _storage.viewerGeneration) return;
          _items[key] = items;
          _exhausted.remove(key);
          await _cache.write(s.key, c, items);
          _notify();
        } catch (e) {
          debugPrint(
              'ArchiveCollection: source=${s.key} failed=${e.runtimeType}');
        }
      }
    } finally {
      _loadingFolders.remove(folder.id);
      _notify();
    }
  }

  final Set<String> _loadingMore = {};
  final Set<String> _exhausted = {};

  Future<void> loadRest(List<ArchiveRow> rows, {int maxPerRow = 500}) async {
    await Future.wait([
      for (final row in rows)
        if (!row.isSearch && row.itemSources == null)
          _loadRestOf(row, maxPerRow)
    ]);
    _notify();
  }

  Future<void> _loadRestOf(ArchiveRow row, int max) async {
    final key = row.key;
    for (var guard = 0; guard < 40 && !_disposed; guard++) {
      final have = _items[key]?.length ?? 0;
      if (have >= max || _exhausted.contains(key)) return;
      await loadMore(row, notify: false);
      if ((_items[key]?.length ?? 0) == have) return;
    }
  }

  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async {
    final key = row.key;
    if (row.isSearch ||
        row.itemSources != null ||
        _exhausted.contains(key) ||
        !_loadingMore.add(key)) {
      return;
    }
    try {
      final have = _items[key] ?? const <ArchiveMeta>[];
      final batch = await _page(row.source, row.catalog, skip: have.length);
      final seen = {for (final m in have) m.id};
      final fresh = batch.where((m) => seen.add(m.id)).toList();
      if (fresh.isEmpty) {
        _exhausted.add(key);
      } else {
        _items[key] = [...have, ...fresh];
        if (notify) _notify();
      }
    } catch (e) {
      debugPrint('ArchiveService: more of $key failed: $e');
    } finally {
      _loadingMore.remove(key);
    }
  }

  bool hasAny(ArchiveType type) =>
      enabledSources.any(
          (s) => _showCatalogs(s) && s.catalogs.any((c) => c.type == type)) ||
      _favoritesRow(type) != null ||
      _historyRow(type) != null;

  Future<void> open() async {
    unawaited(refreshHistoryDetails());
    if (!_loadedFromCache) {
      _loadedFromCache = true;
      await _recheckCustomSources();
      for (final type in ArchiveType.values) {
        for (final (s, c) in _catalogs(type)) {
          try {
            _items[_rowKey(s, c)] = await _cache.read(s.key, c);
          } catch (e) {
            debugPrint('ArchiveService: cache read failed: ${e.runtimeType}');
          }
        }
      }
      _notify();
    }
    unawaited(refresh());
  }

  Future<void> refreshTrackerContinue() async {
    final viewer = _storage.viewerGeneration;
    for (final type in ArchiveType.values) {
      for (final (s, c) in _catalogs(type, filtered: false)) {
        if (!_isTrackerContinue(s, c)) continue;
        try {
          final items = await _page(s, c);
          if (_disposed || viewer != _storage.viewerGeneration) return;
          _items[_rowKey(s, c)] = items;
          await _cache.write(s.key, c, items);
          _notify();
        } catch (e) {
          debugPrint('ArchiveRow: ${s.key} continue refresh failed: '
              '${e.runtimeType}');
        }
      }
    }
  }

  final List<String> _visibleRows = [];
  void prioritizeRow(ArchiveRow row) {
    _visibleRows.remove(row.key);
    _visibleRows.insert(0, row.key);
    if (_visibleRows.length > 4) _visibleRows.removeLast();
  }

  int _refreshGeneration = 0;
  Future<void> refresh({bool force = false, bool manifests = false}) async {
    if (_refreshing) {
      _refreshAgain = true;
      _forceRefreshAgain |= force;
      return;
    }
    _refreshing = true;
    final viewer = _storage.viewerGeneration;
    final generation = ++_refreshGeneration;
    bool current() =>
        !_disposed &&
        viewer == _storage.viewerGeneration &&
        generation == _refreshGeneration;
    lastError = null;
    _notify();
    try {
      if (force) await _recheckCustomSources(all: manifests);
      final config = _storage.getArchiveSourcesJson();

      final inTiles =
          collectionsHideRows ? collectionRowKeys() : const <String>{};
      final pending = [
        for (final type in ArchiveType.values)
          for (final (s, c) in _catalogs(type))
            if (!inTiles.contains(_rowKey(s, c))) (s, c),
      ];
      Future<void> worker() async {
        while (pending.isNotEmpty &&
            current() &&
            config == _storage.getArchiveSourcesJson()) {
          final priority = pending
              .indexWhere((sc) => _visibleRows.contains(_rowKey(sc.$1, sc.$2)));
          final (source, catalog) =
              pending.removeAt(priority < 0 ? 0 : priority);
          final key = _rowKey(source, catalog);
          if (!force) {
            final at = await _cache.fetchedAt(source.key, catalog);
            if (at != null &&
                DateTime.now().difference(at) < _staleFor(source, catalog) &&
                (_items[key]?.isNotEmpty ?? false)) {
              continue;
            }
          }
          try {
            final items = <ArchiveMeta>[];
            final seen = <String>{};
            for (var page = 0; page < _pagesPerCatalog && current(); page++) {
              final batch = await _page(source, catalog, skip: items.length);
              final fresh = batch.where((m) => seen.add(m.id)).toList();
              if (fresh.isEmpty) break;
              items.addAll(fresh);
              if (batch.length < 50) break;
            }
            if (!current() || config != _storage.getArchiveSourcesJson()) {
              return;
            }
            _items[key] = items;
            _exhausted.remove(key);
            await _cache.write(source.key, catalog, items);
            _notify();
          } catch (error) {
            if (current()) {
              lastError = '${source.name}: catalog unavailable';
              debugPrint(
                  'ArchiveRow: source=${source.key} failed=${error.runtimeType}');
            }
          }
        }
      }

      await Future.wait([worker(), worker(), worker()]);
    } finally {
      _refreshing = false;
      _notify();
    }
    if (_refreshAgain && !_disposed) {
      _refreshAgain = false;
      final forceAgain = _forceRefreshAgain;
      _forceRefreshAgain = false;
      await refresh(force: forceAgain);
    }
  }

  static String _rawId(ArchiveSource source, String videoId,
          {required bool episode}) =>
      'arc_${episode ? 'ep' : 'vod'}_${source.key}_$videoId';

  static String channelId(ArchiveSource source, String videoId,
          {required bool episode}) =>
      '$playlistId::${_rawId(source, videoId, episode: episode)}';

  Future<ArchiveMeta?> meta(ArchiveSource source, ArchiveMeta preview,
      {bool registerIdentities = true}) async {
    final viewer = _storage.viewerGeneration;
    ArchiveMeta? full;
    try {

      if (source.listOnly && source.supportsImdb('meta', preview.type.wire)) {
        full = await _listedMeta(source, preview);
      }
      full ??= source.tracker != null || source.listOnly
          ? await _api.fetchMeta(
              ArchiveCatalogProvider.baseUrl, preview.type, preview.id)
          : source.server != null
              ? await _servers.fetchMeta(source, preview)
              : await _api.fetchMeta(
                  source.catalogBaseUrl, preview.type, preview.id,
                  wire: preview.wire);
    } catch (_) {
      if (source.server != null ||
          preview.wireType != null ||
          preview.imdb == null) {
        rethrow;
      }
    }
    if (full == null &&
        source.server == null &&
        preview.wireType == null &&
        preview.imdb != null) {
      full = await _api.fetchMeta(
          ArchiveCatalogProvider.baseUrl, preview.type, preview.imdb!);
    }
    if (_storage.viewerGeneration != viewer || _disposed) return null;
    if (full != null && registerIdentities) {
      if (preview.wireType == null && full.imdb != null) {
        final mappedPreview = ArchiveMeta.fromJson(
            {...preview.toJson(includeVideos: true), 'imdb_id': full.imdb});
        if (mappedPreview != null) registerIdentity(source, mappedPreview);
      }
      registerIdentity(source, full);
    }
    return full;
  }

  Future<ArchiveMeta?> _listedMeta(
      ArchiveSource source, ArchiveMeta preview) async {
    bool imdbKeyed(String id) => RegExp(r'^tt\d+(:|$)').hasMatch(id);
    try {
      final full =
          await _api.fetchMeta(source.baseUrl, preview.type, preview.id);
      if (full == null ||
          !imdbKeyed(full.id) ||
          full.videos.any((v) => !imdbKeyed(v.id))) {
        return null;
      }
      return full;
    } catch (_) {
      return null;
    }
  }

  Future<({ArchiveSource source, ArchiveMeta meta})?> findServerTitle(
      ArchiveMeta target) async {
    final viewer = _storage.viewerGeneration;
    final pending = [
      for (final source in enabledSources)
        if (source.server != null && !source.underOther)
          for (final catalog in source.catalogs)
            if (catalog.type == target.type) (source, catalog)
    ];
    final matches = <({ArchiveSource source, ArchiveMeta meta})>[];
    Future<void> worker() async {
      while (pending.isNotEmpty &&
          viewer == _storage.viewerGeneration &&
          !_disposed) {
        final (source, catalog) = pending.removeAt(0);
        try {
          final items = await _page(source, catalog, search: target.name);
          if (viewer != _storage.viewerGeneration || _disposed) return;
          final found = _matchingServerTitle(target, items);
          if (found != null) matches.add((source: source, meta: found));
        } catch (_) {}
      }
    }

    await Future.wait([worker(), worker(), worker()]);
    return viewer == _storage.viewerGeneration ? matches.firstOrNull : null;
  }

  static ArchiveMeta? _matchingServerTitle(
      ArchiveMeta target, Iterable<ArchiveMeta> items) {
    final candidates = items.where((m) => m.type == target.type).toList();
    final exact = candidates
        .where((m) => target.imdb != null && m.imdb == target.imdb)
        .firstOrNull;
    if (exact != null) return exact;
    final named = candidates
        .where((m) =>

            (target.imdb == null || m.imdb == null) &&
            TitleSearch.key(m.name) == TitleSearch.key(target.name) &&
            target.year != null &&
            m.year == target.year)
        .toList();
    return named.length == 1 ? named.single : null;
  }

  Future<List<ArchiveStream>> _serverTitleStreams(
      ArchiveSource source,
      ArchiveMeta target,
      ArchiveVideo? episode,
      bool Function() current) async {
    if (target.type == ArchiveType.series && episode == null) return const [];
    final candidates = <String, ArchiveMeta>{};
    for (final catalog in source.catalogs) {
      if (!current()) return const [];
      if (catalog.type != target.type) continue;
      var skip = 0;
      final seen = <String>{};
      while (current()) {
        final items =
            await _page(source, catalog, skip: skip, search: target.name);
        if (!current()) return const [];
        final fresh = items.where((m) => seen.add(m.id)).toList();
        if (fresh.isEmpty) break;
        for (final item in fresh) {
          if (item.type == target.type) candidates[item.id] = item;
        }
        if (target.imdb != null &&
            fresh.any((m) => m.type == target.type && m.imdb == target.imdb)) {
          break;
        }
        if (items.length < MediaServerApi.catalogPageSize) break;
        skip += items.length;
      }

      if (target.imdb != null &&
          candidates.values.any((m) => m.imdb == target.imdb)) {
        break;
      }
    }
    final match = _matchingServerTitle(target, candidates.values);
    if (match == null || !current()) return const [];
    var id = match.id;
    if (episode != null) {
      final full = await _servers.fetchMeta(source, match);
      if (!current()) return const [];
      final matches = full?.videos
              .where((v) =>
                  v.season == episode.season && v.episode == episode.episode)
              .toList() ??
          const <ArchiveVideo>[];
      if (matches.length != 1) return const [];
      id = matches.single.id;
    }
    if (!current()) return const [];
    return _servers.streams(source, id);
  }

  List<ArchiveSource> _streamSources(ArchiveSource source) => [

        if (source.tracker != null || source.listOnly)
          for (final s in enabledSources)
            if (s.streamOnly) s,
        if (source.tracker == null && !source.listOnly) source,
        if (source.streamOnly)
          for (final s in enabledSources)
            if (s.streamOnly &&
                s.manifestUrl != source.manifestUrl &&
                s.catalogBaseUrl == source.catalogBaseUrl)
              s,
      ];

  final Map<String, ArchiveStreamSession> _streamSessions = {};
  bool _disposed = false;

  String _streamConfiguration() => jsonEncode([
        for (final source in enabledSources)
          if (source.tracker == null && !source.listOnly)
            [
              source.manifestUrl,
              source.name,
              source.streamOnly,
              source.catalogBaseUrl,
              source.imdbResources,
              source.server?.toJson(),
              if (source.server != null)
                [
                  for (final catalog in source.catalogs)
                    [catalog.id, catalog.wire]
                ],
            ],
        if (iptvStreams != null && iptvSources) 'iptv',
      ]);

  ArchiveStreamSession searchStreams(ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode, bool force = false}) {
    final viewer = _storage.viewerGeneration;
    final config = _streamConfiguration();
    final videoId = episode?.id ?? meta.id;
    final key = '$viewer|${source.key}|${meta.wire}|$videoId|$config';
    for (final entry in _streamSessions.entries.toList()) {
      final session = entry.value;
      if (!session.active ||
          (session.completedAt != null &&
              DateTime.now().difference(session.completedAt!) >
                  const Duration(minutes: 2))) {
        _streamSessions.remove(entry.key);
        session.dispose();
      }
    }
    final cached = _streamSessions[key];
    if (!force && cached != null) return cached;
    if (cached != null) {
      _streamSessions.remove(key);
      cached.dispose();
    }
    final session = ArchiveStreamSession(
        isCurrent: () =>
            !_disposed &&
            _storage.viewerGeneration == viewer &&
            _streamConfiguration() == config);
    _streamSessions[key] = session;
    while (_streamSessions.length > 12) {
      final oldest = _streamSessions.keys.first;
      _streamSessions.remove(oldest)?.dispose();
    }
    final imdbId = _imdbVideoId(source, meta, episode);
    final targets = <String, (ArchiveSource, String)>{
      for (final s in _streamSources(source)) s.key: (s, videoId),
    };
    final imdb = meta.wireType == null ? meta.imdb : null;
    if (imdb != null) {
      final id =
          episode == null ? imdb : '$imdb:${episode.season}:${episode.episode}';
      for (final s in enabledSources) {
        if (source.server == null &&
            s.server != null &&
            !s.underOther &&
            s.catalogs.any((c) => c.type == meta.type)) {
          targets[s.key] = (s, id);
        }
        if (!targets.containsKey(s.key) &&
            s.server == null &&
            s.tracker == null &&
            !s.listOnly &&
            (s.streamOnly || s.supportsImdb('stream', meta.type.wire))) {
          targets[s.key] = (s, id);
        }
      }
    }
    if (iptvStreams != null && iptvSources && !isIptvSource(source)) {
      targets[iptvSource.key] = (iptvSource, videoId);
    }
    for (final entry in targets.entries) {
      session.addSource(entry.key, entry.value.$1.name);
    }
    Future<void> ask(String key) async {
      if (!session.active) return;
      final (s, id) = targets[key]!;
      final watch = Stopwatch()..start();
      try {
        if (isIptvSource(s)) {
          final streams =
              await iptvStreams!(meta, episode, () => session.active);
          debugPrint('ArchiveStreams: source=iptv items=${streams.length} '
              'ms=${watch.elapsedMilliseconds}');
          session.finish(key, [
            for (final stream in streams)
              ArchiveStreamOption(source: s, stream: stream)
          ]);
          return;
        }
        ArchiveLeftOut? leftOut;
        Future<List<ArchiveStream>> fetch(String id) async => s.server != null
            ? source.server == null
                ? await _serverTitleStreams(
                    s, meta, episode, () => session.active)
                : await _servers.streams(s, id)
            : await _api.fetchStreams(s.baseUrl, meta.type, id,
                wire: meta.wire, onLeftOut: (l) => leftOut ??= l);
        var streams = await fetch(id);
        if (streams.isEmpty &&
            imdbId != null &&
            s.manifestUrl == source.manifestUrl &&
            id != imdbId) {
          streams = await fetch(imdbId);
        }
        if (s.server != null) {
          debugPrint(
              'ArchiveStreams: source=${s.key} kind=${s.server!.kind.name} '
              'ref=${ArchiveApiService.diagnosticReference(videoId)} '
              'items=${streams.length} fetchMs=${watch.elapsedMilliseconds}');
        }
        session.finish(
            key,
            [
              for (final stream in streams)
                ArchiveStreamOption(source: s, stream: stream)
            ],
            leftOut: leftOut);
      } catch (e) {
        debugPrint('ArchiveStreams: source=${s.key} '
            'failed=${ArchiveApiService.errorText(e)}');
        session.finish(key, const [], failed: true);
      }
    }

    final pending = targets.keys.toList();

    final serverIndex =
        pending.indexWhere((key) => targets[key]!.$1.server != null);
    if (serverIndex > 0) pending.insert(0, pending.removeAt(serverIndex));

    final iptvIndex = pending.indexOf(iptvSource.key);
    if (iptvIndex > 0) pending.insert(0, pending.removeAt(iptvIndex));
    var running = 0;
    Future<void> worker() async {
      running++;
      try {
        while (pending.isNotEmpty && session.active) {
          await ask(pending.removeAt(0));
        }
      } finally {
        running--;
      }
    }

    session.retrySource = (key) async {
      if (!session.active ||
          !targets.containsKey(key) ||
          session.statuses[key] == ArchiveSourceStatus.loading) {
        return;
      }
      session.startRetry(key);
      pending.add(key);
      if (running < 3) unawaited(worker());
      await session.done;
    };
    if (pending.isEmpty) {
      session.finishEmpty();
    } else {
      for (var i = 0; i < 3 && pending.isNotEmpty; i++) {
        unawaited(worker());
      }
    }
    return session;
  }

  Future<List<ArchiveStreamOption>> streams(
      ArchiveSource source, ArchiveMeta meta,
      {ArchiveVideo? episode}) async {
    final session = searchStreams(source, meta, episode: episode);
    await session.done;
    return session.active ? session.options : const [];
  }

  static String? _imdbVideoId(
      ArchiveSource source, ArchiveMeta meta, ArchiveVideo? episode) {
    final imdb = meta.imdb;
    if (imdb == null ||
        meta.wireType != null ||
        source.streamOnly ||
        source.listOnly ||
        source.server != null ||
        source.tracker != null) {
      return null;
    }
    final id = episode?.id ?? meta.id;
    if (id.startsWith('tt')) return null;
    if (episode == null) return imdb;
    if (episode.season <= 0 && episode.episode <= 0) return null;
    return '$imdb:${episode.season}:${episode.episode}';
  }

  Channel channelFor(
    ArchiveSource source,
    ArchiveMeta meta,
    ArchiveStream stream, {
    ArchiveVideo? episode,
  }) {
    registerIdentity(source, meta, episode: episode);
    final videoId = episode?.id ?? meta.id;
    final rawId = _rawId(source, videoId, episode: episode != null);
    return Channel(
      id: '$playlistId::$rawId',
      rawId: rawId,
      playlistId: playlistId,
      name: episode == null
          ? meta.name
          : 'S${episode.season.toString().padLeft(2, '0')}'
              'E${episode.episode.toString().padLeft(2, '0')}'
              '${episode.title.isEmpty ? '' : ' - ${episode.title}'}',
      group: meta.name,
      url: stream.url,
      logoUrl: episode?.thumbnailUrl ?? meta.posterUrl,
      subtitleUrl: stream.subtitles.isEmpty ? stream.subtitleUrl : null,
      subtitles: stream.subtitles,
      httpHeaders: stream.requestHeaders,
      posterUrl: meta.posterUrl,
      backdropUrl: meta.backgroundUrl,
      seriesName: episode == null ? null : meta.name,
      seriesCoverUrl: episode == null ? null : meta.posterUrl,
      imdbId: meta.wireType == null ? meta.imdb : null,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    for (final session in _streamSessions.values) {
      session.dispose();
    }
    _streamSessions.clear();
    super.dispose();
  }

  void _notify() {
    if (_disposed) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }
}
