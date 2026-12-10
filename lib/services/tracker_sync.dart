import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import 'archive_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'tracker_api.dart';

/// Brings the viewer's Trakt / Simkl history *into* the app: episodes and
/// movies watched elsewhere get the app's own "watched" mark, and items
/// paused elsewhere get a resume point — both written into the saved
/// positions every screen already reads (progress bars, checkmarks, Next
/// Up, Continue Watching, resume), so no screen needs its own sync code.
///
/// Matching is by IMDb id (Media Hub) or TMDB id (IPTV titles, from the
/// provider's catalog). Only fills in: never clears a local mark, never
/// overwrites a local resume point. The other direction (plays, marks
/// made here) goes out through `WatchTracker` / [setWatched].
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

  /// Whose history [_cached] is: each profile can have its own accounts
  /// (Discord, 2026-11-26), so another profile's never fills this one's.
  String? _cachedFor;
  Future<TrackerHistory?>? _inFlight;

  /// Drop the cache (a play just finished, an account was connected).
  void invalidate() {
    _cached = null;
    _cachedAt = null;
    _cachedFor = null;
  }

  static String _whose(List<TrackerLogin> logins) => [
        for (final l in logins) '${l.kind.name}:${l.userName}:${l.accessToken}'
      ].join('|');

  /// The profile in use's accounts' history merged; null when it has none.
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

  /// Fills in a show's episodes ([episodes]: channel id -> (season,
  /// episode)) from the trackers. True when anything changed (redraw).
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

  /// Same for one movie's channel.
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

  /// The provider's movies (by their catalog TMDB id): watched ones get
  /// their checkmark and paused ones join Continue Watching without being
  /// opened first. Run in the background after startup / connecting.
  Future<int> applyToCatalog(
          StorageService storage, Iterable<Channel> movies) =>
      applyToMovieIds(storage, [for (final c in movies) (c.id, c.tmdbId)]);

  /// [applyToCatalog] for (channel id, TMDB id) pairs. [pausedOut] gets
  /// every catalog movie a tracker holds as paused (id, the pause).
  Future<int> applyToMovieIds(
      StorageService storage, Iterable<(String, String?)> movies,
      {List<(String, PausedItem)>? pausedOut}) async {
    final h = await history();
    if (h == null || (h.movies.isEmpty && h.paused.isEmpty)) return 0;
    var n = 0;
    var i = 0;
    for (final (id, tmdb) in movies) {
      // Yield now and then: a catalog can be tens of thousands of titles.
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

  /// [applyToCatalog] over every enabled playlist's movies, in the
  /// background (after startup, after connecting an account). Nothing to
  /// do — and nothing fetched — when no account is connected.
  Future<void> syncCatalog(
      StorageService storage, PlaylistManager playlist) async {
    try {
      if ((await _service?.trackerLogins())?.isEmpty ?? true) {
        // Disconnected: none of its movies stay.
        if (_pausedMovies.isNotEmpty) {
          _pausedMovies = const [];
          pausedMoviesChanged.value++;
        }
        return;
      }
      // Every movie in the catalog database, not only the categories the
      // launch pre-load reached by now (it runs 20 s after the splash; a
      // big catalog takes minutes), plus loaded ones the database lacks.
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

  // ---- Trakt's paused movies in Continue Watching -------------------------

  /// The catalog movies the viewer's trackers hold as paused, newest pause
  /// first (at most [_pausedMax]), the viewer can see: Home's and Movies'
  /// Continue Watching show them among this device's own plays (cillfog,
  /// Discord, 2026-12-08: paused on the phone, nothing on the TV). Made
  /// once at the end of [syncCatalog], never while a page builds.
  List<TrackerPausedMovie> pausedMoviesFor(String viewerId) {
    if (_pausedFor != viewerId) return const [];
    final canSee = _canSee;
    if (canSee == null) return _pausedMovies;
    // Asked again: a group may have been hidden or locked since the pass.
    return [
      for (final m in _pausedMovies)
        if (canSee(m.channel)) m
    ];
  }

  bool Function(Channel)? _canSee;

  /// Changes when [pausedMoviesFor]'s list does (Home redraws its rows).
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

  /// [StorageService.getTraktPausedHidden]'s entry for "Continue Watching
  /// cleared": every pause up to then.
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
    // Another profile came up meanwhile: not this list.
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

  /// Another profile came up: its own paused movies (and its resume
  /// points / marks), [delay] after the switch so the new profile's pages
  /// draw first. Reuses [history]'s 5-minute cache: no Trakt / Simkl
  /// request when the profile's accounts were read lately.
  Future<void> viewerChanged(StorageService storage, PlaylistManager playlist,
      {Duration delay = const Duration(seconds: 3)}) async {
    final viewer = storage.getActiveViewerId();
    await Future<void>.delayed(delay);
    // Switched again meanwhile: that switch runs its own.
    if (storage.getActiveViewerId() != viewer) return;
    await syncCatalog(storage, playlist);
  }

  /// The Movies tab's Continue Watching: [local] (this device's plays,
  /// newest first) with [pausedMoviesFor]'s movies it doesn't hold, each
  /// before the first play here older than its pause (a play from before
  /// play times were kept counts as newer). Cheap: at most [_pausedMax].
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

  /// Takes [channelId] off Continue Watching until the tracker holds a
  /// pause newer than now (hold OK > Remove from history, for a play here
  /// too: its own pause on the tracker would bring it straight back).
  Future<void> hidePausedMovie(StorageService storage, String channelId) async {
    final listed =
        _pausedMovies.where((m) => m.channel.id == channelId).toList();
    await _hidePaused(storage, channelId, listed);
  }

  /// Continue Watching cleared: no pause from before now comes back.
  Future<void> hideAllPausedMovies(StorageService storage) =>
      _hidePaused(storage, _allPaused, _pausedMovies);

  Future<void> _hidePaused(
      StorageService storage, String key, List<TrackerPausedMovie> gone) async {
    // A box whose clock is behind: a pause on screen still counts as seen.
    var at = DateTime.now().millisecondsSinceEpoch;
    for (final m in gone) {
      at = math.max(at, m.pausedAt.millisecondsSinceEpoch);
    }
    final hidden = storage.getTraktPausedHidden()
      ..remove(key)
      ..[key] = at;
    // The oldest go: a few hundred at most.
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

  /// Marks [item] watched / unwatched on every connected account (the
  /// hold-OK toggle on an episode). Best effort, in the background.
  Future<void> setWatched(TrackedItem item, {required bool watched}) async {
    final service = _service;
    if (service == null || !item.hasIds) return;
    final logins = await service.trackerLogins();
    await Future.wait([
      for (final l in logins) _api.setWatched(l, item, watched: watched),
    ]);
    invalidate();
  }

  /// The app's own "watched" (position = duration). Leaves an existing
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
    } catch (_) {/* Same best-effort behavior as a single episode. */}
  }

  /// Set rather than toggle, so a season operation also handles mixed states.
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

  /// The app's own "watched" (position = duration). Leaves an existing
  /// mark alone. 1 ms stands in for an unknown duration (same as the
  /// series page's hold-OK toggle); the next play writes the real one.
  Future<bool> _markWatched(StorageService storage, String id) async {
    if (storage.isFullyWatched(id)) return false;
    var duration = storage.getLastDuration(id);
    if (duration <= 0 || storage.isResumeFraction(id)) duration = 1;
    await storage.clearResumeFraction(id);
    await storage.setLastDuration(id, duration);
    await storage.setLastPosition(id, duration);
    return true;
  }

  /// A resume point at [percent] — only where there's none locally.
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

/// A catalog movie paused on a tracker ([TrackerSync.pausedMoviesFor]).
class TrackerPausedMovie {
  const TrackerPausedMovie(
      {required this.channel, required this.pausedAt, required this.progress});

  final Channel channel;
  final DateTime pausedAt;

  /// 0-1.
  final double progress;
}
