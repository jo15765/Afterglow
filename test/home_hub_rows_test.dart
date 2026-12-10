import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Any Media Hub row on Home (owner, 2026-11-30, for Critical on Discord:
/// "put a media hub trakt row on the homescreen").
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

const _lists = ArchiveSource(
  manifestUrl: 'https://lists.example/x/manifest.json',
  name: 'My lists',
  addonId: 'lists',
  listOnly: true,
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'popular', name: 'Popular'),
    ArchiveCatalog(
        type: ArchiveType.movie, id: 'watchlist', name: 'My watchlist'),
    ArchiveCatalog(type: ArchiveType.series, id: 'shows', name: 'Top shows'),
  ],
);

ArchiveService _hub(StorageService storage) =>
    ArchiveService(storage, cache: _Cache(),
        api: ArchiveApiService(client: MockClient((r) async {
      final path = r.url.path;
      final metas = path.contains('watchlist')
          ? [
              {'id': 'tt10', 'type': 'movie', 'name': 'Saved film'}
            ]
          : path.contains('shows')
              ? [
                  {'id': 'tt20', 'type': 'series', 'name': 'Top show'}
                ]
              : [
                  {'id': 'tt1', 'type': 'movie', 'name': 'Popular film'}
                ];
      return http.Response.bytes(
          utf8.encode(jsonEncode({'metas': metas})), 200);
    })));

Future<(StorageService, ArchiveService)> _setUp() async {
  SharedPreferences.setMockInitialValues({});
  final storage = ZapStorage();
  await storage.init();
  await storage.setArchiveSourcesJson(jsonEncode([_lists.toJson()]));
  final hub = _hub(storage);
  await hub.refresh(force: true);
  return (storage, hub);
}

String _keyOf(ArchiveService hub, String name) => [
      for (final t in ArchiveType.values) ...hub.rows(t, includeHidden: true)
    ].firstWhere((r) => r.title == name).key;

void main() {
  test('chosen rows come back in the order they were added, per profile',
      () async {
    final (storage, hub) = await _setUp();
    expect(hub.homeRows(), isEmpty);
    await hub.setRowOnHome(_keyOf(hub, 'Top shows'), true);
    await hub.setRowOnHome(_keyOf(hub, 'My watchlist'), true);
    expect(hub.homeRows().map((r) => r.title), ['Top shows', 'My watchlist']);
    expect(hub.rowOnHome(_keyOf(hub, 'Popular')), isFalse);
    // Hidden in the Media Hub: still on Home (that's where it was asked for).
    await hub.setRowFlag(_keyOf(hub, 'Top shows'), 'hidden', true);
    expect(hub.homeRows().map((r) => r.title), ['Top shows', 'My watchlist']);
    await hub.setRowOnHome(_keyOf(hub, 'Top shows'), false);
    expect(hub.homeRows().map((r) => r.title), ['My watchlist']);
    // Another profile has its own choice.
    await storage.setActiveViewerId('kid');
    expect(hub.homeRowKeys, isEmpty);
    hub.dispose();
  });

  testWidgets('a chosen row shows on Home; taken off, it goes', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final (storage, hub) = await _setUp();
    await storage.setHomeRows([
      HomeRowKind.hubRows.id,
      HomeRowKind.recentChannels.id,
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.hubRows && kind != HomeRowKind.recentChannels)
          '-${kind.id}',
    ]);
    await hub.setRowOnHome(_keyOf(hub, 'My watchlist'), true);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    await playback.recordWatched(playlist.live);

    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider<ArchiveService>.value(value: hub),
    ], child: const MaterialApp(home: HomeScreen())));
    await tester.pumpAndSettle();

    expect(find.text('My watchlist'), findsWidgets,
        reason: 'the row is named like in the Media Hub');
    expect(find.text('Saved film'), findsWidgets);
    expect(find.text('Popular film'), findsNothing,
        reason: 'only the chosen row');

    // Taken off (the Media Hub's row menu, Customize rows, or Home's own
    // Remove from Home): Home follows at once.
    await hub.setRowOnHome(_keyOf(hub, 'My watchlist'), false);
    await tester.pumpAndSettle();
    expect(find.text('Saved film'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    hub.dispose();
  });
}
