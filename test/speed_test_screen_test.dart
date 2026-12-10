import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/settings/speed_test_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/speed_test.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/mode_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Channel ch(String rawId, {String url = 'http://p.test/live/1.ts'}) => Channel(
    id: 'p::$rawId',
    rawId: rawId,
    playlistId: 'p',
    name: 'Channel $rawId',
    url: url,
    group: 'G');

void main() {
  test('the channels to test: live ones from the history, newest first', () {
    final list = SpeedTestScreen.channelsToTest([
      ch('1'),
      ch('xt_vod_9'), // a movie
      ch('rec_3'), // a recording
      ch('1'), // seen already
      ch('2', url: ''),
      ch('4'),
    ]);
    expect(list.map((c) => c.rawId), ['1', '4']);
  });

  testWidgets('no history: Start focused, and how to test the provider too',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final playback =
        PlaybackService(storage, PlaylistManager(storage, CatalogDatabase()));
    final prefs = AppPreferences(storage);
    await prefs.init();
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider.value(value: playback),
    ], child: const MaterialApp(home: SpeedTestScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Start the test'), findsOneWidget);
    expect(find.text('Play a live channel once to test your provider too.'),
        findsOneWidget);
    final focused = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<ModeButton>();
    expect(focused?.label, 'Start the test');
  });

  testWidgets('results fit a TV screen side by side (owner\'s 1104 photo)',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final playback =
        PlaybackService(storage, PlaylistManager(storage, CatalogDatabase()));
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: playback),
        ],
        child: const MaterialApp(
            home: SpeedTestScreen(debugResults: (
          internet: InternetResult(mbps: 54.8, pingMs: 15),
          provider: ProviderResult(
              format: StreamFormat.ts,
              firstByteMs: 800,
              receivedMbps: 21,
              needMbps: 16.2,
              pace: 1.4,
              steadyPace: 1.0),
        )))));
    await tester.pumpAndSettle();
    final internet = tester.getRect(find.text('Internet'));
    final verdict = tester.getRect(
        find.text('Keeps up: this channel comes in faster than it plays.'));
    // Side by side: the provider's card starts level with the internet's.
    expect(verdict.left, greaterThan(internet.right));
    // The explanation gives its place to the results.
    expect(find.textContaining('See how fast'), findsNothing);
    final intro = tester.getTopLeft(find.text('Test again'));
    final summary = tester.getBottomLeft(find.textContaining('All good'));
    // The floating panel's list is ~390 high on a 960x540 TV (the photo).
    expect(summary.dy - intro.dy, lessThan(390 - 32));
    // Down from the buttons reaches the results (a short screen scrolls).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.widget, isA<Focus>());
  });
}
