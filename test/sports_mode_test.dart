import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/profile_copy.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/screens/multiview_screen.dart';
import 'package:nox_iptv/screens/desktop_multiview_screen.dart';
import 'package:nox_iptv/services/guide_key.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/sports_live_list_screen.dart';
import 'package:nox_iptv/screens/sports_my_teams_screen.dart';
import 'package:nox_iptv/screens/sports_league_manager_screen.dart';
import 'package:nox_iptv/screens/sports_channels_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/widgets/sports_widgets.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/game_reminders.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/sports_trak_name.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/widgets/sports_mode_toggle.dart';
import 'package:nox_iptv/widgets/sports_mode_shell.dart';
import 'package:nox_iptv/widgets/sports_league_rail.dart';
import 'package:nox_iptv/widgets/sports_mode_live_panel.dart';
import 'package:nox_iptv/services/connection_check.dart';
import 'package:nox_iptv/widgets/connection_badge.dart';
import 'warm_exit_helper.dart';
import 'package:nox_iptv/utils/desktop_platform.dart';

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());

  /// Live TV panel fixture: one provider group with these channels.
  List<Channel> live = const [];

  /// More playlists' groups after it, and the playlists' names.
  List<M3uGroup> more = const [];
  Map<String, String> names = const {};
  @override
  List<M3uGroup> get tvGroups => [
        if (live.isNotEmpty)
          M3uGroup(title: 'Sports', playlistId: 'p1', channels: live),
        ...more,
      ];
  @override
  List<Channel> visibleChannels(
      {String? playlistId, String? groupTitle, required String category}) {
    for (final g in more) {
      if (g.playlistId == playlistId && g.title == groupTitle) {
        return g.channels;
      }
    }
    return groupTitle == null || groupTitle == 'Sports' ? live : [];
  }

  @override
  String playlistNameFor(String playlistId) =>
      names[playlistId] ?? super.playlistNameFor(playlistId);
}

class _Epg extends EpgService {
  _Epg(super.storage);
  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      [];
}

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  int stops = 0;
  final List<Channel> plays = [];
  Completer<void>? opening;
  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel);
    await opening?.future;
    currentChannel = channel;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stops++;
    currentChannel = null;
    notifyListeners();
  }
}

/// Record the real full-screen destination without mounting its native video
/// surface in a widget test. The preview and navigation paths still run.
class _PlayerRoutes extends NavigatorObserver {
  final List<Channel> channels = [];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null || route is! MaterialPageRoute) return;
    final page = route.builder(navigator!.context);
    if (page is! PlayerScreen) return;
    channels.add(page.channel);
    scheduleMicrotask(() => navigator!.removeRoute(route));
  }
}

const _league = SportsLeague(
    id: 'nhl',
    espnPath: 'hockey/nhl',
    name: 'Hockey',
    shortName: 'NHL',
    logoUrl: '');
SportsGame _game(int index, GameState state, {DateTime? start}) => SportsGame(
      id: 'game$index',
      league: _league,
      start: start ?? DateTime.now().add(Duration(minutes: index)),
      state: state,
      statusText: state == GameState.live ? 'Live' : 'Scheduled',
      home: SportsTeam(
          id: 'home$index',
          name: 'Home $index',
          shortName: 'Home $index',
          abbreviation: 'H$index'),
      away: SportsTeam(
          id: 'away$index',
          name: 'Away $index',
          shortName: 'Away $index',
          abbreviation: 'A$index'),
    );

class _Feed extends SportsService {
  _Feed(this.games,
      {this.gate, this.summary, this.days, this.unavailable = const {}})
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));
  final List<SportsGame> games;
  final List<List<String>> requests = [];
  final Completer<void>? gate;
  final SportsGameSummary? summary;
  final Map<int, List<SportsGame>>? days;
  final Set<String> unavailable;
  @override
  bool hasReliableSchedule(SportsLeague league, DateTime day) =>
      !unavailable.contains(league.id);
  @override
  Future<List<SportsGame>> gamesForDay(
      List<SportsLeague> leagues, DateTime day) async {
    requests.add([for (final league in leagues) league.id]);
    await gate?.future;
    final now = DateTime.now();
    if (days case final byDay?) {
      final offset =
          day.difference(DateTime(now.year, now.month, now.day)).inDays;
      final ids = leagues.map((league) => league.id).toSet();
      return (byDay[offset] ?? [])
          .where((game) => ids.contains(game.league.id))
          .toList();
    }
    return day.day == now.day ? games : [];
  }

  @override
  Future<SportsGameSummary?> gameSummary(SportsGame game,
          {bool fresh = false}) async =>
      summary;

  @override
  Future<DateTime?> nextGameStart(SportsLeague league, DateTime day) async =>
      null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late AppPreferences prefs;
  late _Playlist playlist;
  late _Playback playback;
  late List<String> exits;
  final boundary = GlobalKey();

  setUpAll(() async {
    for (final entry in {
      'Roboto': Platform.environment['SPORTS_MODE_PREVIEW_FONT'],
      'MaterialIcons': Platform.environment['SPORTS_MODE_PREVIEW_ICONS'],
    }.entries) {
      if (entry.value == null) continue;
      final loader = FontLoader(entry.key)
        ..addFont(Future.value(
            ByteData.sublistView(await File(entry.value!).readAsBytes())));
      await loader.load();
    }
  });

  setUp(() async {
    exits = recordWarmExits();
    L10n.code = 'en';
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
    storage = _Storage();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    playlist = _Playlist(storage);
    playback = _Playback(storage, playlist);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    // Sports logos are decorative. Give the cache a real temporary location
    // while Flutter's test HTTP client supplies its normal failed-image reply.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => Directory.systemTemp.path);
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
    L10n.code = 'en';
  });

  Future<void> open(WidgetTester tester,
      {List<SportsGame>? games,
      Size size = const Size(960, 540),
      double scale = 1,
      NavigatorObserver? observer,
      _Feed? feed,
      String? initialGameKey,
      DateTime? initialDay}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<GoalsAlerts>(
              create: (_) => GoalsAlerts(storage)),
          ChangeNotifierProvider<GameReminders>(
              create: (_) => GameReminders(storage)),
          ChangeNotifierProvider<ViewerProfileService>(
              create: (_) => ViewerProfileService(storage, playlist, playback)),
        ],
        child: MaterialApp(
          navigatorObservers: [
            appRouteObserver,
            if (observer != null) observer
          ],
          theme: RefinedFinish.apply(
              ThemeData(
                  colorScheme:
                      buildPaletteColorScheme(prefs.palette, Brightness.dark)),
              prefs.refinedFinish),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: RepaintBoundary(
              key: boundary,
              child: SportsScreen(
                  home: true,
                  initialGameKey: initialGameKey,
                  initialDay: initialDay,
                  service: feed ??
                      _Feed(games ??
                          [
                            _game(100, GameState.live),
                            for (var i = 0; i < 18; i++)
                              _game(i, GameState.pre),
                            _game(200, GameState.post),
                          ]))),
        )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  String? getFocus() => FocusManager.instance.primaryFocus?.debugLabel;

  /// [platform]: the key map to send with (Windows' has no Select key).
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      {String? platform}) async {
    await tester.sendKeyEvent(key, platform: platform);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> disposePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 31));
  }

  Future<List<SportsGame>> matchedGames() async {
    final games = [_game(100, GameState.live), _game(101, GameState.live)];
    playlist.live = [
      for (var i = 0; i < 2; i++)
        Channel(
            id: 'p1::$i',
            rawId: '$i',
            playlistId: 'p1',
            name: 'Test Sports $i',
            group: 'Sports',
            url: 'https://test/$i'),
    ];
    final picks = SportsChannelPicks.load(storage);
    for (var i = 0; i < games.length; i++) {
      await picks.pickForGame(games[i], playlist.live[i].id);
    }
    return games;
  }

  for (final mode in [false, true]) {
    testWidgets(
        'notification opens the requested game without starting playback (mode=$mode)',
        (tester) async {
      await prefs.setSportsMode(mode);
      // Started now, not now + 101 min: late in the evening that lands on
      // tomorrow, and _Feed only serves today's games.
      final game = _game(101, GameState.live, start: DateTime.now());
      await open(tester,
          games: [_game(100, GameState.live), game],
          initialGameKey: 'nhl:game101',
          initialDay: game.start);
      await tester.pump(const Duration(milliseconds: 500));
      expect(getFocus(), 'sports-card-nhl:game101');
      expect(playback.plays, isEmpty);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    testWidgets(
        'first OK previews, next uses same stream full screen (mode=$mode)',
        (tester) async {
      await prefs.setSportsMode(mode);
      final games = await matchedGames();
      final routes = _PlayerRoutes();
      await open(tester, games: games, observer: routes);
      final card = find.byWidgetPredicate((w) =>
          w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
      tester.widget<InkWell>(card).focusNode!.requestFocus();
      await tester.pump();
      expect(playback.plays, isEmpty); // focus only changes the matchup
      await press(tester, LogicalKeyboardKey.select);
      expect(playback.plays.map((c) => c.id), ['p1::0']);
      expect(routes.channels, isEmpty);
      await press(tester, LogicalKeyboardKey.select);
      expect(routes.channels.map((c) => c.id), ['p1::0']);
      expect(playback.plays, hasLength(1));
      if (mode) {
        expect(getFocus(), 'sports-mode-feed');
        expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  testWidgets('quick second and third OK wait for one opening session',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    playback.opening = Completer<void>();
    await open(tester, games: games, observer: routes);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.select);
    expect(playback.plays, hasLength(1));
    expect(routes.channels, isEmpty);
    playback.opening!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(routes.channels.map((c) => c.id), ['p1::0']);
    expect(playback.plays, hasLength(1));
    expect(getFocus(), 'sports-mode-feed');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('delayed preview keeps focus on the game with the rail collapsed',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    playback.opening = Completer<void>();
    await open(tester, games: games, observer: routes);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-card-nhl:game100');
    await press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    playback.opening!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(getFocus(), 'sports-mode-feed');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    expect(find.byKey(const ValueKey('sports-mode-rail-tab')), findsOneWidget);
    expect(playback.plays, hasLength(1));
    // A second OK reaches that same game, not a league in the sidebar.
    await press(tester, LogicalKeyboardKey.select);
    expect(routes.channels.map((c) => c.id), ['p1::0']);
    expect(playback.plays, hasLength(1));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Right leaves the league rail after a delayed preview opens',
      (tester) async {
    final games = await matchedGames();
    playback.opening = Completer<void>();
    await open(tester, games: games);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    playback.opening!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Exercise every rail league: returning should always reach the feed.
    for (var i = 0; i < 5; i++) {
      if (getFocus() == 'sports-mode-feed') {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      final feedElement =
          tester.element(find.byKey(const ValueKey('sports-mode-feed')));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-mode-feed');
      expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
      expect(tester.element(find.byKey(const ValueKey('sports-mode-feed'))),
          same(feedElement));
    }
    // A remembered header zone must not send Right to an absent game card.
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-league:all');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-mode-feed');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'cards under the small player: OK plays there, Up returns to the feed',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    await open(tester, games: games, observer: routes);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select); // first game: big player
    expect(getFocus(), 'sports-mode-feed');
    // Down past the feed's games: the cards under the small player.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.byKey(const ValueKey('sports-mode-feed')), findsNothing);
    final second = find.byWidgetPredicate((w) =>
        w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game101');
    tester.widget<InkWell>(second).focusNode!.requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.select);
    // Plays in the small player; the cards stay.
    expect(playback.plays.map((c) => c.id), ['p1::0', 'p1::1']);
    expect(routes.channels, isEmpty);
    expect(getFocus(), 'sports-card-nhl:game101');
    expect(find.byKey(const ValueKey('sports-mode-feed')), findsNothing);
    // Up from the first row: the big player with the feed again.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-mode-feed');
    expect(playback.plays, hasLength(2));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  // LOG-HH6T7J (onn 4K box, alpha 1198 and stable): after the big player,
  // Later today could not be reached any more. Its remembered card was far
  // along the row, the rows were built again from their start, and the
  // card's node still held the context of the card it had before (Flutter's
  // FocusAttachment.detach leaves FocusNode.context set): it looked built,
  // so the row never jumped to it and focus stayed put while the zone moved
  // on. The next Down / Up then skipped the row.
  testWidgets(
      'a remembered card far along a row is reached after the big player',
      (tester) async {
    final games = [
      ...await matchedGames(),
      for (var i = 0; i < 18; i++) _game(i, GameState.pre),
    ];
    final routes = _PlayerRoutes();
    await open(tester, games: games, observer: routes);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select); // first game: big player
    expect(getFocus(), 'sports-mode-feed');
    // Down past the feed's games: the cards under the small player.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game100');
    // Later today, then along it to a card far from its start.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game0');
    for (var i = 0; i < 12; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(getFocus(), 'sports-card-nhl:game12');
    // Up to the big player: Later today's See all, Live now, the feed.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-seeall-pre');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-card-nhl:game100');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-mode-feed');
    // Down again: the rows are built anew, each from its start.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game100');
    expect(find.byKey(const ValueKey('card-nhl:game12')), findsNothing);
    // One Down = Later today, on the card it was left on.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game12');
    // Up walks back one stop at a time.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-seeall-pre');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-card-nhl:game100');
    expect(playback.plays, hasLength(1));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'regular Sports Trak reaches a remembered card scrolled off its row',
      (tester) async {
    await prefs.setSportsMode(false);
    await open(tester);
    await press(tester, LogicalKeyboardKey.arrowRight); // the tools row
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game100');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game0');
    for (var i = 0; i < 12; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(getFocus(), 'sports-card-nhl:game12');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game200');
    // The row scrolled back to its start (a mouse arrow, a rebuild): the
    // remembered card is gone from it, its node keeps the old context.
    final row = find
        .ancestor(
            of: find.byKey(const ValueKey('card-nhl:game12')),
            matching: find.byType(Scrollable))
        .first;
    tester.state<ScrollableState>(row).position.jumpTo(0);
    await tester.pump();
    expect(find.byKey(const ValueKey('card-nhl:game12')), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-card-nhl:game12');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-seeall-pre');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('another feed game previews before going full screen',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    await open(tester, games: games, observer: routes);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(playback.plays.map((c) => c.id), ['p1::0', 'p1::1']);
    expect(routes.channels, isEmpty);
    await press(tester, LogicalKeyboardKey.select);
    expect(routes.channels.map((c) => c.id), ['p1::1']);
    expect(playback.plays, hasLength(2));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('phone first tap previews without a focus-only extra tap',
      (tester) async {
    await prefs.setSportsMode(false);
    prefs.isTelevision = false;
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    await open(tester,
        games: games, observer: routes, size: const Size(390, 844));
    var card = find.byWidgetPredicate((w) =>
        w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pump();
    expect(playback.plays.map((c) => c.id), ['p1::0']);
    expect(routes.channels, isEmpty);
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pump();
    expect(routes.channels.map((c) => c.id), ['p1::0']);
    expect(playback.plays, hasLength(1));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('holding a matched game keeps the channel menu and does not play',
      (tester) async {
    final games = await matchedGames();
    await open(tester, games: games);
    final card = find.byWidgetPredicate((w) =>
        w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
    await tester.longPress(card);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('On 1 channel'), findsOneWidget);
    expect(playback.plays, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('first OK without a match offers the existing game menu',
      (tester) async {
    await open(tester, games: [_game(100, GameState.live)]);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Pick a channel'), findsWidgets);
    expect(playback.plays, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  for (final inset in [0.0, 300.0]) {
    testWidgets('channel picker edits ESPN2 without escaping; inset=$inset',
        (tester) async {
      final base = _game(100, GameState.live);
      final game = SportsGame(
          id: base.id,
          league: base.league,
          start: base.start,
          state: base.state,
          statusText: base.statusText,
          home: const SportsTeam(
              id: 'emu',
              name: 'Eastern Michigan',
              shortName: 'E Michigan',
              abbreviation: 'EMU'),
          away: const SportsTeam(
              id: 'cmu',
              name: 'Central Michigan',
              shortName: 'C Michigan',
              abbreviation: 'CMU'),
          broadcasts: const ['ESPN2']);
      playlist.live = [
        Channel(
            id: 'p1::espn2',
            rawId: 'espn2',
            playlistId: 'p1',
            name: 'ESPN 2',
            group: 'Sports',
            url: 'https://test/espn2'),
      ];
      await SportsChannelPicks.load(storage)
          .pickForGame(game, playlist.live.single.id);
      await open(tester, games: [game]);
      final card = find.byWidgetPredicate((w) =>
          w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
      await tester.longPress(card);
      await tester.pumpAndSettle();
      final pick = find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data == 'Choose a different channel' ||
              w.data == 'Pick the channel'));
      await tester.scrollUntilVisible(pick, 150,
          scrollable: find.descendant(
              of: find.byType(Dialog), matching: find.byType(Scrollable)));
      await tester.tap(pick);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ESPN2'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      field.focusNode!.requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.select);
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pumpAndSettle();
      field.controller!.selection = const TextSelection.collapsed(offset: 5);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(field.controller!.selection.baseOffset, 4);
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      expect(
          tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
      tester.testTextInput.updateEditingValue(const TextEditingValue(
          text: 'ESPN 2', selection: TextSelection.collapsed(offset: 5)));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      expect(field.controller!.text, 'ESPN 2');
      if (inset > 0) {
        tester.view.viewInsets = FakeViewPadding.zero;
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(field.focusNode!.hasFocus, isFalse);
      expect(find.byWidgetPredicate((w) => w is Text && w.data == 'ESPN 2'),
          findsOneWidget);
      expect(playback.plays, isEmpty);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  testWidgets('My Teams watch opens a visible player from its own page',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    await open(tester, games: games, observer: routes);
    // Afterglow TV fork: 12-hour Eastern labels are wider than the old
    // 24-hour ones, so bring the rail item into view before tapping.
    await tester.ensureVisible(find.text('My Teams'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My Teams'));
    await tester.pumpAndSettle();
    final page =
        tester.widget<SportsMyTeamsScreen>(find.byType(SportsMyTeamsScreen));
    unawaited(page.onActivate(games.first,
        [ChannelMatch(playlist.live.first, MatchReason.pick, 1000)]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(routes.channels.map((c) => c.id), ['p1::0']);
    expect(playback.plays, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('See all live list retains its full-screen watch action',
      (tester) async {
    final games = await matchedGames();
    final routes = _PlayerRoutes();
    await open(tester, games: games, observer: routes);
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    final page =
        tester.widget<SportsLiveListScreen>(find.byType(SportsLiveListScreen));
    unawaited(page.onWatch(playlist.live.first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(routes.channels.map((c) => c.id), ['p1::0']);
    expect(playback.plays, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('See all grid: hold on a game opens its menu (issue #16)',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.text('Later today · 18'), findsOneWidget);
    // The test font is far wider than a real one: the focused card's hold
    // hint overflows the grid card here (clipped on a device).
    final opened = tester.takeException();
    expect(opened == null || '$opened'.contains('overflowed'), isTrue);
    final gameDialog = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_GameDialog');
    expect(gameDialog, findsNothing);
    // Hold on a game of the grid: its menu, the grid stays (it went back to
    // the row, the way OK does).
    await tester.longPress(find.text('H2').hitTestable().first);
    await tester.pumpAndSettle();
    expect(gameDialog, findsOneWidget);
    expect(find.text('Later today · 18'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(gameDialog, findsNothing);
    expect(find.text('Later today · 18'), findsOneWidget);
    final closed = tester.takeException();
    expect(closed == null || '$closed'.contains('overflowed'), isTrue);
    await disposePage(tester);
  });

  for (final mode in [false, true]) {
    testWidgets('populated matchup stats fit TV large text (mode=$mode)',
        (tester) async {
      await prefs.setSportsMode(mode);
      final games = await matchedGames();
      final feed = _Feed(games,
          summary: const SportsGameSummary(teamStats: [
            ('Shots on goal', '18', '25'),
            ('Hits', '16', '21'),
            ('Power play percentage', '50%', '33%')
          ]));
      await open(tester, games: games, feed: feed, scale: 1.3);
      final card = find.byWidgetPredicate((w) =>
          w is InkWell && w.focusNode?.debugLabel == 'sports-card-nhl:game100');
      tester.widget<InkWell>(card).focusNode!.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 351));
      await tester.pump();
      expect(find.text('A100 18 · H100 25'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (Platform.environment['SPORTS_MODE_PREVIEW'] == '1') {
        await tester.runAsync(() async {
          final view =
              tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
          final image = await view.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('build/sports-matchup-$mode.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await press(tester, LogicalKeyboardKey.select);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  test('Sports Mode is opt-in per viewer and survives reopening', () async {
    expect(prefs.sportsMode, isTrue);
    await storage.setActiveViewerId('other');
    expect(prefs.sportsMode, isFalse);
    await prefs.setSportsMode(true);
    final reopened = StorageService();
    await reopened.init();
    expect(reopened.getSportsMode(), isTrue);
    await reopened.setActiveViewerId('main');
    expect(reopened.getSportsMode(), isTrue);
    await storage.setActiveViewerId('main');
    await prefs.setSportsMode(false);
    await storage.setActiveViewerId('other');
    expect(prefs.sportsMode, isTrue);
  });

  for (final backup in [true, false]) {
    test(
        '${backup ? 'backup' : 'transfer'} retains Sports Mode for each viewer',
        () async {
      await storage.setActiveViewerId('other');
      await storage.setSportsMode(false);
      final payload =
          backup ? storage.exportForBackup() : storage.exportForTransfer();
      SharedPreferences.setMockInitialValues({});
      final restored = StorageService();
      await restored.init();
      if (backup) {
        await restored.importForBackup(payload);
      } else {
        await restored.importForTransfer(payload);
      }
      await restored.setActiveViewerId('main');
      expect(restored.getSportsMode(), isTrue);
      await restored.setActiveViewerId('other');
      expect(restored.getSportsMode(), isFalse);
    });
  }

  testWidgets(
      'league move crosses between rail and floating bar without losing focus',
      (tester) async {
    await open(tester, games: []);
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(getFocus(), 'sports-chip-league:eng.1');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    expect(find.byKey(const ValueKey('league:eng.1')).hitTestable(),
        findsOneWidget);
    expect(storage.getSportsLeagues()![5], 'eng.1');
    expect(getFocus(), 'sports-chip-league:eng.1');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('sports-mode-league:eng.1')).hitTestable(),
        findsOneWidget);
    expect(storage.getSportsLeagues()![4], 'eng.1');
    expect(getFocus(), 'sports-chip-league:eng.1');
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-league:mlb');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  const college = 'basketball.mens-college-basketball';
  const collegeLabel = "NCAA Men's Basketball";

  Future<void> holdSelect(WidgetTester tester, {String? platform}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select,
        platform: platform);
    await tester.pump(const Duration(milliseconds: 650));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select,
        platform: platform);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select, platform: platform);
    await tester.pumpAndSettle();
  }

  /// A league / tool control: a chip, or a row of regular Sports Trak's
  /// league rail ('All' = its All leagues row).
  ({FocusNode focusNode, String label, bool selected}) chip(
      WidgetTester tester, String label) {
    for (final c in tester.widgetList<SportsChip>(find.byType(SportsChip))) {
      if (c.label == label) {
        return (focusNode: c.focusNode, label: c.label, selected: c.selected);
      }
    }
    for (final rail
        in tester.widgetList<SportsLeagueRail>(find.byType(SportsLeagueRail))) {
      for (final item in rail.items) {
        if (item.label == label ||
            (label == 'All' && item.id == 'league:all')) {
          return (
            focusNode: item.focusNode,
            label: label,
            selected: item.selected
          );
        }
      }
    }
    throw StateError('No control "$label"');
  }

  Future<void> manyLeagues() async {
    await storage.setSportsAddedLeagues([college]);
    await storage.setSportsLeagues([
      for (final league in kSportsLeagues) league.id,
      college,
    ]);
  }

  testWidgets(
      'vertical league reorder follows Up/Down and consumes horizontal keys',
      (tester) async {
    await open(tester, games: []);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-league:nfl');
    await holdSelect(tester);
    expect(find.byIcon(Icons.swap_vert), findsOneWidget);
    final before = List<String>.of(storage.getSportsLeagues()!);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(storage.getSportsLeagues(), before);
    expect(getFocus(), 'sports-chip-league:nfl');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(storage.getSportsLeagues()!.first, 'nfl');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(storage.getSportsLeagues(), before);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(storage.getSportsLeagues()![3], 'nfl');
    expect(getFocus(), 'sports-chip-league:nfl');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.swap_vert), findsNothing);
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    await disposePage(tester);
  });

  for (final size in [const Size(390, 844), const Size(700, 600)]) {
    testWidgets(
        'horizontal league strip uses Left/Right with matching indicator at $size',
        (tester) async {
      await open(tester, games: [], size: size);
      await holdSelect(tester);
      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
      expect(find.byIcon(Icons.swap_vert), findsNothing);
      final before = List<String>.of(storage.getSportsLeagues()!);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(storage.getSportsLeagues(), before);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(storage.getSportsLeagues()![1], before.first);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(storage.getSportsLeagues(), before);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byIcon(Icons.swap_horiz), findsNothing);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  testWidgets('reorder adapts its axis when the layout changes orientation',
      (tester) async {
    await open(tester, games: []);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await holdSelect(tester);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(storage.getSportsLeagues()![2], 'nfl');
    tester.view.physicalSize = const Size(960, 540);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.swap_vert), findsOneWidget);
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(storage.getSportsLeagues()![1], 'nfl');
    await press(tester, LogicalKeyboardKey.select);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'promoted college league stays visible and Back remembers its new rail position',
      (tester) async {
    await storage.setSportsAddedLeagues([college]);
    await storage
        .setSportsLeagues(['nhl', 'nfl', 'nba', 'eng.1', 'mlb', college]);
    await open(tester, games: []);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-league:all');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-league:$college');
    await holdSelect(tester);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(storage.getSportsLeagues()![4], college);
    expect(storage.getSportsLeagues()![5], 'mlb');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    expect(
        find
            .byKey(const ValueKey(
                'sports-mode-league:basketball.mens-college-basketball'))
            .hitTestable(),
        findsOneWidget);
    expect(getFocus(), 'sports-chip-league:$college');
    // Finish with Back, leave the rail, then return with Back: parent focus
    // state and the remembered rail entry must match the reparented node.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(getFocus(), 'sports-chip-league:$college');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    expect(storage.getSportsLeagues(), containsAll(['mlb', college]));
    await disposePage(tester);
  });

  testWidgets(
      'Sports Mode All dropdown exposes quiet and offscreen leagues and restores focus',
      (tester) async {
    await manyLeagues();
    await storage.setSportsFavoriteLeague('mlb');
    final feed = _Feed([]);
    await open(tester, feed: feed);
    final target =
        find.byKey(const ValueKey('league:basketball.mens-college-basketball'));
    expect(tester.getRect(target).left, greaterThan(960));
    final all = tester
        .widgetList<SportsChip>(find.byType(SportsChip))
        .firstWhere((c) => c.label == 'All');
    expect(
        find.descendant(
            of: find.byWidget(all), matching: find.byIcon(Icons.expand_more)),
        findsOneWidget);
    all.focusNode.requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Your leagues'), findsOneWidget);
    expect(find.text('All leagues'), findsOneWidget);
    expect(find.text('No games'), findsWidgets);
    final pick = find.text(collegeLabel).last;
    await tester.ensureVisible(pick);
    await tester.pumpAndSettle();
    await tester.tap(pick);
    await tester.pumpAndSettle();
    expect(feed.requests.last, [college]);
    expect(chip(tester, sportsLeagueById(college)!.shortName).selected, isTrue);
    expect(getFocus(), 'sports-chip-league:all');
    expect(storage.getSportsLeagues(), containsAll(['mlb', college]));
    // Hold remains an alternate way to open the same menu; cancellation
    // must not clear the selected league or strand focus in the dialog.
    await holdSelect(tester);
    expect(find.text('Your leagues'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chip(tester, sportsLeagueById(college)!.shortName).selected, isTrue);
    expect(getFocus(), 'sports-chip-league:all');
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final clear = find.text('All leagues');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(feed.requests.last, containsAll(['mlb', college]));
    expect(chip(tester, 'All').selected, isTrue);
    expect(getFocus(), 'sports-chip-league:all');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'league manager can add college without hiding MLB and dropdown can select it',
      (tester) async {
    await storage
        .setSportsLeagues([for (final league in kSportsLeagues) league.id]);
    await storage.setSportsFavoriteLeague('mlb');
    final feed = _Feed([]);
    await open(tester, feed: feed);
    chip(tester, 'Edit leagues').focusNode.requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SportsLeagueManagerScreen), findsOneWidget);
    await tester
        .ensureVisible(find.byKey(const ValueKey('bank-sport:basketball')));
    await tester.tap(find.byKey(const ValueKey('bank-sport:basketball')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
        find.byKey(const ValueKey('bank:basketball.mens-college-basketball')));
    await tester.tap(
        find.byKey(const ValueKey('bank:basketball.mens-college-basketball')));
    await tester.pumpAndSettle();
    expect(storage.getSportsLeagues(),
        containsAll([for (final l in kSportsLeagues) l.id, college]));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    chip(tester, 'All').focusNode.requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final choice = find.text(collegeLabel).last;
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(feed.requests.last, [college]);
    expect(storage.getSportsLeagues(), containsAll(['mlb', college]));
    await disposePage(tester);
  });

  // No clip above a row's focused first card cuts its zoomed frame: the
  // regular page's scroll view cut the left side off (owner photo,
  // 2026-11-16, after deb5e86 fixed Sports Mode only).
  for (final mode in [false, true]) {
    for (final scale in [1.0, 1.4]) {
      testWidgets(
          'a focused first card keeps its left frame (mode=$mode, text=$scale)',
          (tester) async {
        await prefs.setSportsMode(mode);
        await open(tester, scale: scale);
        final card = find.byWidgetPredicate((w) =>
            w is InkWell &&
            w.focusNode?.debugLabel == 'sports-card-nhl:game100');
        tester.widget<InkWell>(card).focusNode!.requestFocus();
        await tester.pump();
        // The zoom's ticker starts on the frame after the focus one.
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 300));
        final zoom =
            find.descendant(of: card, matching: find.byType(AnimatedScale));
        final frame = tester.getRect(
            find.descendant(of: zoom, matching: find.byType(Container)).first);
        final unzoomed = tester.getRect(zoom);
        final reach = unzoomed.left - frame.left;
        expect(reach, greaterThan(0)); // it is zoomed
        // Where a row's first card's frame reaches. (The test font's hold
        // hint is wider than the card and centres it; on a box it isn't.)
        final row = find.ancestor(of: card, matching: find.byType(ListView));
        final edge = tester.getRect(row.first).left +
            (tester.widget<ListView>(row.first).padding?.horizontal ?? 0) / 2 -
            reach;
        for (RenderObject? o = tester.renderObject(zoom).parent;
            o != null;
            o = o.parent) {
          Rect? clip;
          // (Overscroll's stretch clip is off while nothing stretches.)
          if (o is RenderClipRect && o.clipBehavior != Clip.none) {
            clip = o.clipper?.getClip(o.size) ?? Offset.zero & o.size;
          } else if (o is RenderAbstractViewport &&
              (o as dynamic).clipBehavior != Clip.none) {
            clip = Offset.zero & (o as RenderBox).size;
          }
          if (clip == null) continue;
          final onScreen = MatrixUtils.transformRect(
              (o as RenderBox).getTransformTo(null), clip);
          expect(onScreen.left, lessThanOrEqualTo(edge),
              reason: '${o.runtimeType} cuts the left frame');
        }
        expect(tester.takeException(), isNull);
        await disposePage(tester);
      });
    }
  }

  testWidgets('regular Sports Trak keeps All tap and rail league reorder',
      (tester) async {
    await prefs.setSportsMode(false);
    await storage.setSportsFavoriteLeague('mlb');
    final feed = _Feed([]);
    await open(tester, feed: feed);
    chip(tester, 'All').focusNode.requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Your leagues'), findsNothing);
    expect(chip(tester, 'All').selected, isTrue);
    expect(feed.requests.last, containsAll(['mlb', 'nhl']));
    await holdSelect(tester);
    expect(find.text('Your leagues'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    chip(tester, 'NFL').focusNode.requestFocus();
    await tester.pumpAndSettle();
    await holdSelect(tester);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(storage.getSportsLeagues()!.first, 'nfl');
    await press(tester, LogicalKeyboardKey.select);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('phone: a held league moves with the touch bar, Done ends it',
      (tester) async {
    await prefs.setSportsMode(false);
    prefs.isTelevision = false;
    await open(tester, feed: _Feed([]), size: const Size(390, 844));
    expect(find.byTooltip('Move left'), findsNothing);
    // The chip row scrolls sideways on a phone.
    await tester.ensureVisible(find.text('NFL'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('NFL'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Move right'));
    await tester.pumpAndSettle();
    final right = List<String>.of(storage.getSportsLeagues()!);
    await tester.tap(find.byTooltip('Move left'));
    await tester.pumpAndSettle();
    final left = storage.getSportsLeagues()!;
    expect(left.indexOf('nfl'), right.indexOf('nfl') - 1);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Move left'), findsNothing);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('phone: the short wordmark leads the league chips',
      (tester) async {
    // Owner's iPhone photo (2026-11-19): beside the big title only All and
    // NHL fit. The TV tab's "Sports" + small gold "Trak" instead, in the
    // chips' own scrolling row.
    await prefs.setSportsMode(false);
    prefs.isTelevision = false;
    await open(tester, feed: _Feed([]), size: const Size(390, 844));
    expect(find.text(AppConstants.sportsTabName), findsNothing);
    final mark = tester.getRect(find.byType(SportsTrakName).first);
    final all = tester.getRect(find.text('All').first);
    final nhl = tester.getRect(find.text('NHL').first);
    expect((all.center.dy - mark.center.dy).abs(), lessThan(8),
        reason: 'one row');
    expect(nhl.right, lessThanOrEqualTo(390), reason: 'NHL fits beside it');
    // A tablet keeps the title and the chips on one row.
    await disposePage(tester);
    await open(tester, feed: _Feed([]), size: const Size(1000, 700));
    final tvTitle = tester.getRect(find.text(AppConstants.sportsTabName).first);
    final tvAll = tester.getRect(find.text('All').first);
    expect(tvAll.top, lessThan(tvTitle.bottom));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  for (final mode in [false, true]) {
    testWidgets(
        'compact league strip keeps full names in Edit leagues: mode=$mode',
        (tester) async {
      await prefs.setSportsMode(mode);
      await storage.setSportsAddedLeagues(['hockey.ahl', 'racing.f1']);
      await storage.setSportsLeagues([
        'nhl',
        'nfl',
        'nba',
        'mlb',
        'eng.1',
        'uefa.champions',
        'hockey.ahl',
        'racing.f1',
      ]);
      await open(tester, games: []);
      expect(chip(tester, 'AHL').label, 'AHL');
      expect(chip(tester, 'UCL').label, 'UCL');
      expect(chip(tester, 'F1').label, 'F1');
      expect(find.byKey(const ValueKey('league:quality')), findsNothing);
      expect(find.text('Prefer highest quality'), findsNothing);
      chip(tester, 'Edit leagues').focusNode.requestFocus();
      await tester.pumpAndSettle();
      // Removing the quality chip must not leave a dead remote-focus slot.
      // Regular Sports Trak: the league rail runs top to bottom.
      await press(tester,
          mode ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowDown);
      expect(getFocus(), 'sports-chip-league:scores');
      chip(tester, 'Edit leagues').focusNode.requestFocus();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.select);
      final ahl = find.byKey(const ValueKey('yours:hockey.ahl'));
      await tester.scrollUntilVisible(ahl, 300,
          scrollable: find
              .descendant(
                  of: find.byType(SportsLeagueManagerScreen),
                  matching: find.byType(Scrollable))
              .first,
          maxScrolls: 30);
      expect(
          find.descendant(
              of: ahl, matching: find.text('American Hockey League')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  testWidgets('returning from quality settings re-ranks existing game matches',
      (tester) async {
    final game = _game(0, GameState.pre);
    playlist.live = [
      for (final quality in ['HD', '4K'])
        Channel(
          id: 'p1::$quality',
          rawId: quality,
          playlistId: 'p1',
          name: 'Home 0 vs Away 0 $quality',
          group: 'Sports',
          url: 'https://test/$quality',
        ),
    ];
    await open(tester, games: [game]);
    await tester.pumpAndSettle();
    expect(find.text('Home 0 vs Away 0 4K'), findsWidgets);
    Navigator.of(tester.element(find.byType(SportsScreen))).push(
        MaterialPageRoute<void>(
            builder: (_) =>
                const SettingsCategoryScreen(categoryId: 'sports')));
    await tester.pumpAndSettle();
    final quality = find.widgetWithText(SettingRow, 'Prefer highest quality');
    await tester.scrollUntilVisible(quality, 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(quality);
    await tester.pumpAndSettle();
    expect(storage.getSportsPreferQuality(), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Home 0 vs Away 0 HD'), findsWidgets);
    expect(find.text('Home 0 vs Away 0 4K'), findsNothing);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Networks Back returns to its action in the sports home',
      (tester) async {
    await open(tester, games: []);
    tester
        .widgetList<SportsChip>(find.byType(SportsChip))
        .firstWhere((chip) => chip.label == 'Networks')
        .focusNode
        .requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SportsChannelsScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SportsChannelsScreen), findsNothing);
    expect(getFocus(), 'sports-chip-networks');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  Future<void> openLivePanel(WidgetTester tester,
      {List<SportsGame>? games = const [],
      double scale = 1,
      NavigatorObserver? observer}) async {
    playlist.live = [
      for (var i = 0; i < 40; i++)
        Channel(
            id: 'p1::c$i',
            rawId: 'c$i',
            playlistId: 'p1',
            name: 'Channel $i',
            group: 'Sports',
            url: 'http://example.invalid/$i.ts'),
    ];
    addTearDown(() => playlist.live = const []);
    await open(tester, games: games, scale: scale, observer: observer);
    for (var i = 0; i < 5; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(getFocus(), 'sports-chip-mode:tv');
    await press(tester, LogicalKeyboardKey.select);
  }

  testWidgets('remote Guide opens the Live TV panel; the game keeps playing',
      (tester) async {
    final games = await matchedGames();
    await open(tester, games: games);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select); // game in the big player
    expect(playback.plays.map((c) => c.id), ['p1::0']);
    final stops = playback.stops;
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(
        GuideKey.handle(
            const KeyDownEvent(
                physicalKey: PhysicalKeyboardKey(0x110000016a),
                logicalKey: LogicalKeyboardKey(0x11000000e4),
                timeStamp: Duration.zero),
            navigator: navigator),
        isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TvHomeScreen), findsNothing);
    expect(find.byKey(const ValueKey('sports-live-panel')), findsOneWidget);
    expect(getFocus(), 'sports-live-guide');
    expect(playback.stops, stops);
    expect(playback.plays, hasLength(1));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Hide Live TV closes its Sports Mode panel and blocks Guide',
      (tester) async {
    await openLivePanel(tester);
    prefs.setHideLiveTv(true);
    await tester.pumpAndSettle();
    expect(find.text('Live TV'), findsNothing);
    expect(find.byType(SportsModeLivePanel), findsNothing);
    GuideKey.handle(
        const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey(0x110000016a),
            logicalKey: LogicalKeyboardKey(0x11000000e4),
            timeStamp: Duration.zero),
        navigator: tester.state<NavigatorState>(find.byType(Navigator)));
    await tester.pumpAndSettle();
    expect(find.byType(SportsModeLivePanel), findsNothing);
    prefs.setHideLiveTv(false);
    await tester.pumpAndSettle();
    expect(find.text('Live TV'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'Live TV guide: OK plays in the Sports Mode player, again full screen',
      (tester) async {
    final routes = _PlayerRoutes();
    await openLivePanel(tester, observer: routes);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select); // the group's guide
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.select);
    expect(playback.plays.map((c) => c.id), ['p1::c0']);
    expect(routes.channels, isEmpty);
    // The Sports Mode player (no games today: the same player alone).
    expect(find.byKey(const ValueKey('sports-mode-player')), findsOneWidget);
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.select);
    expect(routes.channels.map((c) => c.id), ['p1::c0']);
    expect(playback.plays, hasLength(1)); // same session, no reconnect
    final stops = playback.stops;
    // Back: guide, then the panel close; the stream stays in its player.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('sports-live-panel')), findsNothing);
    expect(find.byKey(const ValueKey('sports-mode-player')), findsOneWidget);
    expect(playback.stops, stops);
    // Back on the page opens the rail, still playing; Back there stops it.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    expect(playback.stops, stops);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(playback.stops, greaterThan(stops));
    expect(find.byKey(const ValueKey('sports-mode-player')), findsNothing);
    // Back again quits (a warm exit; Who's watching when that's on).
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Stay'), findsNothing);
    expect(exits, ['warm']);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'Live TV guide keeps focus when a channel starts beside game cards',
      (tester) async {
    // User report (Shield, 1.0.48): games today, none previewing; OK on a
    // guide channel left the selector on the page under the guide.
    final routes = _PlayerRoutes();
    await openLivePanel(tester, games: await matchedGames(), observer: routes);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select); // the group's guide
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.select); // plays beside the cards
    await tester.pump(const Duration(milliseconds: 500));
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.select); // another channel
    await tester.pump(const Duration(milliseconds: 500));
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.select); // full screen
    expect(routes.channels, hasLength(1));
    // The observer closes full screen at once: back beside the guide.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('sports-live-guide')), findsOneWidget);
    expect(getFocus(), 'sports-live-guide');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('a guide channel takes the big game player beside the feed',
      (tester) async {
    final games = await matchedGames();
    await open(tester, games: games);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select); // game: big player
    expect(find.byKey(const ValueKey('sports-mode-feed')), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(
        GuideKey.handle(
            const KeyDownEvent(
                physicalKey: PhysicalKeyboardKey(0x110000016a),
                logicalKey: LogicalKeyboardKey(0x11000000e4),
                timeStamp: Duration.zero),
            navigator: navigator),
        isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(getFocus(), 'sports-live-guide');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select); // the other channel
    expect(playback.plays.map((c) => c.id), ['p1::0', 'p1::1']);
    // Still the feed layout's big player, now with the guide channel.
    expect(find.byKey(const ValueKey('sports-mode-feed')), findsOneWidget);
    expect(getFocus(), 'sports-live-guide');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Live TV groups: Right moves into the sports page, OK opens',
      (tester) async {
    await openLivePanel(tester);
    expect(getFocus(), 'sports-live-groups');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.byKey(const ValueKey('sports-live-guide')), findsNothing);
    expect(find.byKey(const ValueKey('sports-live-panel')), findsOneWidget);
    expect(getFocus(), isNot(startsWith('sports-live')));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Live TV groups: Left from the page returns to them',
      (tester) async {
    await openLivePanel(tester);
    await press(tester, LogicalKeyboardKey.arrowRight); // into the page
    expect(getFocus(), isNot(startsWith('sports-live')));
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(getFocus(), 'sports-live-groups');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Live TV opens groups and guide inside Sports Mode; Back x3',
      (tester) async {
    await openLivePanel(tester);
    expect(find.byType(TvHomeScreen), findsNothing);
    expect(getFocus(), 'sports-live-groups');
    expect(find.byKey(const ValueKey('sports-live-guide')), findsNothing);
    // Open full Live TV, Favourites, then the provider group (the last row).
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    expect(getFocus(), 'sports-live-guide');
    expect(find.text('Channel 0'), findsOneWidget);
    // Lazy, fixed-extent rows: the last channel is not built yet.
    expect(find.text('Channel 39'), findsNothing);
    for (var i = 0; i < 39; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pump();
    expect(find.text('Channel 39'), findsOneWidget);
    // Left = groups, the guide stays; Right = back into it.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(getFocus(), 'sports-live-groups');
    expect(find.byKey(const ValueKey('sports-live-guide')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-live-guide');
    // Back: guide closes, then groups close, then the page (no exit prompt).
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const ValueKey('sports-live-guide')), findsNothing);
    expect(getFocus(), 'sports-live-groups');
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('sports-live-panel')), findsNothing);
    expect(getFocus(), isNot('sports-chip-mode:tv'));
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Live TV panel beside game rows fits with large text',
      (tester) async {
    await openLivePanel(tester, games: null, scale: 1.3);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(getFocus(), 'sports-live-guide');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Live TV panel: Left = rail, Back there closes the panel',
      (tester) async {
    await openLivePanel(tester);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(getFocus(), 'sports-chip-mode:tv');
    expect(find.byKey(const ValueKey('sports-live-panel')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-live-groups');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('sports-live-panel')), findsNothing);
    expect(getFocus(), 'sports-chip-mode:tv');
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Open full Live TV returns to sports instead of asking to exit',
      (tester) async {
    await openLivePanel(tester);
    // The panel reopens on the last group: go up to its first row.
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(TvHomeScreen).hitTestable(), findsOneWidget);
    for (var i = 0;
        i < 3 && find.byType(TvHomeScreen).hitTestable().evaluate().isNotEmpty;
        i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(find.byType(TvHomeScreen), findsNothing);
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    expect(getFocus(), 'sports-chip-mode:tv');
    if (!isDesktop) expect(playback.stops, greaterThan(0));
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('Home, Search and Multiview sit behind the rail Menu',
      (tester) async {
    await open(tester, games: []);
    final first = getFocus();
    expect(first, startsWith('sports-chip-league:'));
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'sports-mode-menu');
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    for (final label in ['Home', 'Search', 'Multiview']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), first);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('phone: Back opens the Menu with every destination',
      (tester) async {
    await open(tester, games: [], size: const Size(390, 844));
    await press(tester, LogicalKeyboardKey.arrowRight);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    for (final label in ['Home', 'Search', 'Live TV', 'Movies', 'Settings']) {
      expect(find.text(label), findsWidgets);
    }
    expect(find.text('Stay'), findsNothing);
    expect(exits, isEmpty);
    await tester.binding.handlePopRoute(); // closes the menu
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute(); // then leaves (warm exit)
    await tester.pumpAndSettle();
    expect(find.text('Stay'), findsNothing);
    expect(exits, ['warm']);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('five leagues on rail; explicit bar/day/tool arrows and Back',
      (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    expect(getFocus(), 'sports-chip-league:nhl');
    final rail = tester.getRect(find.byKey(const ValueKey('sports-mode-rail')));
    expect(rail.width, lessThan(200));
    expect(
        find.byKey(const ValueKey('sports-mode-league:eng.1')), findsOneWidget);
    expect(find.byKey(const ValueKey('sports-mode-league:uefa.champions')),
        findsNothing);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-card-nhl:game100');
    // The rail hides while the content has focus; a tab marks the edge.
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    expect(find.byKey(const ValueKey('sports-mode-rail-tab')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowUp); // tools, day menu first
    expect(getFocus(), 'sports-chip-day:menu');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-standings');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-myteams');
    await press(tester, LogicalKeyboardKey.arrowUp); // no day strip
    expect(getFocus(), 'sports-chip-league:all');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-league:uefa.champions');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-myteams');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(getFocus(), 'sports-chip-league:nhl');
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Stay'), findsNothing);
    expect(exits, ['warm']);
    expect(prefs.sportsMode, isTrue);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'long game rows scroll horizontally and vertically and remember selection',
      (tester) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown); // first card in next row
    expect(getFocus(), 'sports-card-nhl:game0');
    for (var i = 0; i < 17; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(getFocus(), 'sports-card-nhl:game17');
    final selected =
        tester.getRect(find.byKey(const ValueKey('card-nhl:game17')));
    expect(selected.right, lessThanOrEqualTo(970));
    expect(selected.left, greaterThan(170));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-card-nhl:game200');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-card-nhl:game17');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-card-nhl:game17');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  group('Guide layout', () {
    Finder selectedIn(String key) => find.descendant(
        of: find.byKey(ValueKey('guide-row-$key')),
        matching: find.byKey(const ValueKey('guide-selected')));

    void expectSelected(String key) =>
        expect(selectedIn(key), findsOneWidget, reason: key);

    Future<void> intoGuide(WidgetTester tester) async {
      for (var i = 0; i < 4 && getFocus() != 'sports-guide'; i++) {
        await press(
            tester,
            i == 0
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowDown);
      }
      expect(getFocus(), 'sports-guide');
    }

    test('opt-in: Cards by default, per viewer, copied with Sports', () async {
      expect(storage.getSportsLayout(), 'cards');
      await storage.setSportsLayout('guide');
      expect(storage.getSportsLayout(), 'guide');
      await storage.copyMainToViewer('copy', {ProfileCopy.sports},
          restricted: false);
      await storage.setActiveViewerId('other');
      expect(storage.getSportsLayout(), 'cards');
      await storage.setActiveViewerId('copy');
      expect(storage.getSportsLayout(), 'guide');
    });

    testWidgets('Cards stays the default: no guide, card rows as before',
        (tester) async {
      await prefs.setSportsMode(false);
      await open(tester);
      expect(find.byKey(const ValueKey('sports-guide')), findsNothing);
      expect(find.byKey(const ValueKey('card-nhl:game100')), findsOneWidget);
      // One tools row led by the day menu, as in Guide (owner, 2026-11-13).
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-chip-day:menu');
      await disposePage(tester);
    });

    testWidgets('regular Sports Trak: one row, day menu then the tools',
        (tester) async {
      await prefs.setSportsMode(false);
      await storage.setSportsLayout('guide');
      await open(tester);
      expect(getFocus(), 'sports-chip-league:all');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-chip-day:menu');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-chip-standings');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(getFocus(), 'sports-chip-day:menu');
      // Left of the day menu: the league rail.
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(getFocus(), startsWith('sports-chip-league:'));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-chip-day:menu');
      // Down: the list; Up from its first row: back on the row.
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(getFocus(), 'sports-guide');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(getFocus(), 'sports-chip-day:menu');
      // OK on the day menu opens the days, as in Sports Mode.
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Tomorrow'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    testWidgets('phone: a league line where the league changes',
        (tester) async {
      // Owner's iPhone photo (2026-11-19): Stars (NHL) then Colts (NFL)
      // with nothing between; phone rows have no league tag.
      await prefs.setSportsMode(false);
      prefs.isTelevision = false;
      await storage.setSportsLayout('guide');
      final nfl = _game(3, GameState.pre);
      await open(tester,
          games: [
            _game(1, GameState.pre),
            _game(2, GameState.pre),
            SportsGame(
                id: 'colts',
                league: sportsLeagueById('nfl')!,
                start: nfl.start,
                state: nfl.state,
                statusText: nfl.statusText,
                home: nfl.home,
                away: nfl.away),
          ],
          size: const Size(390, 844));
      final lines = find.byWidgetPredicate((w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('guide-league-'));
      expect(lines, findsNWidgets(2));
      final nflLine = tester.getRect(lines.last);
      expect(find.descendant(of: lines.last, matching: find.text('NFL')),
          findsOneWidget);
      expect(
          nflLine.top,
          greaterThanOrEqualTo(tester
              .getRect(find.byKey(const ValueKey('guide-row-nhl:game2')))
              .bottom));
      expect(
          nflLine.bottom,
          lessThanOrEqualTo(tester
              .getRect(find.byKey(const ValueKey('guide-row-nfl:colts')))
              .top));
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    for (final mode in [false, true]) {
      testWidgets(
          'one list: Down/Up through every section, rows stay on screen, '
          'Up from the top and Left leave it (mode=$mode)', (tester) async {
        await prefs.setSportsMode(mode);
        await storage.setSportsLayout('guide');
        await open(tester);
        expect(find.byKey(const ValueKey('card-nhl:game100')), findsNothing);
        await intoGuide(tester);
        expectSelected('nhl:game100'); // Live now comes first
        final order = [
          for (var i = 0; i < 18; i++) 'nhl:game$i',
          'nhl:game200',
        ];
        for (final key in order) {
          await press(tester, LogicalKeyboardKey.arrowDown);
          expect(getFocus(), 'sports-guide');
          expectSelected(key);
          final rect = tester.getRect(find.byKey(ValueKey('guide-row-$key')));
          expect(rect.bottom, lessThanOrEqualTo(541), reason: key);
          expect(rect.top, greaterThanOrEqualTo(0), reason: key);
        }
        // Down at the end stays on the last row.
        await press(tester, LogicalKeyboardKey.arrowDown);
        expectSelected('nhl:game200');
        for (var i = 0; i < order.length; i++) {
          await press(tester, LogicalKeyboardKey.arrowUp);
        }
        expectSelected('nhl:game100');
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(getFocus(), isNot('sports-guide'));
        expect(getFocus(), startsWith('sports-chip-'));
        // Back down: the row it was on.
        await press(tester, LogicalKeyboardKey.arrowDown);
        if (getFocus() != 'sports-guide') {
          await press(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(getFocus(), 'sports-guide');
        expectSelected('nhl:game100');
        await press(tester, LogicalKeyboardKey.arrowLeft);
        expect(getFocus(),
            startsWith(mode ? 'sports-chip-' : 'sports-chip-league:'));
        expect(tester.takeException(), isNull);
        await disposePage(tester);
      });
    }

    for (final mode in [false, true]) {
      testWidgets(
          'many games at once on a TV, no big matchup until one plays '
          '(mode=$mode)', (tester) async {
        await prefs.setSportsMode(mode);
        await storage.setSportsLayout('guide');
        await open(tester);
        await intoGuide(tester);
        var onScreen = 0;
        for (final key in [
          'nhl:game100',
          for (var i = 0; i < 18; i++) 'nhl:game$i',
          'nhl:game200',
        ]) {
          final row = find.byKey(ValueKey('guide-row-$key'));
          if (row.evaluate().isEmpty) continue;
          final r = tester.getRect(row);
          if (r.top >= 0 && r.bottom <= 540) onScreen++;
        }
        // Owner photo, 2026-11-07: the first Guide showed two.
        expect(onScreen, greaterThanOrEqualTo(6));
        expect(tester.takeException(), isNull);
        await disposePage(tester);
      });
    }

    testWidgets('OK previews the matched game, hold OK opens its menu',
        (tester) async {
      await prefs.setSportsMode(false);
      await storage.setSportsLayout('guide');
      final games = await matchedGames();
      await open(tester, games: games);
      await intoGuide(tester);
      expectSelected('nhl:game100');
      // Hold OK (the remote's own repeats): the game menu, nothing plays.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('On 1 channel'), findsOneWidget);
      expect(playback.plays, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Back on the list: OK previews in the hero.
      expect(getFocus(), 'sports-guide');
      await press(tester, LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 500));
      expect(playback.plays.map((c) => c.id), ['p1::0']);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    testWidgets('leagues follow the selector in Guide, not in Cards',
        (tester) async {
      await prefs.setSportsMode(false);
      final feed = _Feed([
        _game(100, GameState.live),
        for (var i = 0; i < 4; i++) _game(i, GameState.pre),
      ]);
      await open(tester, feed: feed);
      expect(getFocus(), 'sports-chip-league:all');
      final before = feed.requests.length;
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(getFocus(), 'sports-chip-league:nhl');
      await tester.pump(const Duration(milliseconds: 600));
      expect(feed.requests.length, before, reason: 'Cards: OK filters');
      await disposePage(tester);

      await storage.setSportsLayout('guide');
      await open(tester, feed: feed);
      expect(getFocus(), 'sports-chip-league:all');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(getFocus(), 'sports-chip-league:nhl');
      // Passing over a league quickly loads nothing.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 600));
      expect(feed.requests.last, ['nhl']);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 600));
      expect(feed.requests.last.length, greaterThan(1), reason: 'All again');
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    for (final (label, view, text) in [
      ('TV large text', const Size(960, 540), 1.3),
      ('phone', const Size(390, 844), 1.0),
      ('phone large text', const Size(390, 844), 1.3),
    ]) {
      for (final mode in [false, true]) {
        testWidgets('fits without overflow: $label (mode=$mode)',
            (tester) async {
          await prefs.setSportsMode(mode);
          await storage.setSportsLayout('guide');
          await open(tester, size: view, scale: text);
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('guide-row-nhl:game100')),
              findsOneWidget);
          await disposePage(tester);
        });
      }
    }
  });

  test('game card size: Large by default, per viewer, copied with Sports',
      () async {
    expect(storage.getSportsCardSize(), 'large');
    await storage.setSportsCardSize('small');
    expect(storage.getSportsCardSize(), 'small');
    expect(
        storage
            .exportForBackup()
            .keys
            .any((k) => k.contains('sports_card_size')),
        true);
    await storage.copyMainToViewer('copy', {ProfileCopy.sports},
        restricted: false);
    await storage.setActiveViewerId('other');
    expect(storage.getSportsCardSize(), 'large');
    await storage.setActiveViewerId('copy');
    expect(storage.getSportsCardSize(), 'small');
  });

  for (final (size, scale) in [('medium', 0.85), ('small', 0.72)]) {
    for (final mode in [false, true]) {
      testWidgets(
          '$size cards: rows scroll by the smaller card and keep focus on screen (mode=$mode)',
          (tester) async {
        await prefs.setSportsMode(mode);
        await storage.setSportsCardSize(size);
        await open(tester);
        tester
            .widget<InkWell>(find.byWidgetPredicate((w) =>
                w is InkWell &&
                w.focusNode?.debugLabel == 'sports-card-nhl:game0'))
            .focusNode!
            .requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(getFocus(), 'sports-card-nhl:game0');
        final first =
            tester.getRect(find.byKey(const ValueKey('card-nhl:game0')));
        // The item is the card plus its 12 px gap.
        expect(first.width, closeTo(268 * scale + 12, 0.5));
        for (var i = 0; i < 17; i++) {
          await press(tester, LogicalKeyboardKey.arrowRight);
          final key = 'nhl:game${i + 1}';
          expect(getFocus(), 'sports-card-$key');
          final rect = tester.getRect(find.byKey(ValueKey('card-$key')));
          expect(rect.right, lessThanOrEqualTo(970), reason: key);
          // Never under the league rail / left edge.
          expect(rect.left, greaterThan(mode ? 60 : 0), reason: key);
        }
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(getFocus(), 'sports-card-nhl:game200');
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(getFocus(), 'sports-card-nhl:game17');
        expect(tester.takeException(), isNull);
        await disposePage(tester);
      });
    }

    for (final (label, view, text) in [
      ('TV large text', const Size(960, 540), 1.3),
      ('phone', const Size(390, 844), 1.0),
      ('phone large text', const Size(390, 844), 1.3),
    ]) {
      testWidgets('$size cards fit without overflow: $label', (tester) async {
        await storage.setSportsCardSize(size);
        await open(tester, size: view, scale: text);
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        final card = find.byKey(const ValueKey('card-nhl:game0'));
        if (card.evaluate().isNotEmpty) {
          expect(tester.getRect(card).width, closeTo(268 * scale + 12, 0.5));
        }
        await disposePage(tester);
      });
    }
  }

  testWidgets('loading and empty days retain working rail and header controls',
      (tester) async {
    final gate = Completer<void>();
    await open(tester, feed: _Feed([], gate: gate));
    expect(getFocus(), 'sports-chip-league:nhl');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-league:nfl');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-league:all');
    gate.complete();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-day:menu');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-day:menu');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-standings');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets(
      'sidebar scroll reaches Sports Mode; switching off returns to root',
      (tester) async {
    await open(tester, games: []);
    for (var i = 0; i < 20; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    // Exit is the last row, the Sports Mode switch just above it.
    expect(getFocus(), 'sports-chip-mode:exit');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-mode:toggle');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SportsModeToggle), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(prefs.sportsMode, isFalse);
    expect(playback.stops, greaterThan(0));
    expect(Navigator.of(tester.element(find.byType(SportsScreen))).canPop(),
        isFalse);
    await disposePage(tester);
  });

  testWidgets('normal Sports Trak exposes the same Sports Mode switch',
      (tester) async {
    await prefs.setSportsMode(false);
    await open(tester, games: []);
    expect(find.byKey(const ValueKey('sports-mode-rail')), findsNothing);
    chip(tester, 'Sports Mode').focusNode.requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SportsModeToggle), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(prefs.sportsMode, isTrue);
    expect(find.byKey(const ValueKey('sports-mode-rail'), skipOffstage: false),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('day menu replaces the day strip and changes the day',
      (tester) async {
    await open(tester, games: []);
    await press(tester, LogicalKeyboardKey.arrowRight); // league:all
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-day:menu');
    expect(find.text('Yesterday'), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown); // Today -> Tomorrow
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsNothing);
    expect(
        tester
            .widget<SportsChip>(find.byWidgetPredicate((w) =>
                w is SportsChip &&
                w.focusNode.debugLabel == 'sports-chip-day:menu'))
            .label,
        'Tomorrow');
    expect(getFocus(), 'sports-chip-day:menu');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  group('next days under Today (owner, 2026-11-13)', () {
    SportsGame later(int day, int index) {
      final now = DateTime.now();
      return _game(index, GameState.pre,
          start: DateTime(now.year, now.month, now.day + day, 19));
    }

    _Feed feed() => _Feed([], days: {
          0: [_game(100, GameState.live), _game(1, GameState.pre)],
          // The same game listed again the next day (a game past midnight,
          // a golf week): one card, on its first day.
          1: [later(1, 301), _game(1, GameState.pre)],
          2: [later(2, 302)],
          3: [later(3, 303)],
          4: [later(4, 304)],
        });

    Finder card(int index) => find.byKey(ValueKey('card-nhl:game$index'));

    testWidgets('Cards: a row per day, Down walks them, three days only',
        (tester) async {
      await prefs.setSportsMode(false);
      await open(tester, feed: feed());
      await tester.pumpAndSettle();
      expect(find.text('Tomorrow'), findsOneWidget);
      for (final index in [100, 1, 301, 302, 303]) {
        expect(card(index), findsOneWidget, reason: 'game$index');
      }
      expect(card(304), findsNothing);
      tester
          .widget<InkWell>(find.byWidgetPredicate((w) =>
              w is InkWell &&
              w.focusNode?.debugLabel == 'sports-card-nhl:game100'))
          .focusNode!
          .requestFocus();
      await tester.pump();
      for (final index in [1, 301, 302, 303]) {
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(getFocus(), 'sports-card-nhl:game$index');
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(getFocus(), 'sports-card-nhl:game303', reason: 'last row');
      for (final index in [302, 301, 1, 100]) {
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(getFocus(), 'sports-card-nhl:game$index');
      }
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    testWidgets('another day in the menu shows that day only', (tester) async {
      await prefs.setSportsMode(false);
      await open(tester, feed: feed());
      await tester.pumpAndSettle();
      chip(tester, 'Today').focusNode.requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown); // Today -> Tomorrow
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(card(301), findsOneWidget);
      expect(card(302), findsNothing);
      expect(card(100), findsNothing);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });

    testWidgets('Sports Mode shows the next days too (owner, +790)',
        (tester) async {
      await prefs.setSportsMode(true);
      await open(tester, feed: feed());
      await tester.pumpAndSettle();
      expect(card(100), findsOneWidget);
      expect(card(301), findsOneWidget);
      expect(card(304), findsNothing, reason: 'three days only');
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  });

  for (final size in [const Size(390, 844), const Size(960, 540)]) {
    testWidgets('game content fits $size with large text', (tester) async {
      L10n.code = 'el';
      await open(tester, size: size, scale: 1.5);
      expect(tester.takeException(), isNull);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  for (final locale in ['en', 'fr', 'el']) {
    testWidgets('narrow $locale large text keeps all controls reachable',
        (tester) async {
      L10n.code = locale;
      await open(tester, games: [], size: const Size(390, 844), scale: 1.4);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown); // day menu
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(getFocus(), 'sports-chip-myteams');
      expect(tester.takeException(), isNull);
      await disposePage(tester);
    });
  }

  SportsGame leagueGame(String id) {
    final base = _game(1, GameState.pre);
    return SportsGame(
        id: id,
        league: sportsLeagueById(id)!,
        start: base.start,
        state: base.state,
        statusText: base.statusText,
        home: base.home,
        away: base.away);
  }

  Finder leagueControl(String id) => find.byWidgetPredicate((widget) =>
      widget.key == ValueKey('league:$id') ||
      widget.key == ValueKey('rail-league:$id') ||
      widget.key == ValueKey('sports-mode-league:$id'));

  for (final mode in [false, true]) {
    for (final size in [const Size(960, 540), const Size(390, 844)]) {
      testWidgets(
          'empty leagues hide in navigation only; failed schedules remain (mode=$mode, $size)',
          (tester) async {
        await prefs.setSportsMode(mode);
        await storage.setSportsHideEmptyLeagues(true);
        final saved = List<String>.of(storage.getSportsLeagues()!);
        await open(tester,
            size: size,
            feed: _Feed([], days: {
              0: [leagueGame('nhl'), leagueGame('esp.1')]
            }, unavailable: {
              'nfl'
            }));
        for (final id in ['nhl', 'nfl', 'esp.1']) {
          expect(leagueControl(id), findsOneWidget);
        }
        for (final id in ['nba', 'mlb', 'eng.1', 'uefa.champions']) {
          expect(leagueControl(id), findsNothing);
        }
        expect(storage.getSportsLeagues(), saved);
        expect(tester.takeException(), isNull);
        await disposePage(tester);
      });
    }
  }

  testWidgets(
      'disabled hiding preserves favorite-only loading and every saved league',
      (tester) async {
    await storage.setSportsFavoriteLeague('nfl');
    final feed = _Feed([], days: {
      0: [leagueGame('nhl')]
    });
    await open(tester, feed: feed);
    expect(feed.requests.first, ['nfl']);
    for (final id in storage.getSportsLeagues()!) {
      expect(leagueControl(id), findsOneWidget);
    }
    expect(getFocus(), 'sports-chip-league:nfl');
    await disposePage(tester);
  });

  testWidgets(
      'empty favorite falls back to All without changing saved favorite or order',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    await storage.setSportsFavoriteLeague('nfl');
    final saved = List<String>.of(storage.getSportsLeagues()!);
    final feed = _Feed([], days: const {});
    await open(tester, feed: feed);
    expect(feed.requests.first, saved);
    for (final id in saved) {
      expect(leagueControl(id), findsNothing);
    }
    expect(chip(tester, 'All').selected, true);
    expect(leagueControl('edit'), findsOneWidget);
    expect(storage.getSportsFavoriteLeague(), 'nfl');
    expect(storage.getSportsLeagues(), saved);
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets(
      'hiding follows Tomorrow and loads all leagues even with a league selected',
      (tester) async {
    await prefs.setSportsMode(false);
    await storage.setSportsHideEmptyLeagues(true);
    final feed = _Feed([], days: {
      0: [leagueGame('nhl')],
      1: [leagueGame('esp.1')]
    });
    await open(tester, feed: feed);
    chip(tester, 'NHL').focusNode.requestFocus();
    await tester.pump();
    final before = feed.requests.length;
    await press(tester, LogicalKeyboardKey.select);
    expect(chip(tester, 'NHL').selected, true);
    // Today's load (the next days' rows load after it).
    expect(feed.requests[before], storage.getSportsLeagues());
    chip(tester, 'Today').focusNode.requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown); // Today -> Tomorrow
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(leagueControl('nhl'), findsNothing);
    expect(leagueControl('esp.1'), findsOneWidget);
    expect(chip(tester, 'All').selected, true);
    expect(getFocus(), 'sports-chip-day:menu');
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets(
      'refresh restores focus when a league vanishes or crosses the top-five boundary',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    final days = {
      0: [for (final id in storage.getSportsLeagues()!) leagueGame(id)]
    };
    final feed = _Feed([], days: days);
    await open(tester, feed: feed);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-league:nfl');
    days[0] = [leagueGame('esp.1')];
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(getFocus(), 'sports-chip-league:esp.1');
    expect(leagueControl('nfl'), findsNothing);
    days[0] = [for (final id in storage.getSportsLeagues()!) leagueGame(id)];
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(getFocus(), 'sports-chip-league:esp.1');
    expect(find.byKey(const ValueKey('league:esp.1')), findsOneWidget);
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets(
      'disabling hiding restores full navigation and focus after returning from settings',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    await open(tester,
        feed: _Feed([], days: {
          0: [leagueGame('esp.1')]
        }));
    expect(getFocus(), 'sports-chip-league:esp.1');
    await storage.setSportsHideEmptyLeagues(false);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    // The rail collapses when the focused league moves into the floating
    // bar; all league destinations must still be present in its entries.
    expect(
        tester
            .widget<SportsModeShell>(find.byType(SportsModeShell))
            .entries
            .map((entry) => entry.id),
        containsAll(
            storage.getSportsLeagues()!.take(5).map((id) => 'league:$id')));
    for (final id in storage.getSportsLeagues()!.skip(5)) {
      expect(leagueControl(id), findsOneWidget);
    }
    expect(getFocus(), 'sports-chip-league:esp.1');
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets(
      'previously empty leagues return when a refresh becomes unavailable',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    final unavailable = <String>{};
    await open(tester,
        feed: _Feed([], days: const {}, unavailable: unavailable));
    expect(leagueControl('nfl'), findsNothing);
    unavailable.add('nfl');
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(leagueControl('nfl'), findsOneWidget);
    expect(leagueControl('nhl'), findsNothing);
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets(
      'reordering skips hidden leagues and preserves full saved membership',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    final days = {
      0: [leagueGame('nhl'), leagueGame('nba')]
    };
    await open(tester, feed: _Feed([], days: days));
    final saved = List<String>.of(storage.getSportsLeagues()!);
    await holdSelect(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    final after = storage.getSportsLeagues()!;
    expect(after.indexOf('nba'), lessThan(after.indexOf('nhl')));
    expect(after.toSet(), saved.toSet());
    expect(leagueControl('nfl'), findsNothing);
    expect(getFocus(), 'sports-chip-league:nhl');
    days[0] = [leagueGame('nba')];
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(
        leagueControl('nhl'), findsOneWidget); // finish the move before hiding
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(leagueControl('nhl'), findsNothing);
    expect(getFocus(), 'sports-chip-league:nba');
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets('loading does not hide leagues before schedule confirmation',
      (tester) async {
    await storage.setSportsHideEmptyLeagues(true);
    final gate = Completer<void>();
    await open(tester, feed: _Feed([], gate: gate, days: const {}));
    for (final id in storage.getSportsLeagues()!) {
      expect(leagueControl(id), findsOneWidget);
    }
    gate.complete();
    await tester.pumpAndSettle();
    for (final id in storage.getSportsLeagues()!) {
      expect(leagueControl(id), findsNothing);
    }
    expect(tester.takeException(), null);
    await disposePage(tester);
  });

  testWidgets('dedicated My Teams row has no duplicate card focus nodes',
      (tester) async {
    await storage.setSportsFollowedTeams(['nhl|home0']);
    prefs.setRefinedFinish(true);
    await open(tester, size: const Size(1280, 720));
    if (Platform.environment['SPORTS_MODE_PREVIEW'] == '1') {
      await tester.runAsync(() async {
        final view =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
        final image = await view.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('Logs/sports-mode-wide.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    expect(find.byKey(const ValueKey('card-nhl:game0')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-card-nhl:game0');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  testWidgets('regular Sports Trak: league rail expands and links to the page',
      (tester) async {
    await prefs.setSportsMode(false);
    await open(tester, games: []);
    await tester.pumpAndSettle();
    expect(find.byType(SportsLeagueRail), findsOneWidget);
    expect(getFocus(), 'sports-chip-league:all');
    expect(find.text('All leagues'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(getFocus(), 'sports-chip-rail:expand');
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(storage.getSportsRailExpanded(), isTrue);
    expect(find.text('All leagues'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(getFocus(), 'sports-chip-league:nhl');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(getFocus(), 'sports-chip-day:menu');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(getFocus(), 'sports-chip-league:all');
    expect(tester.takeException(), isNull);
    await disposePage(tester);
  });

  // media_kit (computers, iPhone, Apple TV) offers it too, into its own
  // Multiview (DesktopMultiviewScreen), the checked games in order. A remote
  // on both (Apple TV on media_kit); its keys go with Android's key map, as
  // Windows' has no Select key.
  for (final (platform, screen) in [
    (TargetPlatform.android, MultiviewScreen),
    (TargetPlatform.windows, DesktopMultiviewScreen),
  ]) {
    testWidgets(
        'hold OK > Play in Multiview opens the checked live games '
        '(${platform.name})', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await prefs.setSportsMode(false);
      final games = await matchedGames();
      final routes = _MultiviewRoutes();
      await open(tester, games: games, observer: routes);
      await tester.pumpAndSettle();
      InkWell card(String id) => tester.widget<InkWell>(find.byWidgetPredicate(
          (w) => w is InkWell && w.focusNode?.debugLabel == 'sports-card-$id'));
      card('nhl:game100').focusNode!.requestFocus();
      await tester.pump();
      await holdSelect(tester, platform: 'android');
      final entry = find.text('Play in Multiview');
      await tester.scrollUntilVisible(entry, 120,
          scrollable: find
              .descendant(
                  of: find.byType(Dialog), matching: find.byType(Scrollable))
              .first);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
      card('nhl:game101').focusNode!.requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.select, platform: 'android');
      expect(find.byIcon(Icons.check), findsNWidgets(2));
      expect(playback.plays, isEmpty);
      await press(tester, LogicalKeyboardKey.mediaPlayPause,
          platform: 'android');
      await tester.pumpAndSettle();
      expect(routes.screens, [screen]);
      expect(routes.channels.map((c) => c.id), ['p1::0', 'p1::1']);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(tester.takeException(), isNull);
      await disposePage(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Live now group: one row per game, hold OK = its sources',
      (tester) async {
    Channel ch(String id) => Channel(
        id: 'p1::$id',
        rawId: id,
        playlistId: 'p1',
        name: 'Channel $id',
        group: 'Sports',
        url: 'https://test/$id');
    final played = <String>[];
    final panel = GlobalKey<SportsModeLivePanelState>();
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: Align(
          alignment: Alignment.centerLeft,
          child: SportsModeLivePanel(
            key: panel,
            onPlay: (c, _) async => played.add(c.id),
            liveGames: () async => [
              (
                id: 'g1',
                title: 'A vs B',
                note: "16'",
                channels: [ch('1'), ch('2')]
              ),
              (id: 'g2', title: 'C vs D', note: "18'", channels: [ch('3')]),
            ],
          ),
        )))));
    await tester.pumpAndSettle();
    final group = find.text('Live now');
    expect(group, findsOneWidget);
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(find.text('Channel 1'), findsOneWidget);
    expect(find.text('Channel 2'), findsNothing);
    expect(find.text('Channel 3'), findsOneWidget);
    expect(find.textContaining('2 sources'), findsOneWidget);
    // Hold OK on the first game: its sources.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(played, isEmpty);
    expect(find.text('Channel 2'), findsOneWidget);
    expect(find.text('Channel 3'), findsNothing);
    // Back: the games again; a short OK plays the best channel.
    expect(panel.currentState!.back(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Channel 3'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(played, ['p1::1']);
    expect(tester.takeException(), isNull);
  });

  for (final multiview in [true, false]) {
    testWidgets(
        multiview
            ? "Multiview's picker: each channel shows its connections in use "
                '(Apple TV 1144: none in the guide-style picker)'
            : 'Sports Trak: no connection tag', (tester) async {
      final check = ConnectionCheck.instance;
      check.reset();
      check.accountOf = (id) => id == 'p1'
          ? ConnectionAccount(
              key: 'p1.example|u',
              name: 'Blcktv',
              max: 3,
              status: () async => (max: 3, active: 2))
          : null;
      addTearDown(() => check
        ..reset()
        ..accountOf = (_) => null);
      Channel ch(String id) => Channel(
          id: 'p1::$id',
          rawId: id,
          playlistId: 'p1',
          name: 'Channel $id',
          group: 'Sports',
          url: 'https://test/$id');
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: Align(
            alignment: Alignment.centerLeft,
            child: SportsModeLivePanel(
              onPlay: (c, _) async {},
              showConnections: multiview,
              liveGames: () async => [
                (id: 'g1', title: 'A vs B', note: null, channels: [ch('1')]),
                (id: 'g2', title: 'C vs D', note: null, channels: [ch('2')]),
              ],
            ),
          )))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Live now'));
      await tester.pumpAndSettle();
      expect(find.text('Channel 1'), findsOneWidget);
      expect(find.byType(ConnectionSourceTag),
          multiview ? findsNWidgets(2) : findsNothing);
      expect(find.text('2/3'), multiview ? findsNWidgets(2) : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      "Multiview's picker: Playlists jumps to another playlist's groups, "
      'with its connections (owner, 2026-12-03)', (tester) async {
    final check = ConnectionCheck.instance;
    check.reset();
    check.accountOf = (id) => switch (id) {
          'p1' => ConnectionAccount(
              key: 'p1.example|u',
              name: 'Blcktv',
              max: 3,
              status: () async => (max: 3, active: 2)),
          'p2' => ConnectionAccount(
              key: 'p2.example|u',
              name: 'Dom',
              max: 2,
              status: () async => (max: 2, active: 1)),
          _ => null,
        };
    addTearDown(() => check
      ..reset()
      ..accountOf = (_) => null);
    Channel ch(String playlistId, String id, String group) => Channel(
        id: '$playlistId::$id',
        rawId: id,
        playlistId: playlistId,
        name: 'Channel $id',
        group: group,
        url: 'https://test/$id');
    playlist
      ..live = [ch('p1', '1', 'Sports')]
      ..more = [
        M3uGroup(
            title: 'News', playlistId: 'p2', channels: [ch('p2', '7', 'News')]),
        M3uGroup(
            title: 'Kids', playlistId: 'p2', channels: [ch('p2', '8', 'Kids')]),
      ]
      ..names = {'p1': 'Blcktv', 'p2': 'Dom'};
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: Align(
          alignment: Alignment.centerLeft,
          child: SportsModeLivePanel(
              onPlay: (c, _) async {}, showConnections: true),
        )))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(find.text('Jump to playlist'), findsOneWidget);
    expect(find.text('1 groups'), findsOneWidget);
    expect(find.text('2 groups'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    // The menu's row (the column also names the playlist beside its groups).
    await tester.tap(find.text('Dom').last);
    await tester.pumpAndSettle();
    expect(find.text('Jump to playlist'), findsNothing);
    // OK opens the group the cursor landed on: Dom's first group.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Channel 7'), findsOneWidget);
    expect(find.text('Channel 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one playlist: no Playlists row', (tester) async {
    playlist.live = [
      Channel(
          id: 'p1::1',
          rawId: '1',
          playlistId: 'p1',
          name: 'Channel 1',
          group: 'Sports',
          url: 'https://test/1')
    ];
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: SportsModeLivePanel(
                    onPlay: (c, _) async {}, showConnections: true)))));
    await tester.pumpAndSettle();
    expect(find.text('Playlists'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Records Multiview pushes (Android's or the media_kit one) and removes
/// them (no video in a widget test).
class _MultiviewRoutes extends NavigatorObserver {
  final List<Channel> channels = [];
  final List<Type> screens = [];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null || route is! MaterialPageRoute) return;
    final page = route.builder(navigator!.context);
    final initial = switch (page) {
      MultiviewScreen(:final initialChannels) => initialChannels,
      DesktopMultiviewScreen(:final initialChannels) => initialChannels,
      _ => null,
    };
    if (initial == null) return;
    screens.add(page.runtimeType);
    channels.addAll(initial);
    scheduleMicrotask(() => navigator!.removeRoute(route));
  }
}
