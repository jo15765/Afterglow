import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import 'archive_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'tracker_api.dart';

class TrackerSync {
  TrackerSync._();
  static final instance = TrackerSync._();

  ArchiveService? _service;
  TrackerApi _api = TrackerApi();

  void attach(ArchiveService service, {TrackerApi? api}) {
    _service = service;
    if (api != null) _api = api;
  }

  static const _maxAge = Duration(minutes: 5);
  TrackerHistory? _cached;
  DateTime? _cachedAt;

  String? _cachedFor;
  Future<TrackerHistory?>? _inFlight;

  void invalidate() {
    _cached = null;
    _cachedAt = null;
    _cachedFor = null;
  }

  static String _whose(List<TrackerLogin> logins) => [
        for (final l in logins) '${l.kind.name}:${l.userName}:${l.accessToken}'
      ].join('|');

  Future<TrackerHistory?> history({bool force = false}) async {
    final service = _service;
    if (service == null) return null;
    final logins = await service.trackerLogins();
    if (logins.isEmpty) return null;
    final whose = _whose(logins);
    if (!force &&
        _cached != null &&
        _cachedFor == whose &&
        DateTime.now().difference(_cachedAt!) < _maxAge) {
      return _cached;
    }
    return _inFlight ??= () async {
      try {
        final merged = TrackerHistory();
        for (final login in logins) {
          try {
            merged.merge(await _api.fetchHistory(login));
          } catch (e) {
            debugPrint('TrackerSync: ${login.kind.label} history failed: $e');
          }
        }
        _cached = merged;
        _cachedAt = DateTime.now();
        _cachedFor = whose;
        return merged;
      } finally {
        _inFlight = null;
      }
    }();
  }

  Future<bool> applyToSeries(
    StorageService storage, {
    String? imdb,
    String? tmdb,
    required Map<String, (int, int)> episodes,
  }) async {
    final keys = TrackerHistory.keys(imdb: imdb, tmdb: tmdb);
    if (keys.isEmpty || episodes.isEmpty) return false;
    final h = await history();
    if (h == null) return false;
    var changed = false;
    for (final e in episodes.entries) {
      final (season, number) = e.value;
      if (h.episodeWatched(keys, season, number)) {
        changed |= await _markWatched(storage, e.key);
      } else if (h.pausedEpisode(keys, season, number) case final p?) {
        changed |= await _resumeAt(storage, e.key, p.progress);
      }
    }
    return changed;
  }

  Future<bool> applyToMovie(StorageService storage,
      {String? imdb, String? tmdb, required String channelId}) async {
    final keys = TrackerHistory.keys(imdb: imdb, tmdb: tmdb);
    if (keys.isEmpty) return false;
    final h = await history();
    if (h == null) return false;
    if (h.movieWatched(keys)) return _markWatched(storage, channelId);
    if (h.pausedMovie(keys) case final p?) {
      return _resumeAt(storage, channelId, p.progress);
    }
    return false;
  }

  Future<int> applyToCatalog(
          StorageService storage, Iterable<Channel> movies) =>
      applyToMovieIds(storage, [for (final c in movies) (c.id, c.tmdbId)]);

  Future<int> applyToMovieIds(
      StorageService storage, Iterable<(String, String?)> movies,
      {List<(String, PausedItem)>? pausedOut}) async {
    final h = await history();
    if (h == null || (h.movies.isEmpty && h.paused.isEmpty)) return 0;
    var n = 0;
    var i = 0;
    for (final (id, tmdb) in movies) {

      if (++i % 2000 == 0) await Future<void>.delayed(Duration.zero);
      final keys = TrackerHistory.keys(tmdb: tmdb);
      if (keys.isEmpty) continue;
      if (h.movieWatched(keys)) {
        if (await _markWatched(storage, id)) n++;
      } else if (h.pausedMovie(keys) case final p?) {
        pausedOut?.add((id, p));
        if (await _resumeAt(storage, id, p.progress)) n++;
      }
    }
    return n;
  }

  Future<void> syncCatalog(
      StorageService storage, PlaylistManager playlist) async {
    try {
      if ((await _service?.trackerLogins())?.isEmpty ?? true) {

        if (_pausedMovies.isNotEmpty) {
          _pausedMovies = const [];
          pausedMoviesChanged.value++;
        }
        return;
      }

      final movies = <String, String?>{
        for (final (id, tmdb) in await playlist.catalogMovieTmdbIds()) id: tmdb,
      };
      for (final c in playlist.visibleChannels(category: 'vod')) {
        movies.putIfAbsent(c.id, () => c.tmdbId);
      }
      final paused = <(String, PausedItem)>[];
      final n = await applyToMovieIds(
          storage, [for (final e in movies.entries) (e.key, e.value)],
          pausedOut: paused);
      await keepPausedMovies(storage, playlist, paused);
      final h = _cached;
      debugPrint('TrackerSync: ${h?.movies.length ?? 0} watched film keys, '
          '${h?.episodes.length ?? 0} show keys from trackers; '
          '${movies.length} catalog films, $n filled in');
    } catch (e) {
      debugPrint('TrackerSync: catalog sync failed: $e');
    }
  }

  List<TrackerPausedMovie> pausedMoviesFor(String viewerId) {
    if (_pausedFor != viewerId) return const [];
    final canSee = _canSee;
    if (canSee == null) return _pausedMovies;

    return [
      for (final m in _pausedMovies)
        if (canSee(m.channel)) m
    ];
  }

  bool Function(Channel)? _canSee;

  final ValueNotifier<int> pausedMoviesChanged = ValueNotifier(0);

  List<TrackerPausedMovie> _pausedMovies = const [];
  String? _pausedFor;

  @visibleForTesting
  void debugSetPausedMovies(String viewer, List<TrackerPausedMovie> movies) {
    _pausedMovies = movies;
    _pausedFor = viewer;
    _canSee = null;
    pausedMoviesChanged.value++;
  }

  static const _pausedMax = 20;

  static const _allPaused = '*';

  @visibleForTesting
  Future<void> keepPausedMovies(StorageService storage,
      PlaylistManager playlist, List<(String, PausedItem)> paused) async {
    final viewer = storage.getActiveViewerId();
    final hidden = storage.getTraktPausedHidden();
    final newest = [
      for (final (id, p) in paused)
        if (p.progress > 0 &&
            p.progress < 95 &&
            p.pausedAt.millisecondsSinceEpoch >
                math.max(hidden[id] ?? 0, hidden[_allPaused] ?? 0))
          (id, p)
    ]..sort((a, b) => b.$2.pausedAt.compareTo(a.$2.pausedAt));
    final byId = {for (final (id, p) in newest.take(_pausedMax)) id: p};
    final visible = await playlist.visibleVodByIds(byId.keys.toList());

    if (storage.getActiveViewerId() != viewer) return;
    _pausedMovies = [
      for (final c in visible)
        TrackerPausedMovie(
            channel: c,
            pausedAt: byId[c.id]!.pausedAt,
            progress: byId[c.id]!.progress / 100),
    ];
    _pausedFor = viewer;
    _canSee = playlist.canSeeMovie;
    pausedMoviesChanged.value++;
    debugPrint('TrackerSync: ${_pausedMovies.length} paused catalog '
        'movie(s) for Continue Watching (${paused.length} paused on trackers)');
  }

  Future<void> viewerChanged(StorageService storage, PlaylistManager playlist,
      {Duration delay = const Duration(seconds: 3)}) async {
    final viewer = storage.getActiveViewerId();
    await Future<void>.delayed(delay);

    if (storage.getActiveViewerId() != viewer) return;
    await syncCatalog(storage, playlist);
  }

  List<Channel> withPausedMovies(List<Channel> local, StorageService storage) {
    final paused = pausedMoviesFor(storage.getActiveViewerId());
    if (paused.isEmpty) return local;
    final playedAt = storage.getPlayedAt();
    final here = {for (final c in local) c.id};
    final out = [...local];
    for (final m in paused) {
      if (here.contains(m.channel.id) || storage.isFullyWatched(m.channel.id)) {
        continue;
      }
      final when = m.pausedAt.millisecondsSinceEpoch;
      var at = out.indexWhere((c) {
        final t = playedAt[c.id];
        return t != null && t < when;
      });
      if (at < 0) at = out.length;
      out.insert(at, m.channel);
      here.add(m.channel.id);
    }
    return out;
  }

  Future<void> hidePausedMovie(StorageService storage, String channelId) async {
    final listed =
        _pausedMovies.where((m) => m.channel.id == channelId).toList();
    await _hidePaused(storage, channelId, listed);
  }

  Future<void> hideAllPausedMovies(StorageService storage) =>
      _hidePaused(storage, _allPaused, _pausedMovies);

  Future<void> _hidePaused(
      StorageService storage, String key, List<TrackerPausedMovie> gone) async {

    var at = DateTime.now().millisecondsSinceEpoch;
    for (final m in gone) {
      at = math.max(at, m.pausedAt.millisecondsSinceEpoch);
    }
    final hidden = storage.getTraktPausedHidden()
      ..remove(key)
      ..[key] = at;

    while (hidden.length > 200) {
      hidden.remove(hidden.keys.firstWhere((k) => k != _allPaused));
    }
    await storage.setTraktPausedHidden(hidden);
    if (gone.isEmpty) return;
    final ids = {for (final m in gone) m.channel.id};
    _pausedMovies =
        _pausedMovies.where((m) => !ids.contains(m.channel.id)).toList();
    pausedMoviesChanged.value++;
  }

  Future<void> setWatched(TrackedItem item, {required bool watched}) async {
    final service = _service;
    if (service == null || !item.hasIds) return;
    final logins = await service.trackerLogins();
    await Future.wait([
      for (final l in logins) _api.setWatched(l, item, watched: watched),
    ]);
    invalidate();
  }

  Future<void> setSeasonWatched(
      TrackedItem show, int season, List<int> episodes,
      {required bool watched}) async {
    try {
      final logins = await _service?.trackerLogins() ?? [];
      await Future.wait([
        for (final login in logins)
          _api.setSeasonWatched(login, show, season, episodes, watched: watched)
      ]);
      invalidate();
    } catch (_) {}
  }

  static Future<void> setLocalWatched(StorageService storage, String id,
      {required bool watched, int durationSeconds = 0}) async {
    var duration = storage.getLastDuration(id);
    if (duration <= 0 || storage.isResumeFraction(id)) {
      duration = durationSeconds > 0 ? durationSeconds * 1000 : 1;
    }
    await storage.clearResumeFraction(id);
    if (watched) await storage.setLastDuration(id, duration);
    await storage.setLastPosition(id, watched ? duration : 0);
  }

  Future<bool> _markWatched(StorageService storage, String id) async {
    if (storage.isFullyWatched(id)) return false;
    var duration = storage.getLastDuration(id);
    if (duration <= 0 || storage.isResumeFraction(id)) duration = 1;
    await storage.clearResumeFraction(id);
    await storage.setLastDuration(id, duration);
    await storage.setLastPosition(id, duration);
    return true;
  }

  Future<bool> _resumeAt(
      StorageService storage, String id, double percent) async {
    if (storage.getLastPosition(id) > 0 || percent <= 0 || percent >= 95) {
      return false;
    }
    final duration = storage.getLastDuration(id);
    if (duration > 1) {
      await storage.setLastPosition(id, (duration * percent / 100).round());
    } else {
      await storage.setResumeFraction(id, percent / 100);
    }
    return true;
  }
}

class TrackerPausedMovie {
  const TrackerPausedMovie(
      {required this.channel, required this.pausedAt, required this.progress});

  final Channel channel;
  final DateTime pausedAt;

  final double progress;
}
