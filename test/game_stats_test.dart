import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/sports_live_list_screen.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/game_reminders.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playing_game.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/desktop_platform.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';

import 'native_live_zap_test.dart' show ZapController, ZapStorage, ZapPlaylist;

/// Game stats (Kal-el23, Discord, 2026-12-05: "add a Game Stats option to
/// the bottom menu while watching a game? and the game options menu in
/// Sports Trak? ... possibly have them displayed in full screen").

const _league = SportsLeague(
    id: 'nhl',
    espnPath: 'hockey/nhl',
    name: 'Hockey',
    shortName: 'NHL',
    logoUrl: '');

SportsGame _game(String id, GameState state, {DateTime? start}) => SportsGame(
      id: id,
      league: _league,
      start: start ?? DateTime.now(),
      state: state,
      statusText: state == GameState.live ? '2nd 12:10' : 'Scheduled',
      home: const SportsTeam(
          id: 'mtl',
          name: 'Montreal Canadiens',
          shortName: 'Canadiens',
          abbreviation: 'MTL',
          score: '2'),
      away: const SportsTeam(
          id: 'tor',
          name: 'Toronto Maple Leafs',
          shortName: 'Maple Leafs',
          abbreviation: 'TOR',
          score: '1'),
    );

Channel _live(String rawId, String name) => Channel(
    id: 'p::$rawId',
    rawId: rawId,
    playlistId: 'p',
    name: name,
    group: 'Sports',
    url: 'https://example.com/$rawId');

/// Scores without a network: the game and its summary.
class _Feed extends SportsService {
  _Feed({this.games = const [], this.summary})
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));
  final List<SportsGame> games;
  final SportsGameSummary? summary;

  /// Today's only: Sports Trak shows the next days in rows of their own.
  @override
  Future<List<SportsGame>> gamesForDay(
          List<SportsLeague> leagues, DateTime day) async =>
      day.day == DateTime.now().day ? games : const [];

  @override
  Future<SportsGameSummary?> gameSummary(SportsGame game,
          {bool fresh = false}) async =>
      summary;

  @override
  bool hasReliableSchedule(SportsLeague league, DateTime day) => true;

  @override
  Future<DateTime?> nextGameStart(SportsLeague league, DateTime day) async =>
      null;
}

class _VideoPlatform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int textureId) => const SizedBox();
  @override
  Future<void> dispose(int textureId) async {}
}

class _Controller extends ZapController {
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

/// Records what plays (no stream opens in a test).
class _PlayerPlayback extends PlaybackService {
  _PlayerPlayback(super.storage, super.playlist);
  final List<Channel> plays = [];
  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel);
    // Never mid-build: PlayerScreen.initState plays its channel.
    await Future<void>.value();
    currentChannel = channel;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(PlayingGame.debugReset);

  group('PlayingGame', () {
    final tsn1 = _live('tsn1', 'TSN 1');
    final game = _game('g1', GameState.live);

    test('keeps each channel\'s last lookup, found or not', () {
      var ticks = 0;
      void tick() => ticks++;
      PlayingGame.changes.addListener(tick);
      addTearDown(() => PlayingGame.changes.removeListener(tick));

      expect(PlayingGame.on(tsn1.id), isNull);
      final found = PlayingGame.record(tsn1.id,
          (game: game, sources: [ChannelMatch(tsn1, MatchReason.pick, 1000)]));
      expect(found?.game.id, 'g1');
      expect(PlayingGame.on(tsn1.id)?.game.id, 'g1');
      expect(PlayingGame.on('p::other'), isNull);
      expect(ticks, 1, reason: 'a game appeared');
      // Found again (a refresh): no tick, the players don't rebuild.
      PlayingGame.record(tsn1.id,
          (game: game, sources: [ChannelMatch(tsn1, MatchReason.pick, 1000)]));
      expect(ticks, 1);
      // Too old for the caller: not offered.
      expect(PlayingGame.on(tsn1.id, maxAge: Duration.zero), isNull);
      // The game went away.
      expect(PlayingGame.record(tsn1.id, null), isNull);
      expect(PlayingGame.on(tsn1.id), isNull);
      expect(ticks, 2);
      PlayingGame.record(tsn1.id,
          (game: game, sources: [ChannelMatch(tsn1, MatchReason.pick, 1000)]));
      PlayingGame.forget(tsn1.id);
      expect(PlayingGame.on(tsn1.id), isNull);
      expect(ticks, 4);
    });

    test('a channel may show a live game or one starting within 30 min', () {
      final now = DateTime.now();
      final near = PlayingGame.nearby([
        _game('live', GameState.live, start: now.subtract(_hour)),
        _game('soon', GameState.pre,
            start: now.add(const Duration(minutes: 20))),
        _game('later', GameState.pre, start: now.add(_hour)),
        _game('done', GameState.post, start: now.subtract(_hour * 3)),
      ], now);
      expect([for (final g in near) g.id], ['live', 'soon']);
    });

    test('check: Sports Trak off finds no game (and says so)', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = ZapStorage();
      await storage.init();
      await storage.setSportsOff(true);
      final playlist = ZapPlaylist(storage);
      final epg = EpgService(storage);
      PlayingGame.record(tsn1.id,
          (game: game, sources: [ChannelMatch(tsn1, MatchReason.pick, 1000)]));
      // A fresh lookup is kept: nothing runs.
      await PlayingGame.check(tsn1,
          storage: storage, playlist: playlist, epg: epg);
      expect(PlayingGame.on(tsn1.id), isNotNull);
      // An old one is looked up again.
      await PlayingGame.check(tsn1,
          storage: storage,
          playlist: playlist,
          epg: epg,
          maxAge: Duration.zero);
      expect(PlayingGame.on(tsn1.id), isNull);
      // Movies are never looked up.
      final movie = Channel(
          id: 'p::vod',
          rawId: 'vod',
          playlistId: 'p',
          name: 'Movie',
          group: 'Movies',
          url: 'https://example.com/m.mkv',
          onDemand: true);
      await PlayingGame.check(movie,
          storage: storage, playlist: playlist, epg: epg);
      expect(PlayingGame.on(movie.id), isNull);
      playlist.dispose();
      epg.dispose();
    });
  });

  group('the stats window full screen', () {
    Future<Rect> card(WidgetTester tester, Size size,
        {required bool fullScreen, required bool overStream}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: SportsGameDetailsDialog(
            game: _game('g1', GameState.live),
            matches: const [],
            hideScores: false,
            overStream: overStream,
            fullScreen: fullScreen,
            service: _Feed(summary: const SportsGameSummary()),
          )))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      return tester.getRect(find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first);
    }

    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('uses the whole screen, see-through, at $size',
          (tester) async {
        final full =
            await card(tester, size, fullScreen: true, overStream: true);
        expect(tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
            const Color(0x9E101014));
        // A computer: centred, at most 1280 wide (a 4K monitor).
        final side = isDesktop
            ? ((size.width - SportsGameDetailsDialog.fullScreenMaxWidth) / 2)
                .clamp(16.0, double.infinity)
            : size.width * 0.03;
        expect(full.left, moreOrLessEquals(side));
        expect(full.right, moreOrLessEquals(size.width - side));
        expect(full.top, moreOrLessEquals(size.height * 0.04));
        expect(full.bottom, moreOrLessEquals(size.height * 0.96));
        // The side panel's layout is unchanged: right of the panel.
        await tester.pumpWidget(const SizedBox());
        final beside =
            await card(tester, size, fullScreen: false, overStream: true);
        expect(beside.left,
            moreOrLessEquals(SportsGameDetailsDialog.leftInset + 16));
        expect(full.width, greaterThan(beside.width));
      });
    }

    testWidgets('a narrow phone keeps its own layout', (tester) async {
      final rect = await card(tester, const Size(400, 800),
          fullScreen: true, overStream: true);
      expect(rect.left, moreOrLessEquals(8));
      expect(rect.top, moreOrLessEquals(16));
      expect(tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
          const Color(0xF2121216));
    });
  });

  group('player options row (Android TV)', () {
    final tsn1 = _live('tsn1', 'TSN 1');
    final tsn2 = _live('tsn2', 'TSN 2');
    final game = _game('g1', GameState.live);
    final sources = [
      ChannelMatch(tsn1, MatchReason.pick, 1000),
      ChannelMatch(tsn2, MatchReason.name, 500),
    ];

    Future<void> open(WidgetTester tester,
        {bool sportsOff = false,
        bool hideScores = false,
        required Future<void> Function(
                _PlayerPlayback playback, StorageService storage)
            check}) async {
      final previousPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = _VideoPlatform();
      addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = ZapStorage();
      await storage.init();
      await storage.setSportsOff(sportsOff);
      await storage.setSportsHideScores(hideScores);
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      final playlist = ZapPlaylist(storage);
      final playback = _PlayerPlayback(storage, playlist)
        ..controller = _Controller()
        ..currentChannel = tsn1;
      final epg = EpgService(storage);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
            ChangeNotifierProvider<EpgService>.value(value: epg),
          ],
          child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: PlayerScreen(channel: tsn1))));
      await tester.pumpAndSettle();
      await check(playback, storage);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      playback.dispose();
      playlist.dispose();
      epg.dispose();
      prefs.dispose();
      await tester.pump();
    }

    /// OK = the player bar, Down = the options row (its first tile focused).
    Future<void> optionsRow(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('Sources').hitTestable(), findsOneWidget,
          reason: 'the options row is open');
    }

    bool focusedTile(String label) => find
        .descendant(
            of: find.byWidgetPredicate(
                (w) => w is InkWell && (w.focusNode?.hasPrimaryFocus ?? false)),
            matching: find.text(label))
        .evaluate()
        .isNotEmpty;

    testWidgets('no tile while the channel carries no game', (tester) async {
      // Looked up just now: no game on TSN 1.
      PlayingGame.record(tsn1.id, null);
      await open(tester, check: (playback, _) async {
        await optionsRow(tester);
        expect(find.text('Game stats'), findsNothing);
      });
    });

    testWidgets('Sports Trak off: no tile, even with a game known',
        (tester) async {
      PlayingGame.record(tsn1.id, (game: game, sources: sources));
      await open(tester, sportsOff: true, check: (playback, _) async {
        await optionsRow(tester);
        expect(find.text('Game stats'), findsNothing);
      });
    });

    testWidgets(
        'the game on the channel: the tile after Sources opens its stats full '
        'screen; Watch on plays that channel', (tester) async {
      PlayingGame.record(tsn1.id, null);
      await open(tester, hideScores: true, check: (playback, storage) async {
        await optionsRow(tester);
        expect(find.text('Game stats'), findsNothing);
        // The side panel (or the player's own lookup) finds the game: the
        // tile shows in the open row, after Sources.
        PlayingGame.record(tsn1.id, (game: game, sources: sources));
        await tester.pump();
        expect(find.text('Game stats').hitTestable(), findsOneWidget);
        expect(focusedTile('Channels'), isTrue);
        // Reachable like its neighbours: Right, Right, OK.
        for (final label in ['Sources', 'Game stats']) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(focusedTile(label), isTrue, reason: label);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final stats = tester.widget<SportsGameDetailsDialog>(
            find.byType(SportsGameDetailsDialog));
        expect(stats.fullScreen, isTrue);
        expect(stats.overStream, isTrue);
        expect(stats.game.id, 'g1');
        expect(stats.hideScores, isTrue, reason: 'Hide scores, as set');
        expect(find.text('Sources').hitTestable(), findsNothing,
            reason: 'the options row stepped aside');
        // Its first Watch button has the remote.
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            'sports-details-watch-0');
        // The summary's first load and its one retry a second later.
        await tester.pump(const Duration(seconds: 2));
        await tester.tap(find.text('Watch on TSN 2'));
        await tester.pumpAndSettle();
        expect(find.byType(SportsGameDetailsDialog), findsNothing);
        expect(playback.plays.last.id, tsn2.id);
        // Another source of the game becomes its pick, as in the side panel.
        expect(SportsChannelPicks.load(storage).channelIdFor(game), tsn2.id);
      });
    });
  });

  testWidgets('phone pill: More > Game stats while the caller offers it',
      (tester) async {
    tester.view.physicalSize = const Size(915, 412);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final playback =
        PlaybackService(storage, PlaylistManager(storage, CatalogDatabase()));
    addTearDown(playback.dispose);
    var opened = 0;
    Future<void> pump({required bool offered}) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: AppPreferences(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: Align(
          alignment: Alignment.bottomCenter,
          child: PlayerControls(
            touchLayout: true,
            showActions: true,
            controller: _Controller(),
            title: 'TSN 1',
            channelId: 'c',
            isLive: false,
            onToggleMore: () {},
            onGameStats: offered ? () => opened++ : null,
          ),
        ))),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
    }

    await pump(offered: true);
    await tester.tap(find.text('Game stats'));
    expect(opened, 1);
    await tester.pumpWidget(const SizedBox());
    await pump(offered: false);
    expect(find.text('Game stats'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('Sports Trak game menu', () {
    late StorageService storage;
    late AppPreferences prefs;
    late _SportsPlaylist playlist;
    late _SportsPlayback playback;

    setUp(() async {
      L10n.code = 'en';
      // As test/sports_mode_test.dart sets Sports Trak up.
      SharedPreferences.setMockInitialValues({
        AppConstants.keySportsMode: true,
        AppConstants.keySportsLeagues: [
          'nhl',
          'nfl',
          'nba',
          'mlb',
          'eng.1',
          'uefa.champions',
          'esp.1'
        ],
      });
      storage = ZapStorage();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      playlist = _SportsPlaylist(storage);
      playback = _SportsPlayback(storage, playlist);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => Directory.systemTemp.path);
    });

    tearDown(() {
      playback.dispose();
      playlist.dispose();
      prefs.dispose();
    });

    testWidgets('hold OK on a game > Game stats opens its stats window',
        (tester) async {
      final game = _game('game100', GameState.live);
      playlist.live = [
        Channel(
            id: 'p1::0',
            rawId: '0',
            playlistId: 'p1',
            name: 'Test Sports 0',
            group: 'Sports',
            url: 'https://test/0'),
      ];
      await SportsChannelPicks.load(storage)
          .pickForGame(game, playlist.live.single.id);
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider<EpgService>(
                create: (_) => _SportsEpg(storage)),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
            ChangeNotifierProvider<GoalsAlerts>(
                create: (_) => GoalsAlerts(storage)),
            ChangeNotifierProvider<GameReminders>(
                create: (_) => GameReminders(storage)),
            ChangeNotifierProvider<ViewerProfileService>(
                create: (_) =>
                    ViewerProfileService(storage, playlist, playback)),
          ],
          child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: SportsScreen(
                home: true,
                service: _Feed(
                    games: [game],
                    summary: const SportsGameSummary(teamStats: [
                      ('Shots on goal', '18', '25'),
                    ]))),
          )));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final card = find.byWidgetPredicate((w) =>
          w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
      await tester.longPress(card);
      await tester.pumpAndSettle();
      // On screen as the menu opens, right above Play here (focused): one
      // Up away.
      final stats = find.text('Game stats').hitTestable();
      expect(stats, findsOneWidget);
      final play = find.text('Play here');
      expect(tester.getTopLeft(stats).dy, lessThan(tester.getTopLeft(play).dy));
      String? focusedRow() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TvMenuTile>()
          ?.title;
      expect(focusedRow(), 'Play here');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focusedRow(), 'Game stats');
      await tester.tap(stats);
      await tester.pumpAndSettle();
      final dialog = tester.widget<SportsGameDetailsDialog>(
          find.byType(SportsGameDetailsDialog));
      expect(dialog.game.id, 'game100');
      expect(dialog.fullScreen, isFalse, reason: 'centred, as from See all');
      // The game's summary (the matchup panel behind shows it too).
      expect(
          find.descendant(
              of: find.byType(SportsGameDetailsDialog),
              matching: find.text('Shots on goal')),
          findsOneWidget);
      expect(playback.plays, isEmpty);
      // Watch on its channel: the menu's watch (the hero here).
      await tester.tap(find.text('Watch on Test Sports 0'));
      await tester.pumpAndSettle();
      expect(find.byType(SportsGameDetailsDialog), findsNothing);
      expect(playback.plays.map((c) => c.id), ['p1::0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(
          () async => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(seconds: 31));
    });
  });
}

const _hour = Duration(hours: 1);

class _SportsPlaylist extends PlaylistManager {
  _SportsPlaylist(StorageService storage) : super(storage, CatalogDatabase());
  List<Channel> live = const [];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      groupTitle == null || groupTitle == 'Sports' ? live : [];
}

class _SportsEpg extends EpgService {
  _SportsEpg(super.storage);
  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      [];
}

class _SportsPlayback extends PlaybackService {
  _SportsPlayback(super.storage, super.playlist);
  final List<Channel> plays = [];
  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel);
    currentChannel = channel;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    currentChannel = null;
    notifyListeners();
  }
}
