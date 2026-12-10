import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_discovery_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/watch_tracker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Cache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;
  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
  @override
  Future<void> clear() async {}
  @override
  Future<void> deleteSource(String sourceKey) async {}
}

Channel _movie(String id, String name, {String? tmdb}) => Channel(
    id: 'p::xt_vod_$id',
    rawId: 'xt_vod_$id',
    playlistId: 'p',
    name: name,
    group: 'Movies',
    url: 'https://example.test/movie/$id.mkv',
    tmdbId: tmdb);

/// cillfog (Discord, 2026-12-08): an IPTV movie paused on the phone never
/// reached Trakt. A provider movie without a TMDB id was never reported:
/// now the exact title / year match on TMDB, with the viewer's key.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> tmdbAsked;
  late List<Map<String, dynamic>> scrobbled;
  late String? key;
  late ArchiveService service;
  Completer<void>? tmdbGate;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    tmdbAsked = [];
    scrobbled = [];
    key = 'K';
    final tmdb = MockClient((req) async {
      tmdbAsked.add(req.url.queryParameters['query'] ?? req.url.path);
      final query = req.url.queryParameters['query'];
      await tmdbGate?.future;
      final results = switch (query) {
        'The Matrix' => [
            {
              'id': 603,
              'title': 'The Matrix',
              'release_date': '1999-03-30',
              'adult': false
            }
          ],
        // Two films of that name that year: no guess.
        'Twins' => [
            {'id': 1, 'title': 'Twins', 'release_date': '1988-12-09'},
            {'id': 2, 'title': 'Twins', 'release_date': '1988-01-01'},
          ],
        _ => const [],
      };
      return http.Response(jsonEncode({'results': results}), 200);
    });
    final trakt = MockClient((req) async {
      if (req.url.path.startsWith('/scrobble/')) {
        scrobbled.add({
          'path': req.url.path,
          ...jsonDecode(req.body) as Map<String, dynamic>
        });
        return http.Response('{}', 201);
      }
      return http.Response('[]', 200);
    });
    final api = TrackerApi(client: trakt);
    service = ArchiveService(storage,
        api: ArchiveApiService(client: trakt), cache: _Cache(), trackers: api);
    WatchTracker.instance.attach(service,
        api: api,
        tmdbKey: () => key,
        lookup: ArchiveDiscoveryService(client: tmdb));
    await service.addTracker(const TrackerLogin(
        kind: TrackerKind.trakt, accessToken: 'TA', userName: 'ann'));
  });

  tearDown(() => service.dispose());

  test('a movie without a TMDB id is matched once and reported', () async {
    final matrix = _movie('1', 'The Matrix (1999)');
    await WatchTracker.instance.startedChannel(matrix);
    expect(WatchTracker.instance.itemFor(matrix.id)?.tmdb, '603');
    expect(scrobbled.single['path'], '/scrobble/start');
    expect(scrobbled.single['movie'], {
      'ids': {'tmdb': 603}
    });
    await WatchTracker.instance.stopped(
        matrix.id, const Duration(minutes: 30), const Duration(minutes: 100));
    expect(scrobbled.last['path'], '/scrobble/pause');
    expect(scrobbled.last['progress'], 30.0);

    // The next play of it asks TMDB nothing.
    await WatchTracker.instance.startedChannel(matrix);
    expect(tmdbAsked, ['The Matrix']);
  });

  test('no key, an ambiguous match or the provider\'s own id: no lookup',
      () async {
    key = null;
    final heat = _movie('2', 'Heat (1995)');
    await WatchTracker.instance.startedChannel(heat);
    expect(WatchTracker.instance.isTracked(heat.id), isFalse);
    expect(tmdbAsked, isEmpty);

    key = 'K';
    final twins = _movie('3', 'Twins (1988)');
    await WatchTracker.instance.startedChannel(twins);
    expect(WatchTracker.instance.isTracked(twins.id), isFalse);

    final own = _movie('4', 'Alien (1979)', tmdb: '348');
    await WatchTracker.instance.startedChannel(own);
    expect(WatchTracker.instance.itemFor(own.id)?.tmdb, '348');
    expect(tmdbAsked, ['Twins']);
  });

  test('closed before TMDB answers: the pause is told, never a late start',
      () async {
    final gate = tmdbGate = Completer<void>();
    final matrix = _movie('9', 'The Matrix (1999)');
    final starting = WatchTracker.instance.startedChannel(matrix);
    final stopping = WatchTracker.instance.stopped(
        matrix.id, const Duration(minutes: 30), const Duration(minutes: 100));
    gate.complete();
    await Future.wait([starting, stopping]);
    expect(scrobbled.map((s) => s['path']), ['/scrobble/pause']);
    expect(scrobbled.single['progress'], 30.0);
    tmdbGate = null;
  });

  test('only a provider movie is looked up', () {
    expect(WatchTracker.isProviderMovie(_movie('5', 'Film')), isTrue);
    final episode = Channel(
        id: 'p::xt_ep_9',
        rawId: 'xt_ep_9',
        playlistId: 'p',
        name: 'S1E1 — Pilot',
        group: 'Show',
        url: 'https://example.test/series/9.mkv',
        seriesId: 4);
    expect(WatchTracker.isProviderMovie(episode), isFalse);
    final live = Channel(
        id: 'p::xt_live_1',
        rawId: 'xt_live_1',
        playlistId: 'p',
        name: 'TSN',
        group: 'Sports',
        url: 'https://example.test/live/1.ts');
    expect(WatchTracker.isProviderMovie(live), isFalse);
  });
}
