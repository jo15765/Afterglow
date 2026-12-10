import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/archive_api_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/tracker_sync.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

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
}

/// The viewer sees every movie but [hidden].
class _Playlist extends GuidePlaylist {
  _Playlist(super.storage, this.movies, {this.hidden = const {}});
  final Map<String, Channel> movies;
  final Set<String> hidden;

  @override
  Future<List<(String, String)>> catalogMovieTmdbIds() async => [
        for (final c in movies.values)
          if (c.tmdbId case final t?) (c.id, t)
      ];

  @override
  Future<List<Channel>> visibleVodByIds(List<String> ids) async => [
        for (final id in ids)
          if (movies[id] case final c? when canSeeMovie(c)) c
      ];

  @override
  bool canSeeMovie(Channel movie) => !hidden.contains(movie.id);
}

Channel _movie(int id, String name) => Channel(
    id: 'p::xt_vod_$id',
    rawId: 'xt_vod_$id',
    playlistId: 'p',
    name: name,
    group: 'Movies',
    url: 'https://example.com/movie/$id.mkv');

PausedItem _paused(DateTime at, {double progress = 40}) => PausedItem(
    type: ArchiveType.movie, title: 't', progress: progress, pausedAt: at);

/// cillfog (Discord, 2026-12-08): a movie paused on the phone (Trakt) never
/// showed in the TV's Continue Watching, which lists this device's plays.
void main() {
  final heat = _movie(5, 'Heat'), ronin = _movie(6, 'Ronin');
  final thief = _movie(7, 'Thief'), alien = _movie(8, 'Alien');
  final now = DateTime.now();

  Future<StorageService> storage() async {
    SharedPreferences.setMockInitialValues({});
    final s = ZapStorage();
    await s.init();
    return s;
  }

  test(
      'the pass keeps the visible paused movies; Remove hides one until '
      'it is paused again', () async {
    final s = await storage();
    final playlist = _Playlist(s, {
      for (final c in [ronin, thief, alien]) c.id: c
    }, hidden: {
      alien.id
    });
    final sync = TrackerSync.instance;
    await sync.keepPausedMovies(s, playlist, [
      (thief.id, _paused(now.subtract(const Duration(days: 2)))),
      (ronin.id, _paused(now)),
      (alien.id, _paused(now)), // in a group this viewer doesn't see
      (heat.id, _paused(now, progress: 97)), // as good as watched
    ]);
    List<String> names() => [
          for (final m in sync.pausedMoviesFor(s.getActiveViewerId()))
            m.channel.name
        ];
    expect(names(), ['Ronin', 'Thief']);
    expect(sync.pausedMoviesFor('another profile'), isEmpty);

    await sync.hidePausedMovie(s, ronin.id);
    expect(names(), ['Thief']);
    // The next pass: still hidden at that pause, back at a newer one.
    await sync.keepPausedMovies(
        s, playlist, [(ronin.id, _paused(now)), (thief.id, _paused(now))]);
    expect(names(), ['Thief']);
    await sync.keepPausedMovies(s, playlist, [
      (ronin.id, _paused(now.add(const Duration(hours: 1)))),
    ]);
    expect(names(), ['Ronin']);
    playlist.dispose();
  });

  test('a profile switch runs the pass again, from the fresh history',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final s = await storage();
    var reads = 0;
    final trakt = MockClient((req) async {
      if (req.url.path == '/sync/playback') {
        reads++;
        return http.Response(
            jsonEncode(req.url.queryParameters['page'] == '1'
                ? [
                    {
                      'progress': 40.0,
                      'paused_at': now.toIso8601String(),
                      'type': 'movie',
                      'movie': {
                        'title': 'Ronin',
                        'ids': {'tmdb': 8195, 'trakt': 1}
                      }
                    }
                  ]
                : []),
            200);
      }
      return http.Response('[]', 200);
    });
    final api = TrackerApi(client: trakt);
    final service = ArchiveService(s,
        api: ArchiveApiService(client: trakt), cache: _Cache(), trackers: api);
    TrackerSync.instance.attach(service, api: api);
    TrackerSync.instance.invalidate();
    await service.addTracker(
        const TrackerLogin(kind: TrackerKind.trakt, accessToken: 'TA'));
    final withId = Channel(
        id: ronin.id,
        rawId: ronin.rawId,
        playlistId: 'p',
        name: 'Ronin',
        group: 'Movies',
        url: ronin.url,
        tmdbId: '8195');
    final playlist = _Playlist(s, {withId.id: withId});
    // The Media Hub's own rows read Trakt after an account is added.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    reads = 0;
    TrackerSync.instance.invalidate();
    await TrackerSync.instance.syncCatalog(s, playlist);
    final oneRead = reads; // its pages
    expect(oneRead, greaterThan(0));
    TrackerSync.instance.debugSetPausedMovies('nobody', const []);

    await TrackerSync.instance.viewerChanged(s, playlist, delay: Duration.zero);
    expect(reads, oneRead, reason: 'the history read a moment ago is reused');
    expect(
        TrackerSync.instance
            .pausedMoviesFor(s.getActiveViewerId())
            .map((m) => m.channel.name),
        ['Ronin']);

    // Switched again before the pass: that switch runs its own.
    TrackerSync.instance.debugSetPausedMovies('nobody', const []);
    final pending = TrackerSync.instance
        .viewerChanged(s, playlist, delay: const Duration(milliseconds: 50));
    final main = s.getActiveViewerId();
    await s.setActiveViewerId('another');
    await pending;
    await s.setActiveViewerId(main);
    expect(TrackerSync.instance.pausedMoviesFor(main), isEmpty);
    playlist.dispose();
    service.dispose();
  });

  test('Remove sticks for a movie played here; a later hidden group too',
      () async {
    final s = await storage();
    final hidden = <String>{};
    final playlist = _Playlist(
        s,
        {
          for (final c in [ronin, thief]) c.id: c
        },
        hidden: hidden);
    final playback = PlaybackService(s, playlist);
    final sync = TrackerSync.instance;
    final pauses = [
      (ronin.id, _paused(now.subtract(const Duration(hours: 1)))),
      (thief.id, _paused(now.subtract(const Duration(hours: 2)))),
    ];
    List<String> names() => [
          for (final m in sync.pausedMoviesFor(s.getActiveViewerId()))
            m.channel.name
        ];
    await sync.keepPausedMovies(s, playlist, pauses);
    expect(names(), ['Ronin', 'Thief']);

    // Hidden or locked after the pass.
    hidden.add(thief.id);
    expect(names(), ['Ronin']);
    hidden.clear();

    // Played here, then removed: its pause on the tracker stays away.
    await playback.recordWatched(ronin);
    await playback.removeFromHistory(ronin);
    expect(names(), ['Thief']);
    await sync.keepPausedMovies(s, playlist, pauses);
    expect(names(), ['Thief']);

    // Continue Watching cleared: none of the old pauses.
    await playback.clearRecentlyPlayed(live: false);
    await sync.keepPausedMovies(s, playlist, pauses);
    expect(names(), isEmpty);
    // No playback.dispose(): it calls the wake lock plugin, absent here.
    playlist.dispose();
  });

  test('Movies: placed by the time of the pause; a play here wins', () async {
    final s = await storage();
    await s.setPlayedAt(
        heat.id, now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch);
    await s.setPlayedAt(
        thief.id, now.subtract(const Duration(days: 3)).millisecondsSinceEpoch);
    TrackerSync.instance.debugSetPausedMovies(s.getActiveViewerId(), [
      TrackerPausedMovie(
          channel: ronin,
          pausedAt: now.subtract(const Duration(days: 1)),
          progress: 0.4),
      // Played here too: this device's card.
      TrackerPausedMovie(channel: heat, pausedAt: now, progress: 0.9),
    ]);
    // Newest first: Heat (3 h ago), an older play with no time, Thief.
    final local = [heat, alien, thief];
    expect(
        TrackerSync.instance
            .withPausedMovies(local, s)
            .map((c) => c.name)
            .toList(),
        ['Heat', 'Alien', 'Ronin', 'Thief']);
  });

  testWidgets('Home: one Continue Watching row, the Trakt movie by its time',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues(
        {AppConstants.keyArchiveSources: jsonEncode([])});
    final s = ZapStorage();
    await s.init();
    await s.setHomeRows([
      'continue',
      'hub_continue',
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.continueWatching &&
            kind != HomeRowKind.hubContinue)
          '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(s);
    final playback = PlaybackService(s, playlist);
    final prefs = AppPreferences(s);
    await prefs.init();
    prefs.isTelevision = true;
    final viewers = ViewerProfileService(s, playlist, playback);
    final epg = EpgService(s);
    final archive = ArchiveService(s, cache: _Cache());

    // Heat played here (its time kept), then Thief: Thief is newest.
    for (final c in [heat, thief]) {
      await playback.recordWatched(c);
      await s.setLastPosition(c.id, 60000);
      await s.setLastDuration(c.id, 600000);
    }
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(s.getPlayedAt().keys, containsAll([heat.id, thief.id]));
    // The plays' times, apart: Heat 3 h ago, Thief 1 h ago.
    final at = DateTime.now();
    await s.setPlayedAt(
        heat.id, at.subtract(const Duration(hours: 3)).millisecondsSinceEpoch);
    await s.setPlayedAt(
        thief.id, at.subtract(const Duration(hours: 1)).millisecondsSinceEpoch);
    // Ronin paused on the phone between the two plays.
    await s.setResumeFraction(ronin.id, 0.4);
    TrackerSync.instance.debugSetPausedMovies(s.getActiveViewerId(), [
      TrackerPausedMovie(
          channel: ronin,
          pausedAt: at.subtract(const Duration(hours: 2)),
          progress: 0.4),
    ]);

    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: s),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider<ArchiveService>.value(value: archive),
    ], child: const MaterialApp(home: HomeScreen())));
    await tester.pumpAndSettle();

    final cards = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HomeCard',
        description: 'Home card');
    Finder card(String text) =>
        find.descendant(of: cards, matching: find.text(text));
    double left(String text) => tester.getTopLeft(card(text)).dx;
    expect(card('Ronin'), findsOneWidget);
    expect(left('Thief'), lessThan(left('Ronin')));
    expect(left('Ronin'), lessThan(left('Heat')));

    // Hold OK > Remove from history: off until Trakt has a newer pause.
    await tester.longPress(card('Ronin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from history'));
    await tester.pumpAndSettle();
    expect(card('Ronin'), findsNothing);
    expect(s.getTraktPausedHidden().keys, [ronin.id]);

    await tester.pumpWidget(const SizedBox.shrink());
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
  });
}
