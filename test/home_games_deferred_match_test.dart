import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/startup_jobs.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  final plays = <String>[];

  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel.id);
    currentChannel = channel;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    currentChannel = null;
    notifyListeners();
  }
}

SportsTeam _team(String name) =>
    SportsTeam(id: name, name: name, shortName: name, abbreviation: name);

SportsGame _game(String id, int minutesAgo) => SportsGame(
      id: id,
      league: sportsLeagueById('nhl')!,
      start: DateTime.now().subtract(Duration(minutes: minutesAgo)),
      state: GameState.live,
      statusText: '2nd',
      home: _team('H$id'),
      away: _team('A$id'),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Home with only Today's games: two live games on [GuidePlaylist]'s
  /// channel, which the stand-in knows only when asked to match.
  Future<({_Playback playback, List<bool> asks, Future<void> Function() close})>
      home(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    await storage.setHomeRows([
      for (final kind in HomeRowKind.values)
        kind == HomeRowKind.games ? kind.id : '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(storage);
    final playback = _Playback(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    final archive = ArchiveService(storage);
    final asks = <bool>[];
    final games = [_game('1', 40), _game('2', 20)];
    MultiviewSports.debugGames = (match) async {
      asks.add(match);
      return [
        for (final g in games)
          (
            game: g,
            matches: match
                ? [ChannelMatch(playlist.live, MatchReason.guide, 100)]
                : const <ChannelMatch>[],
          )
      ];
    };
    addTearDown(() => MultiviewSports.debugGames = null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    StartupJobs.begin();
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider<ArchiveService>.value(value: archive),
    ], child: const MaterialApp(home: HomeScreen())));
    await tester.pumpAndSettle();
    Future<void> close() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 11));
      viewers.dispose();
      playback.dispose();
      playlist.dispose();
      epg.dispose();
      archive.dispose();
      prefs.dispose();
      StartupJobs.reset();
    }

    return (playback: playback, asks: asks, close: close);
  }

  testWidgets('right after a launch the cards show without a channel match',
      (tester) async {
    final h = await home(tester);
    await tester.pump(const Duration(seconds: 30));
    expect(h.asks, [false]);
    await h.close();
  });

  testWidgets('the remote resting on a game asks for the channels once',
      (tester) async {
    final h = await home(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.asks, [false], reason: 'passing over it asks nothing');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(h.asks, [false, true]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(seconds: 2));
    expect(h.asks, [false, true]);
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('OK before the match finds the channel, then plays it',
      (tester) async {
    final h = await home(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(h.asks.where((m) => m), hasLength(1));
    expect(h.playback.plays, hasLength(1));
    await h.close();
  });

  testWidgets('once the launch has settled the channels come by themselves',
      (tester) async {
    final h = await home(tester);
    await tester.pump(StartupJobs.settleAfter);
    await tester.pumpAndSettle();
    expect(h.asks, [false, true]);
    await h.close();
  });
}
