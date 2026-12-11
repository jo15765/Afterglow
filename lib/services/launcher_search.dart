import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_library.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import '../utils/adult_groups.dart';
import '../utils/title_search.dart';
import 'app_preferences.dart';
import 'archive_service.dart';
import 'catalog_database.dart';
import 'launcher_channels.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'vesper_ai/watch_list.dart';

class LauncherSearch {
  LauncherSearch._();
  static final instance = LauncherSearch._();

  static const version = 1;
  static const dirName = 'launcher_search';

  static const maxLive = 60000;
  static const maxHub = 1500;

  StorageService? _storage;
  PlaylistManager? _playlist;
  ArchiveService? _hub;
  AppPreferences? _prefs;
  CatalogDatabase? _catalog;

  @visibleForTesting
  Directory? directoryOverride;

  bool _running = false;
  bool _again = false;
  bool _againForced = false;
  int? _liveSig;
  int _liveCount = 0;
  String? _hubText;
  int _hubCount = 0;
  String? _scopeText;
  String? _lastLog;

  bool get _supported =>
      _storage != null &&
      (Platform.isAndroid || directoryOverride != null) &&
      (_prefs?.isTelevision ?? false);

  void attach({
    required StorageService storage,
    required PlaylistManager playlist,
    required ArchiveService hub,
    required AppPreferences prefs,
    required CatalogDatabase catalog,
  }) {
    _storage = storage;
    _playlist = playlist;
    _hub = hub;
    _prefs = prefs;
    _catalog = catalog;
  }

  void appHidden() {
    if (!_supported) return;
    unawaited(Future<void>.delayed(const Duration(seconds: 3), refresh));
  }

  Future<Directory> _directory() async {
    final base = directoryOverride ?? await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}$dirName');
  }

  Future<void> refresh({bool force = false}) async {
    if (!_supported) return;
    if (_running) {
      _again = true;
      _againForced |= force;
      return;
    }
    _running = true;
    try {
      await _refresh(force);
    } catch (e) {
      debugPrint('LauncherSearch: update failed: $e');
    } finally {
      _running = false;
      if (_again) {
        final forced = _againForced;
        _again = false;
        _againForced = false;
        unawaited(refresh(force: forced));
      }
    }
  }

  Future<void> _refresh(bool force) async {
    final storage = _storage!, playlist = _playlist!, prefs = _prefs!;
    final dir = await _directory();

    if (!storage.getLauncherSearch() || AppPreferences.musicOnly) {

      if (await dir.exists()) await dir.delete(recursive: true);
      _liveSig = null;
      _hubText = null;
      _scopeText = null;
      _countedScope = null;
      _log('LauncherSearch: off');
      return;
    }
    await dir.create(recursive: true);
    await playlist.ensureLiveChannelsLoaded();
    final restricted = playlist.activeViewerRestricted;
    final showLive = !prefs.hideLiveTv;
    final showMovies = !prefs.hideMovies;
    final showShows = !prefs.hideShows;

    final showHub = !prefs.hideArchive && !restricted;

    final liveSig = Object.hash(playlist.liveViewSignature(), showLive,
        restricted, storage.getActiveViewerId());
    final liveFile = File('${dir.path}/live.tsv');
    if (force || liveSig != _liveSig || !await liveFile.exists()) {
      if (showLive) {
        final rows = [
          for (final c in playlist.visibleChannels(category: 'tv'))
            if (!playlist.isChannelUnderLock(c) &&
                !isAdultGroupName(c.group) &&
                !isAdultGroupName(c.name))
              (
                id: c.id,
                name: c.name,
                image: LauncherChannels.safeImage(c.logoUrl),
                year: null,
              ),
        ];
        final index = await compute(_indexLines, (rows: rows, max: maxLive));
        await _write(liveFile, index.text);
        _liveCount = index.count;
      } else {
        if (await liveFile.exists()) await liveFile.delete();
        _liveCount = 0;
      }
      _liveSig = liveSig;
    }

    final hubFile = File('${dir.path}/hub.tsv');
    final itemsFile = File('${dir.path}/hub_items.json');

    var hubItems = showHub ? hubTitles(_hub) : const <HubSearchItem>[];
    if (showHub && hubItems.isEmpty) {
      hubItems = keptHubTitles(_hub, await _readJson(itemsFile));
    }
    final hubIndex = indexLines((
      rows: [
        for (final h in hubItems)
          (id: h.key, name: h.meta.name, image: h.image, year: h.year),
      ],
      max: maxHub,
    ));
    if (force || hubIndex.text != _hubText || !await hubFile.exists()) {
      if (hubItems.isEmpty) {
        for (final f in [hubFile, itemsFile]) {
          if (await f.exists()) await f.delete();
        }
      } else {
        await _write(
            itemsFile,
            jsonEncode({
              for (final h in hubItems)
                h.key: {'src': h.sourceUrl, 'meta': h.meta.toJson()},
            }));
        await _write(hubFile, hubIndex.text);
      }
      _hubText = hubIndex.text;
      _hubCount = hubIndex.count;
    }

    final scope = playlist.launcherSearchScope();
    final scopeMap = scopeJson(
      live: showLive,
      movies: showMovies,
      shows: showShows,
      hub: showHub && _hubCount > 0,
      catalogDb: await _catalog?.path,
      playlists: scope.playlists,
      hidden: scope.hidden,
      allowed: scope.allowed,
      locks: scope.locks,
    );
    final scopeText = jsonEncode(scopeMap);
    final scopeFile = File('${dir.path}/scope.json');
    if (force || scopeText != _scopeText || !await scopeFile.exists()) {
      await _write(scopeFile, scopeText);
      _scopeText = scopeText;
    }

    final generation = _catalog?.writeGeneration;
    if (scopeText != _countedScope || generation != _countedGeneration) {
      final filter = LauncherSearchScope.fromJson(scopeMap);
      _movies = showMovies ? await _catalogCount('vod_channels', filter) : 0;
      _shows = showShows ? await _catalogCount('series_items', filter) : 0;
      _countedScope = scopeText;
      _countedGeneration = generation;
    }
    _log('LauncherSearch: on, ${restricted ? 'kids profile, ' : ''}'
        'live $_liveCount, movies $_movies, shows $_shows, '
        'Media Hub $_hubCount (${scope.playlists.length} playlists)');
  }

  String? _countedScope;
  int? _countedGeneration;
  int _movies = 0;
  int _shows = 0;

  Future<int> _catalogCount(String table, LauncherSearchScope scope) async {
    try {
      final counts = await _catalog?.categoryCounts(table) ?? const {};
      var total = 0;
      counts.forEach((key, count) {
        final cut = key.indexOf('\u0000');
        if (cut < 0) return;
        if (scope.allows(key.substring(0, cut), key.substring(cut + 1))) {
          total += count;
        }
      });
      return total;
    } catch (_) {
      return -1;
    }
  }

  void _log(String line) {
    if (line == _lastLog) return;
    _lastLog = line;
    debugPrint(line);
  }

  static Future<void> _write(File file, String text) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  @visibleForTesting
  static Map<String, Object?> scopeJson({
    required bool live,
    required bool movies,
    required bool shows,
    required bool hub,
    required String? catalogDb,
    required List<String> playlists,
    required Map<String, List<String>> hidden,
    required Map<String, List<String>>? allowed,
    required Map<String, List<String>> locks,
  }) =>
      {
        'v': version,
        'on': true,
        'live': live,
        'movies': movies,
        'shows': shows,
        'hub': hub,
        'catalogDb': catalogDb,
        'playlists': playlists,
        'hidden': hidden,
        if (allowed != null) 'allowed': allowed,
        'locks': locks,
        'adult': adultGroupWords,

        'labels': {
          'live': tr('Live TV'),
          'movie': tr('Movies'),
          'show': tr('TV Shows'),
          'hub': tr('Media Hub'),
        },
      };

  static ({String text, int count}) _indexLines(
          ({List<IndexRow> rows, int max}) input) =>
      indexLines(input);

  @visibleForTesting
  static ({String text, int count}) indexLines(
      ({List<IndexRow> rows, int max}) input) {
    final out = StringBuffer();
    final seen = <String>{};
    var count = 0;
    for (final r in input.rows) {
      if (count >= input.max) break;
      final folded = TitleSearch.prepare(r.name);
      if (folded.joined.isEmpty || !seen.add(folded.joined)) continue;
      out
        ..write(folded.spaced)
        ..write('\t')
        ..write(_clean(r.id))
        ..write('\t')
        ..write(_clean(r.name))
        ..write('\t')
        ..write(_clean(r.image ?? ''))
        ..write('\t')
        ..write(r.year ?? '')
        ..write('\n');
      count++;
    }
    return (text: out.toString(), count: count);
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'[\t\r\n]'), ' ');

  @visibleForTesting
  static List<HubSearchItem> hubTitles(ArchiveService? hub) {
    if (hub == null) return const [];
    final out = <HubSearchItem>[];
    final seen = <String>{};
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      for (final row in hub.rows(type)) {
        if (row.isSearch || row.collection != null) continue;
        for (var i = 0; i < row.items.length; i++) {
          final meta = row.items[i];
          final source = row.sourceAt(i);
          if (source.underOther ||
              meta.wireType != null ||
              isAdultGroupName(meta.name)) {
            continue;
          }
          final identity = archiveTitleIdentity(source, meta);
          if (!seen.add(identity)) continue;
          out.add(_hubItem(LauncherChannels.cardKey('hs', identity),
              source.manifestUrl, meta));
          if (out.length >= maxHub) return out;
        }
      }
    }
    return out;
  }

  static HubSearchItem _hubItem(
      String key, String sourceUrl, ArchiveMeta meta) {
    final art = LauncherChannels.hubArt(
        background: meta.backgroundUrl,
        poster: meta.posterUrl,
        imdb: meta.imdb);
    return HubSearchItem(
      key: key,
      sourceUrl: sourceUrl,
      meta: meta,
      image: art.image,
      year: int.tryParse(
          RegExp(r'\d{4}').firstMatch(meta.year ?? '')?.group(0) ?? ''),
    );
  }

  @visibleForTesting
  static List<HubSearchItem> keptHubTitles(ArchiveService? hub, Object? saved) {
    if (hub == null || saved is! Map) return const [];
    final sources = {
      for (final s in hub.enabledSources)
        if (!s.underOther) s.manifestUrl,
    };
    final out = <HubSearchItem>[];
    for (final e in saved.entries) {
      final item = e.value;
      if (item is! Map || !sources.contains(item['src'])) continue;
      final raw = item['meta'];
      if (raw is! Map) continue;
      final meta = ArchiveMeta.fromJson(Map<String, dynamic>.from(raw));
      if (meta == null ||
          meta.wireType != null ||
          isAdultGroupName(meta.name)) {
        continue;
      }
      out.add(_hubItem('${e.key}', item['src'] as String, meta));
      if (out.length >= maxHub) break;
    }
    return out;
  }

  static Future<Object?> _readJson(File file) async {
    try {
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<LauncherCard?> resolve(Uri link) async {
    final playlist = _playlist;
    if (playlist == null) return null;
    final p = link.queryParameters;
    if (p['q'] case final q? when q.trim().isNotEmpty) {
      return LauncherCard(
          key: 'find', kind: 'search', type: 'search', title: q.trim());
    }
    final id = p['id'], key = p['k'];
    switch (p['t']) {
      case 'live' when id != null:
        await playlist.ensureLiveChannelsLoaded();
        for (final c in playlist.visibleChannels(category: 'tv')) {
          if (c.id != id) continue;
          if (playlist.isChannelUnderLock(c)) return null;
          return _card(c, 'channel');
        }
        return null;
      case 'vod' when id != null:
        final c = await playlist.launcherMovie(id);
        return c == null ? null : _card(c, 'movie');
      case 'series' when id != null:
        final s = await playlist.launcherShow(id);
        return s == null
            ? null
            : LauncherCard(
                key: 'find',
                kind: 'search',
                type: 'series',
                title: s.name,
                series: s);
      case 'hub' when key != null:
        final title = await _hubTitle(key);
        return title == null
            ? null
            : LauncherCard(
                key: 'find',
                kind: 'search',
                type:
                    title.meta.type == ArchiveType.series ? 'series' : 'movie',
                title: title.meta.name,
                hubTitle: title);
    }
    return null;
  }

  static LauncherCard _card(Channel c, String type) => LauncherCard(
      key: 'find', kind: 'search', type: type, title: c.name, channel: c);

  Future<HubTitle?> _hubTitle(String key) async {
    final hub = _hub, prefs = _prefs, playlist = _playlist;
    if (hub == null ||
        (prefs?.hideArchive ?? true) ||
        (playlist?.activeViewerRestricted ?? true)) {
      return null;
    }
    try {
      final items =
          await _readJson(File('${(await _directory()).path}/hub_items.json'));
      final item = items is Map ? items[key] : null;
      if (item is! Map || item['src'] is! String || item['meta'] is! Map) {
        return null;
      }
      final src = item['src'] as String;
      if (!hub.enabledSources
          .any((s) => s.manifestUrl == src && !s.underOther)) {
        return null;
      }
      final meta =
          ArchiveMeta.fromJson(Map<String, dynamic>.from(item['meta'] as Map));
      return meta == null ? null : HubTitle(src, meta);
    } catch (_) {
      return null;
    }
  }
}

typedef IndexRow = ({String id, String name, String? image, int? year});

class HubSearchItem {
  const HubSearchItem({
    required this.key,
    required this.sourceUrl,
    required this.meta,
    this.image,
    this.year,
  });

  final String key;
  final String sourceUrl;
  final ArchiveMeta meta;
  final String? image;
  final int? year;
}

class LauncherSearchScope {
  LauncherSearchScope(
      {required this.playlists,
      required this.hidden,
      required this.allowed,
      required this.locks,
      required this.adult});

  factory LauncherSearchScope.fromJson(Map<String, Object?> j) {
    Map<String, Set<String>> sets(Object? o) => {
          if (o is Map)
            for (final e in o.entries)
              '${e.key}': {for (final g in (e.value as List)) '$g'},
        };
    return LauncherSearchScope(
      playlists: {for (final p in (j['playlists'] as List? ?? const [])) '$p'},
      hidden: sets(j['hidden']),
      allowed: j['allowed'] == null ? null : sets(j['allowed']),
      locks: sets(j['locks']),
      adult: [
        for (final w in (j['adult'] as List? ?? const [])) '$w'.toUpperCase()
      ],
    );
  }

  final Set<String> playlists;
  final Map<String, Set<String>> hidden;
  final Map<String, Set<String>>? allowed;
  final Map<String, Set<String>> locks;
  final List<String> adult;

  bool allows(String playlistId, String category) {
    if (!playlists.contains(playlistId)) return false;
    final allowed = this.allowed;
    if (allowed != null &&
        !(allowed[playlistId]?.contains(category) ?? false)) {
      return false;
    }
    if (hidden[playlistId]?.contains(category) ?? false) return false;
    if (locks[playlistId]?.contains(category) ?? false) return false;
    final upper = category.toUpperCase();
    return !adult.any(upper.contains);
  }
}
