import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/watch_tracker.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Critical (Discord, 2026-12-04): "How do I update my continue watching on
/// trakt list .. it doesn't match what's currently on trakt". The row read
/// only Trakt's paused items (`/sync/playback`), while Trakt's own Continue
/// Watching is its Up Next (shows part-way through, whatever was watched to
/// the end); and the row was kept 12 hours, closing the app didn't help.
const _login = TrackerLogin(kind: TrackerKind.trakt, accessToken: 'TA');

Map<String, Object?> _show(String imdb, String title, int trakt) => {
      'title': title,
      'year': 2024,
      'ids': {'imdb': imdb, 'trakt': trakt, 'tmdb': trakt + 1000},
    };

Map<String, Object?> _pausedEpisode(
        String imdb, String title, int trakt, String at) =>
    {
      'progress': 35.0,
      'paused_at': at,
      'type': 'episode',
      'episode': {'season': 1, 'number': 3},
      'show': _show(imdb, title, trakt),
    };

/// Trakt with: Up Next = Bravo (watched to the end this morning) and Alpha
/// (last watched Dec 1); paused = Alpha S1E3 (Dec 3), Charlie (dropped on
/// Trakt), Delta (just started, paused today), a film.
http.Client _trakt(List<String> asked, {bool upNextFails = false}) =>
    MockClient((req) async {
      asked.add('${req.method} ${req.url.path}'
          '${req.url.query.isEmpty ? '' : '?${req.url.query}'}');
      final q = req.url.queryParameters;
      final page = int.tryParse(q['page'] ?? '') ?? 1;
      Object? body;
      switch (req.url.path) {
        case '/sync/playback':
          body = page > 1
              ? []
              : [
                  _pausedEpisode(
                      'tt1001', 'Alpha', 11, '2026-12-03T20:00:00.000Z'),
                  _pausedEpisode(
                      'tt1003', 'Charlie', 33, '2026-12-02T20:00:00.000Z'),
                  _pausedEpisode(
                      'tt1004', 'Delta', 44, '2026-12-04T10:00:00.000Z'),
                  {
                    'progress': 50.0,
                    'paused_at': '2026-12-04T08:00:00.000Z',
                    'type': 'movie',
                    'movie': {
                      'title': 'Film',
                      'year': 2025,
                      'ids': {'imdb': 'tt5000', 'trakt': 50}
                    }
                  },
                ];
        case '/sync/progress/up_next_nitro':
          if (upNextFails) return http.Response('', 500);
          expect(q['intent'], 'continue');
          body = page > 1
              ? []
              : [
                  {
                    'show': _show('tt1002', 'Bravo', 22),
                    'progress': {
                      'aired': 10,
                      'completed': 4,
                      'last_watched_at': '2026-12-04T09:00:00.000Z',
                      'next_episode': {'season': 2, 'number': 5},
                    },
                  },
                  {
                    'show': _show('tt1001', 'Alpha', 11),
                    'progress': {
                      'aired': 8,
                      'completed': 2,
                      'last_watched_at': '2026-12-01T09:00:00.000Z',
                      'next_episode': {'season': 1, 'number': 3},
                    },
                  },
                ];
        case '/users/hidden/dropped':
          body = page > 1
              ? []
              : [
                  {
                    'hidden_at': '2026-11-01T00:00:00.000Z',
                    'type': 'show',
                    'show': _show('tt1003', 'Charlie', 33),
                  }
                ];
        case '/users/hidden/progress_watched':
          body = [];
        case '/sync/watchlist/shows' || '/sync/watchlist/movies':
          body = [];
        case '/shows/trending' || '/movies/trending':
          body = [];
        default:
          if (req.url.path.startsWith('/scrobble/')) {
            return http.Response('{}', 201);
          }
          return http.Response('', 404);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200,
          headers: {'content-type': 'application/json'});
    });

const _shows = ArchiveCatalog(
    type: ArchiveType.series,
    id: 'trakt.playback',
    name: 'Continue watching on Trakt');
const _movies = ArchiveCatalog(
    type: ArchiveType.movie,
    id: 'trakt.playback',
    name: 'Continue watching on Trakt');

/// A cache whose every catalog was saved [age] ago, with one title in it.
class _AgedCache extends ArchiveCache {
  _AgedCache(this.age);
  final Duration age;
  final written = <String>[];
  @override
  Future<List<ArchiveMeta>> read(String k, ArchiveCatalog c) async => const [
        ArchiveMeta(id: 'tt0000001', type: ArchiveType.movie, name: 'Old')
      ];
  @override
  Future<DateTime?> fetchedAt(String k, ArchiveCatalog c) async =>
      DateTime.now().subtract(age);
  @override
  Future<void> write(String k, ArchiveCatalog c, List<ArchiveMeta> i) async =>
      written.add('${c.type.name}:${c.id}');
  @override
  Future<void> clear() async {}
  @override
  Future<void> deleteSource(String k) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("the row's shows", () {
    test("Trakt's Up Next + paused episodes, latest first, dropped left out",
        () async {
      final asked = <String>[];
      final api = TrackerApi(client: _trakt(asked));
      final shows = await api.fetchCatalog(_login, _shows);
      // Delta paused today 10:00; Bravo watched to the end 09:00 (only in
      // Up Next: the old row never had it); Alpha paused Dec 3 (newer than
      // its Up Next watch). Charlie: dropped on Trakt.
      expect(shows.map((m) => m.name), ['Delta', 'Bravo', 'Alpha']);
      expect(shows.first.id, 'tt1004');
      expect(shows.first.type, ArchiveType.series);
      expect(shows.first.posterUrl, contains('tt1004'));
      expect(asked.where((a) => a.contains('up_next_nitro')), hasLength(1),
          reason: 'a short page is the last');
    });

    test('Up Next unavailable: the paused episodes, as before', () async {
      final asked = <String>[];
      final api = TrackerApi(client: _trakt(asked, upNextFails: true));
      final shows = await api.fetchCatalog(_login, _shows);
      expect(shows.map((m) => m.name), ['Delta', 'Alpha', 'Charlie']);
      expect(asked.where((a) => a.contains('/users/hidden')), isEmpty);
    });

    test('films: the paused ones only (no Up Next asked)', () async {
      final asked = <String>[];
      final api = TrackerApi(client: _trakt(asked));
      final films = await api.fetchCatalog(_login, _movies);
      expect(films.map((m) => m.id), ['tt5000']);
      expect(asked.where((a) => a.contains('up_next')), isEmpty);
    });

    test('Simkl: unchanged (paused items only)', () {
      final shows = TrackerApi.continueShows([
        PausedItem(
            type: ArchiveType.series,
            title: 'Echo',
            progress: 20,
            pausedAt: DateTime.utc(2026, 12, 1),
            imdb: 'tt1005'),
        PausedItem(
            type: ArchiveType.series,
            title: 'No IMDb id',
            progress: 20,
            pausedAt: DateTime.utc(2026, 12, 2)),
      ], null);
      expect(shows.map((m) => m.name), ['Echo']);
    });
  });

  group('the row refreshes', () {
    late StorageService storage;
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources: '[]',
      });
      storage = StorageService();
      await storage.init();
    });

    Future<void> settle(ArchiveService archive) async {
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (!archive.refreshing) return;
      }
    }

    Future<(ArchiveService, _AgedCache, List<String>)> hub(Duration age) async {
      final asked = <String>[];
      final cache = _AgedCache(age);
      final archive = ArchiveService(storage,
          cache: cache, trackers: TrackerApi(client: _trakt(asked)));
      addTearDown(archive.dispose);
      await archive.addTracker(const TrackerLogin(
          kind: TrackerKind.trakt, accessToken: 'TA', userName: 'ann'));
      // Adding the account loads its rows: let that finish, then the rows
      // are in memory as after the Media Hub opened.
      await settle(archive);
      await archive.open();
      await settle(archive);
      cache.written.clear();
      asked.clear();
      return (archive, cache, asked);
    }

    test('after 5 minutes (the other Trakt rows after 12 hours)', () async {
      final (archive, cache, _) = await hub(const Duration(minutes: 6));
      await archive.refresh();
      await settle(archive);
      expect(cache.written..sort(),
          ['movie:trakt.playback', 'series:trakt.playback']);

      final (fresh, freshCache, _) = await hub(const Duration(minutes: 4));
      await fresh.refresh();
      await settle(fresh);
      expect(freshCache.written, isEmpty);
    });

    test('right after a play here stops or pauses', () async {
      final (archive, cache, asked) = await hub(const Duration(minutes: 1));
      WatchTracker.instance
        ..attach(archive, api: TrackerApi(client: _trakt(asked)))
        ..register('archive::ep', const TrackedItem.movie('tt5000'));
      await WatchTracker.instance.stopped('archive::ep',
          const Duration(minutes: 30), const Duration(minutes: 100));
      for (var i = 0; i < 20 && cache.written.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(asked.first, startsWith('POST /scrobble/pause'));
      expect(cache.written..sort(),
          ['movie:trakt.playback', 'series:trakt.playback']);
      expect(
          archive
              .rows(ArchiveType.series)
              .firstWhere((r) => r.catalog.id == 'trakt.playback')
              .items
              .map((m) => m.name),
          ['Delta', 'Bravo', 'Alpha']);
    });
  });
}
