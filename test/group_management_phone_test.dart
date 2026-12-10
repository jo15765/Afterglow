import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/group_management_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/phone_groups_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner, 2026-11-29: "a QR code when a playlist is being added / inside
/// the group management for a user to ... sort with your phone before even
/// saving the playlist".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pump(WidgetTester tester,
      {required bool tv, bool openPhone = false}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    SharedPreferences.setMockInitialValues({});
    late PlaylistManager manager;
    late StorageService storage;
    await tester.runAsync(() async {
      final temp = await Directory.systemTemp.createTemp('vesper_gm_phone_');
      addTearDown(() => temp.delete(recursive: true));
      storage = StorageService();
      await storage.init();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final catalog = CatalogDatabase(databasePath: '${temp.path}/c.db');
      addTearDown(catalog.close);
      manager = PlaylistManager(storage, catalog);
      final file = File('${temp.path}/p.m3u');
      await file.writeAsString([
        '#EXTM3U',
        '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN',
        'http://x/1.ts',
        '#EXTINF:-1 group-title="Action",Heat (1995)',
        'http://x/movie/u/p/10.mkv',
        '',
      ].join('\n'));
      await manager.addPlaylist(PlaylistProfile(
          id: 'p',
          name: 'Home',
          mode: 'm3u',
          m3uUrl: Uri.file(file.path).toString(),
          sortOrder: 0,
          createdAt: DateTime(2026)));
      await manager.loadPlaylist('p');
    });
    final prefs = AppPreferences(storage);
    await tester.runAsync(prefs.init);
    prefs.isTelevision = tv;
    final playback = PlaybackService(storage, manager);
    addTearDown(playback.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider.value(value: manager),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider(create: (_) => EpgService(storage)),
      ],
      child: MaterialApp(
          home: GroupManagementScreen(
              playlistId: 'p', deferLoading: openPhone, openPhone: openPhone)),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('TV: Use your phone opens the QR code; Close goes back',
      (tester) async {
    await pump(tester, tv: true);
    expect(find.text('Use your phone'), findsOneWidget);
    await tester.tap(find.text('Use your phone'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PhoneGroupsDialog), findsOneWidget);
    expect(find.text('Sort the groups on your phone'), findsWidgets);
    // Opened from the TV tab: the phone lands on the live groups.
    expect(
        tester.widget<PhoneGroupsDialog>(find.byType(PhoneGroupsDialog)).kind,
        'tv');
    expect(
        tester.widget<PhoneGroupsDialog>(find.byType(PhoneGroupsDialog)).adding,
        isFalse);
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PhoneGroupsDialog), findsNothing);
    expect(find.text('Group Management'), findsOneWidget);
  });

  testWidgets("Add Playlist's Choose on your phone opens with the QR code",
      (tester) async {
    await pump(tester, tv: true, openPhone: true);
    await tester.pump(const Duration(milliseconds: 300));
    final dialog =
        tester.widget<PhoneGroupsDialog>(find.byType(PhoneGroupsDialog));
    expect(dialog.adding, isTrue);
    expect(dialog.playlistId, 'p');
    // Close keeps the page (and the phone connected) for Confirm.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PhoneGroupsDialog), findsNothing);
    expect(find.text('Group Management'), findsOneWidget);
  });

  testWidgets('a phone has no Use your phone button', (tester) async {
    await pump(tester, tv: false);
    expect(find.text('Use your phone'), findsNothing);
  });
}
