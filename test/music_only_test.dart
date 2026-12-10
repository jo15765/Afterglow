import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/startup_routes.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'warm_exit_helper.dart';

/// V-Musik settings > App > Music only (owner, 2026-12-09): VesperTV opens as
/// V-Musik alone, Back at V-Musik's tabs leaves the app, and VesperTV's own
/// Settings keep only what still applies.
void main() {
  late StorageService storage;
  late AppPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    storage = StorageService();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    prefs = AppPreferences(storage);
    await prefs.init();
  });

  tearDown(() {
    AppPreferences.musicOnly = false;
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
  });

  test('the choice is saved on the device; this run follows the launch',
      () async {
    expect(prefs.musicOnlyChosen, isFalse);
    await prefs.setMusicOnly(true);
    expect(storage.getMusicOnly(), isTrue);
    // Only main.dart's launch sets the run's value (a change restarts).
    expect(AppPreferences.musicOnly, isFalse);
    expect(prefs.effectiveStartSection, 'tv');

    AppPreferences.musicOnly = true;
    await storage.setStartSection('sports');
    expect(prefs.effectiveStartSection, 'music');
  });

  testWidgets('Music only owns the root: no start page over it',
      (tester) async {
    AppPreferences.musicOnly = true;
    await storage.setStartSection('hub');
    await storage.setStartSectionPending(true);
    final startup = StartupRoutes();
    addTearDown(startup.dispose);
    Widget root(BuildContext _) => const Scaffold(body: Text('V-Musik home'));
    await tester.pumpWidget(MaterialApp(
      routes: {'/': root},
      onGenerateInitialRoutes: (_) => startup.generate(
        preferences: prefs,
        storage: storage,
        rootBuilder: root,
        destinations: {
          'hub': (_) => const Scaffold(body: Text('Media Hub')),
          'music': (_) => const Scaffold(body: Text('Music page')),
        },
      ),
    ));
    expect(find.text('V-Musik home').hitTestable(), findsOneWidget);
    expect(find.text('Media Hub'), findsNothing);
    expect(find.text('Music page'), findsNothing);
    expect(
        tester.state<NavigatorState>(find.byType(Navigator)).canPop(), isFalse);
    expect(storage.getStartSectionPending(), isFalse);
  });

  test("VesperTV's Settings keep only the rows that still apply", () {
    SettingsItem row(String id) => SettingsToggle(
        id: id, icon: Icons.circle, title: id, value: false, onChanged: (_) {});
    SettingsCategory category(String id, List<SettingsSection> sections) =>
        SettingsCategory(
            id: id,
            icon: Icons.circle,
            title: id,
            description: id,
            sections: sections);
    final kept = SettingsCatalog.musicOnly([
      category('sources', [
        SettingsSection([row('playlists'), row('epg')])
      ]),
      category('appearance', [
        SettingsSection([row('palette')], title: 'Look'),
        SettingsSection([row('language'), row('clock_24h'), row('wallpaper')],
            title: 'Language and clock'),
      ]),
      category('profiles', [
        SettingsSection([row('profiles'), row('launch_with_profiles')]),
        SettingsSection([row('start_section'), row('fast_startup')],
            title: 'Startup'),
      ]),
      category('vesper', [
        SettingsSection([row('vesper_talk')])
      ]),
      category('devices', [
        SettingsSection([row('sync'), row('updates')]),
        SettingsSection([row('remote_buttons')], title: 'Remote'),
      ]),
      category('help', [
        SettingsSection([
          row('remote_tips'),
          row('send_log'),
          SettingsCustom(id: 'footer', builder: (_) => const SizedBox()),
        ])
      ]),
      category('advanced', [
        SettingsSection([row('native_surface')])
      ]),
    ]);
    Map<String, List<List<String>>> shape() => {
          for (final c in kept)
            c.id: [
              for (final s in c.sections) [for (final i in s.items) i.id]
            ],
        };
    expect(shape(), {
      'appearance': [
        ['language', 'clock_24h'],
      ],
      'profiles': [
        ['profiles', 'launch_with_profiles'],
      ],
      'vesper': [
        ['vesper_talk'],
      ],
      'devices': [
        ['sync', 'updates'],
      ],
      'help': [
        ['send_log', 'footer'],
      ],
    });
  });

  Future<void> pumpRoot(WidgetTester tester, {required bool tv}) async {
    tester.view.physicalSize = tv ? const Size(960, 540) : const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    prefs.isTelevision = tv;
    AppPreferences.musicOnly = true;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: const MaterialApp(
          home: MusicScreen(initialTab: MusicTab.library, home: true)),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('TV: Back from the page = the tabs, Back again leaves the app',
      (tester) async {
    final exits = recordWarmExits();
    await pumpRoot(tester, tv: true);
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(focused(), 'top-pill-music-library');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(), isNot(startsWith('top-pill')));

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(focused(), startsWith('top-pill'));
    expect(exits, isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(exits, ['warm']);
    expect(find.byType(MusicScreen), findsOneWidget, reason: 'never popped');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: Back leaves the app at once', (tester) async {
    final exits = recordWarmExits();
    await pumpRoot(tester, tv: false);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(exits, ['warm']);
    expect(find.byType(MusicScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
