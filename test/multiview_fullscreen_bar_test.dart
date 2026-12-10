
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/multiview_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'native_live_zap_test.dart' show ZapController, ZapPlaylist, ZapStorage;

class _VideoPlatform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int textureId) => const SizedBox();
  @override
  Future<void> dispose(int textureId) async {}
}

/// Owner, Fire Stick, 2026-11-29: "When I full screen one of the view I
/// don't have any option bar. Down arrow should open it if I want to
/// skip/rewind/pause/audio ... Because OK reopens the multiview menu".
void main() {
  testWidgets('full screen: Down opens the bar, Up and Back close it',
      (tester) async {
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _VideoPlatform();
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        {AppConstants.keyMultiviewHideTips: true});
    final storage = ZapStorage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = ZapPlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
    final channel = Channel(
        id: 'p::tsn',
        rawId: 'tsn',
        playlistId: 'p',
        name: 'TSN 1',
        group: 'Sports',
        url: 'http://host/live/u/p/1.ts');
    final controller = ZapController();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider.value(value: epg),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MultiviewScreen(
                        handover: (channel: channel, controller: controller)))),
                child: const Text('Open Multiview'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open Multiview'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));

    // OK on the screen > Full screen.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Full screen'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Exit full screen'), findsNothing);

    // Down: the bar, the remote on its first button.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exit full screen'), findsOneWidget);
    expect(find.text('Stream sources'), findsOneWidget);
    final first = FocusManager.instance.primaryFocus!;
    expect(first.debugLabel, 'multiview-bar-first');

    // Up: closed.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exit full screen'), findsNothing);

    // Down again, then Back: only the bar closes, Multiview stays.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exit full screen'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exit full screen'), findsNothing);
    expect(find.byType(MultiviewScreen), findsOneWidget);
    expect(find.text('Open Multiview'), findsNothing);

    // It hides by itself after a while.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exit full screen'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Exit full screen'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'live screen in full screen: -/+ move in its copy, LIVE, off on leaving',
      (tester) async {
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _VideoPlatform();
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    // The native player's live copy (Live pause & rewind).
    final calls = <String>[];
    var behindMs = 0;
    const stats = MethodChannel('vespertv/stats');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(stats, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'setTimeshift':
          calls.add('set on=${args['on']} tile=${args['tile']}');
          return {'on': args['on'] == true};
        case 'timeshiftJump':
          final d = (args['deltaMs'] as int);
          behindMs = d > 3600000 ? 0 : (behindMs - d).clamp(0, 600000);
          calls.add('jump $d');
          return {'on': true, 'behindMs': behindMs};
        case 'timeshiftState':
          return {'on': true, 'behindMs': behindMs};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(stats, null));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        {AppConstants.keyMultiviewHideTips: true});
    final storage = ZapStorage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = ZapPlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
    final channel = Channel(
        id: 'p::tsn',
        rawId: 'tsn',
        playlistId: 'p',
        name: 'TSN 1',
        group: 'Sports',
        url: 'http://host/live/u/p/1.ts');
    final controller = ZapController();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider.value(value: epg),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MultiviewScreen(
                        handover: (channel: channel, controller: controller)))),
                child: const Text('Open Multiview'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open Multiview'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));

    // OK on the screen > Full screen.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Full screen'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Exit full screen'), findsNothing);

    expect(calls, contains('set on=true tile=true'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Back 10 s'), findsOneWidget);
    expect(find.text('Ahead 10 s'), findsOneWidget);
    expect(find.text('LIVE'), findsNothing);
    await tester.tap(find.text('Back 10 s'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, contains('jump -10000'));
    expect(find.text('LIVE'), findsOneWidget);
    await tester.tap(find.text('LIVE'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('LIVE'), findsNothing);

    // Leaving full screen: back to live, no copy kept.
    await tester.tap(find.text('Exit full screen'));
    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, 'set on=false tile=null');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
