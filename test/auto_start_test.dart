import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/auto_start.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Profiles & startup > Startup > Open by itself (Discord,
/// 2026-11-27: "auto start on return out of sleep mode and reboot ... on live
/// tv"): after a restart (Display over other apps, or the add-on) and on
/// waking up (the remote buttons add-on, version 2+).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what a choice still needs', () {
    ({bool installed, bool connected, int version}) addon(
            {bool installed = true,
            bool connected = true,
            int version = AutoStart.addonVersion}) =>
        (installed: installed, connected: connected, version: version);
    const allowed = (overlay: true, overlaySettings: true);
    const refused = (overlay: false, overlaySettings: true);
    const hidden = (overlay: false, overlaySettings: false);

    test('off needs nothing', () {
      expect(
          AutoStart.need(choice: 'off', addon: null, device: refused), isNull);
    });

    test('waking up needs the add-on: installed, version 3, turned on', () {
      expect(
          AutoStart.need(
              choice: 'wake',
              addon: addon(installed: false, version: 0),
              device: allowed),
          AutoStartNeed.installAddon);
      expect(
          AutoStart.need(
              choice: 'wake', addon: addon(version: 1), device: allowed),
          AutoStartNeed.updateAddon);
      // Version 2 took Projectivy on Google TV for another app (LOG-8WJJ7Q).
      expect(
          AutoStart.need(
              choice: 'wake', addon: addon(version: 2), device: allowed),
          AutoStartNeed.updateAddon);
      expect(
          AutoStart.need(
              choice: 'wake', addon: addon(connected: false), device: allowed),
          AutoStartNeed.turnOnAddon);
      // The add-on opens it after a restart too: no overlay needed.
      expect(AutoStart.need(choice: 'wake', addon: addon(), device: refused),
          isNull);
    });

    test('a restart needs Display over other apps, unless the add-on is on',
        () {
      expect(
          AutoStart.need(
              choice: 'boot',
              addon: addon(installed: false, version: 0),
              device: allowed),
          isNull);
      expect(
          AutoStart.need(
              choice: 'boot',
              addon: addon(installed: false, version: 0),
              device: refused),
          AutoStartNeed.allowOverlay);
      expect(
          AutoStart.need(
              choice: 'boot',
              addon: addon(installed: false, version: 0),
              device: hidden),
          AutoStartNeed.overlayHidden);
      expect(AutoStart.need(choice: 'boot', addon: addon(), device: hidden),
          isNull);
      // Version 1 doesn't open VesperTV: the permission is still needed.
      expect(
          AutoStart.need(
              choice: 'boot', addon: addon(version: 1), device: refused),
          AutoStartNeed.allowOverlay);
    });
  });

  group('the choice', () {
    late StorageService storage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    test('off by default; unknown values read as off', () async {
      expect(storage.getAutoStart(), 'off');
      await storage.setAutoStart('wake');
      expect(storage.getAutoStart(), 'wake');
      await storage.setAutoStart('sometimes');
      expect(storage.getAutoStart(), 'off');
    });

    test('this box only: never transferred or synced, kept by a backup',
        () async {
      await storage.setAutoStart('boot');
      expect(storage.exportForTransfer().keys,
          isNot(contains(AppConstants.keyAutoStart)));
      expect(
          storage.exportForBackup().keys, contains(AppConstants.keyAutoStart));
    });
  });

  group('Settings row', () {
    late StorageService storage;
    late AppPreferences prefs;
    late List<SettingsCategory> categories;
    final calls = <String>[];
    Map<String, Object?> addon = {};
    Map<String, Object?> device = {};

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const autoStartChannel = MethodChannel('vespertv/auto_start');
    const remoteChannel = MethodChannel('vespertv/remote_keys');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      AutoStart.debugSupported = true;
      RemoteKeys.debugSupported = true;
      calls.clear();
      addon = {'installed': false, 'connected': false, 'version': 0};
      device = {'overlay': true, 'overlaySettings': true};
      messenger.setMockMethodCallHandler(autoStartChannel, (call) async {
        calls.add('auto_start.${call.method}');
        return switch (call.method) {
          'status' => device,
          'openOverlaySettings' => true,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(remoteChannel, (call) async {
        calls.add('remote_keys.${call.method}');
        return call.method == 'status' ? addon : null;
      });
    });

    tearDown(() {
      AutoStart.debugSupported = null;
      RemoteKeys.debugSupported = null;
      messenger.setMockMethodCallHandler(autoStartChannel, null);
      messenger.setMockMethodCallHandler(remoteChannel, null);
    });

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              categories =
                  SettingsCatalog(context, refresh: () {}).build().toList();
              return const SizedBox();
            }),
          ),
        ),
      ));
    }

    SettingsChoice? row() => categories
        .expand((c) => c.items)
        .whereType<SettingsChoice>()
        .where((i) => i.id == 'auto_start')
        .firstOrNull;

    testWidgets('on TV boxes only, off by default', (tester) async {
      await pump(tester);
      expect(row()?.selected, 'off');
      expect(row()?.options.map((o) => o.value), ['off', 'boot', 'wake']);
      prefs.isTelevision = false;
      await pump(tester);
      expect(row(), isNull);
    });

    testWidgets('a restart with Display over other apps allowed: done',
        (tester) async {
      await pump(tester);
      row()!.onPick('boot');
      await tester.pumpAndSettle();
      expect(prefs.autoStart, 'boot');
      expect(calls, contains('auto_start.changed'),
          reason: 'the add-on hears the new choice');
      expect(find.text('Done: Afterglow TV opens by itself when the box starts.'),
          findsOneWidget);
    });

    testWidgets('a restart without the permission: opens its Android page',
        (tester) async {
      device = {'overlay': false, 'overlaySettings': true};
      await pump(tester);
      row()!.onPick('boot');
      await tester.pumpAndSettle();
      expect(find.text('Allow Display over other apps'), findsOneWidget);
      await tester.tap(find.text('Open the setting'));
      await tester.pumpAndSettle();
      expect(calls, contains('auto_start.openOverlaySettings'));
    });

    testWidgets('waking up without the add-on says so; Later keeps the choice',
        (tester) async {
      await pump(tester);
      row()!.onPick('wake');
      await tester.pumpAndSettle();
      expect(find.text('Waking up needs the add-on'), findsOneWidget);
      expect(find.text('Install the add-on'), findsOneWidget);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('Waking up needs the add-on'), findsNothing);
      expect(prefs.autoStart, 'wake');
    });

    testWidgets('waking up with the first add-on asks to update it',
        (tester) async {
      addon = {'installed': true, 'connected': true, 'version': 1};
      await pump(tester);
      row()!.onPick('wake');
      await tester.pumpAndSettle();
      expect(find.text('Update the add-on'), findsWidgets);
    });

    testWidgets('waking up with the add-on on: done', (tester) async {
      addon = {'installed': true, 'connected': true, 'version': 3};
      await pump(tester);
      row()!.onPick('wake');
      await tester.pumpAndSettle();
      expect(
          find.text(
              'Done: Afterglow TV opens by itself when the box starts or wakes up.'),
          findsOneWidget);
    });
  });

  group('Send log lines', () {
    test('choice, add-on state and its decisions', () {
      final text = AutoStart.diagnosticsText(
        choice: 'wake',
        addon: (installed: true, enabled: true, connected: true, version: 3),
        device: (overlay: false, overlaySettings: true),
        notes: [
          '12-03 18:11:39 woke up: opened VesperTV (front com.spocky.projengmenu)'
        ],
      );
      expect(text, contains('== Open by itself'));
      expect(
          text,
          contains('AutoStart: choice=wake add-on: version 3, on, running; '
              'Display over other apps: not allowed'));
      expect(
          text,
          contains('AutoStart add-on: 12-03 18:11:39 woke up: opened VesperTV '
              '(front com.spocky.projengmenu)'));
    });

    test('an older add-on says it reports nothing', () {
      final text = AutoStart.diagnosticsText(
        choice: 'wake',
        addon: (installed: true, enabled: true, connected: true, version: 2),
        device: null,
        notes: const [],
      );
      expect(text, contains('add-on older than version 3'));
      expect(text, contains('Display over other apps: unknown'));
      expect(
          AutoStart.diagnosticsText(choice: 'off', addon: (
            installed: false,
            enabled: false,
            connected: false,
            version: 0
          ), device: (
            overlay: true,
            overlaySettings: true
          ), notes: const []),
          contains('add-on: not installed; Display over other apps: allowed'));
    });
  });
}
