import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/app_exit.dart';
import 'package:nox_iptv/services/desktop_tray.dart';
import 'package:nox_iptv/services/music_server/music_server.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Windows: V-Musik settings > V-Musik server > Keep running when VesperTV is
/// closed (owner, 2026-12-09): closing hides the window beside the clock
/// while the server is on, the icon says whether someone plays, the PC
/// stays awake meanwhile, and Quit in its menu really quits.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const tray = MethodChannel('vespertv/desktop_tray');
  const window = MethodChannel('window_manager');

  late StorageService storage;
  late MusicServer server;
  late List<String> trayCalls;
  late List<String> windowCalls;
  late int videoStops;
  late int musicStops;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    trayCalls = [];
    windowCalls = [];
    videoStops = 0;
    musicStops = 0;
    messenger.setMockMethodCallHandler(tray, (call) async {
      final args = call.arguments;
      trayCalls.add(switch (call.method) {
        'show' => 'show ${(args as Map)['status']}',
        'keepAwake' || 'setStartsWithWindows' => '${call.method} $args',
        _ => call.method,
      });
      return switch (call.method) {
        'show' || 'setStartsWithWindows' => true,
        'startsWithWindows' || 'startedHidden' => false,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(window, (call) async {
      windowCalls.add(call.method);
      return switch (call.method) {
        'isFullScreen' => true,
        final m when m.startsWith('is') => false,
        _ => null,
      };
    });
    server = MusicServer(
      storage: storage,
      profiles: () => const <ViewerProfile>[],
      catalogFor: (_) => throw UnimplementedError(),
      audio: (_) async => null,
      defaultPort: 0,
    );
    DesktopTray.debugSupported = true;
    DesktopTray.attach(
      storage: storage,
      server: server,
      stopVideo: () async => videoStops++,
      stopMusic: () async => musicStops++,
    );
  });

  tearDown(() async {
    DesktopTray.debugReset();
    DesktopTray.debugSupported = null;
    AppExit.resetQuit();
    await server.setOn(false);
    server.dispose();
    messenger.setMockMethodCallHandler(tray, null);
    messenger.setMockMethodCallHandler(window, null);
  });

  test('off: closing quits as before, no icon', () async {
    await server.setOn(true);
    await DesktopTray.debugUpdate();
    expect(DesktopTray.keepsRunning, isFalse);
    expect(await DesktopTray.hideInsteadOfQuit(), isFalse);
    expect(trayCalls.where((c) => c.startsWith('show')), isEmpty);
    expect(windowCalls, isNot(contains('hide')));
  });

  test('on with the server off: nothing to keep running', () async {
    await DesktopTray.setKeepRunning(storage, true);
    expect(DesktopTray.keepsRunning, isFalse);
    expect(await DesktopTray.hideInsteadOfQuit(), isFalse);
  });

  test('on: closing hides beside the clock; Quit from the icon quits',
      () async {
    await server.setOn(true);
    await DesktopTray.setKeepRunning(storage, true);
    expect(trayCalls, contains('show V-Musik server: on'));

    // The window's X (AppExit.quit): hidden, videos and music stopped, no destroy.
    await AppExit.quit();
    expect(DesktopTray.hidden, isTrue);
    expect(videoStops, 1);
    expect(musicStops, 1);
    expect(windowCalls, contains('hide'));
    expect(windowCalls, isNot(contains('destroy')));

    // Someone plays from an iPhone: the icon says so, the PC stays awake.
    server.lastAudioAt = DateTime.now();
    await DesktopTray.debugUpdate();
    expect(trayCalls, contains('show V-Musik server: playing'));
    expect(trayCalls, contains('keepAwake true'));

    // A click on the icon: the window again.
    windowCalls.clear();
    await messenger.handlePlatformMessage(tray.name,
        tray.codec.encodeMethodCall(const MethodCall('open')), (_) {});
    expect(windowCalls, containsAll(['show', 'focus']));
    expect(DesktopTray.hidden, isFalse);

    // Quit in its menu: really quits.
    windowCalls.clear();
    await messenger.handlePlatformMessage(tray.name,
        tray.codec.encodeMethodCall(const MethodCall('quit')), (_) {});
    expect(windowCalls, contains('destroy'));
  });

  test('the server turned off while hidden: the window comes back', () async {
    await server.setOn(true);
    await DesktopTray.setKeepRunning(storage, true);
    server.lastAudioAt = DateTime.now();
    expect(await DesktopTray.hideInsteadOfQuit(), isTrue);
    expect(trayCalls, contains('keepAwake true'));
    windowCalls.clear();
    await server.setOn(false);
    await DesktopTray.debugUpdate();
    expect(trayCalls, contains('hide'));
    expect(trayCalls.last, isNot('keepAwake true'));
    expect(trayCalls, contains('keepAwake false'));
    expect(windowCalls, contains('show'));
    expect(DesktopTray.hidden, isFalse);
  });

  test('turning it off takes VesperTV out of Windows startup', () async {
    await DesktopTray.setKeepRunning(storage, true);
    await DesktopTray.setStartsWithWindows(true);
    await DesktopTray.setKeepRunning(storage, false);
    expect(
        trayCalls,
        containsAllInOrder(
            ['setStartsWithWindows true', 'setStartsWithWindows false']));
    expect(storage.getMusicServerBackground(), isFalse);
  });

  test('listening: only the last 90 seconds count', () {
    expect(server.listening, isFalse);
    server.lastAudioAt = DateTime.now().subtract(const Duration(seconds: 30));
    expect(server.listening, isTrue);
    server.lastAudioAt = DateTime.now().subtract(const Duration(minutes: 2));
    expect(server.listening, isFalse);
  });
}
