import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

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

const _source = ArchiveSource(
    manifestUrl: 'https://source.example/manifest.json',
    name: 'Source',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

void main() {
  testWidgets(
      'Continue Watching: playlists and Media Hub in two rows; watch list Done',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = ZapStorage();
    await storage.init();

    await storage.setHomeRows([
      'continue',
      'watchlist',
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.continueWatching &&
            kind != HomeRowKind.watchList &&
            kind != HomeRowKind.hubContinue)
          '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;

    prefs.setHomeContinueApart(true);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    final archive = ArchiveService(storage, cache: _Cache());

    final heat = Channel(
        id: 'p::xt_vod_5',
        rawId: 'xt_vod_5',
        playlistId: 'p',
        name: 'Heat',
        group: 'Movies',
        url: 'https://example.com/movie/5.mkv');
    await playback.recordWatched(heat);
    await storage.setLastPosition(heat.id, 60000);
    await archive.recordWatched(_source,
        const ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'Dune'));

    Channel movie(int id, String name) => Channel(
        id: 'p::xt_vod_$id',
        rawId: 'xt_vod_$id',
        playlistId: 'p',
        name: name,
        group: 'Movies',
        url: 'https://example.com/movie/$id.mkv');
    final list = WatchList.instance;
    await list.add(storage, WatchListItem(channel: movie(7, 'Ronin')));
    await list.add(storage, WatchListItem(channel: movie(8, 'Thief')));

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

    final cards = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HomeCard',
        description: 'Home card');
    Finder card(String text) =>
        find.descendant(of: cards, matching: find.text(text));
    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    double cardTop(String text) => tester.getTopLeft(card(text)).dy;
    double cardLeft(String text) => tester.getTopLeft(card(text)).dx;
    expect(find.text('Continue Watching'), findsOneWidget);
    expect(find.text('Continue Watching · Media Hub'), findsOneWidget);
    expect(card('Heat'), findsOneWidget);
    expect(card('Dune'), findsOneWidget);

    expect(cardTop('Heat'), lessThan(top('Continue Watching · Media Hub')));
    expect(top('Continue Watching · Media Hub'), lessThan(cardTop('Dune')));
    expect(cardTop('Dune'), lessThan(top('Watch list')));

    await tester.longPress(card('Dune'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from history'), findsOneWidget);
    await tester.tap(find.text('Hide this row'));
    await tester.pumpAndSettle();
    expect(find.text('Continue Watching · Media Hub'), findsNothing);
    expect(card('Dune'), findsNothing);
    expect(find.text('Continue Watching'), findsOneWidget);
    expect(card('Heat'), findsOneWidget);
    expect(HomeRows.load(storage).hidden, contains(HomeRowKind.hubContinue));
    expect(HomeRows.load(storage).hidden,
        isNot(contains(HomeRowKind.continueWatching)));

    expect(cardTop('Thief'), closeTo(cardTop('Ronin'), 1));
    expect(cardLeft('Thief'), lessThan(cardLeft('Ronin')));
    expect(find.byIcon(Icons.check_circle), findsNothing);
    await tester.longPress(card('Thief'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from watch list'), findsOneWidget);
    await tester.tap(find.text('Mark as done'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(cardLeft('Thief'), greaterThan(cardLeft('Ronin')));
    expect(list.load(storage).map((i) => (i.title, i.isDone)),
        [('Ronin', false), ('Thief', true)]);

    await tester.longPress(card('Thief'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as not done'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(list.load(storage).every((i) => !i.isDone), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
  });

  testWidgets(
      'One Continue Watching row by default; a finished episode keeps its show',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = ZapStorage();
    await storage.init();
    await storage.setHomeRows([
      'continue',
      'hub_continue',
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.continueWatching &&
            kind != HomeRowKind.hubContinue)
          '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    expect(prefs.homeContinueApart, isFalse);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    final archive = ArchiveService(storage, cache: _Cache());

    Channel vod(int id, String name) => Channel(
        id: 'p::xt_vod_$id',
        rawId: 'xt_vod_$id',
        playlistId: 'p',
        name: name,
        group: 'Movies',
        url: 'https://example.com/movie/$id.mkv');
    Channel episode(int show, String showName, int id, String name) => Channel(
        id: 'p::xt_ep_$id',
        rawId: 'xt_ep_$id',
        playlistId: 'p',
        name: name,
        group: showName,
        url: 'https://example.com/series/$id.mkv',
        seriesId: show,
        seriesName: showName);

    final heat = vod(5, 'Heat');
    final ronin = vod(6, 'Ronin');
    await playback.recordWatched(ronin);
    await storage.setLastPosition(ronin.id, 95000);
    await storage.setLastDuration(ronin.id, 100000);
    await playback.recordWatched(heat);
    await storage.setLastPosition(heat.id, 60000);
    await storage.setLastDuration(heat.id, 100000);
    await archive.recordWatched(_source,
        const ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'Dune'));

    final e3 = episode(10, 'Lost', 103, 'S1E3 — Tabula Rasa');
    final e4 = episode(10, 'Lost', 104, 'S1E4 — Walkabout');

    final f9 = episode(11, 'Fringe', 209, 'S5E13 — An Enemy of Fate');
    await playback.recordWatched(f9);
    await storage.setLastPosition(f9.id, 98000);
    await storage.setLastDuration(f9.id, 100000);
    await playback.recordWatched(e3);
    await storage.setLastPosition(e3.id, 98000);
    await storage.setLastDuration(e3.id, 100000);
    playback.setUpNextQueue([e3, e4]);
    expect(storage.isFullyWatched(e3.id), isTrue);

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

    final cards = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HomeCard',
        description: 'Home card');
    Finder card(String text) =>
        find.descendant(of: cards, matching: find.text(text));
    double cardTop(String text) => tester.getTopLeft(card(text)).dy;
    double cardLeft(String text) => tester.getTopLeft(card(text)).dx;

    expect(find.text('Continue Watching'), findsOneWidget);
    expect(find.text('Continue Watching · Media Hub'), findsNothing);
    expect(card('Lost'), findsOneWidget);
    expect(card('Heat'), findsOneWidget);
    expect(card('Dune'), findsOneWidget);
    expect(cardTop('Heat'), closeTo(cardTop('Dune'), 1));
    expect(cardTop('Lost'), closeTo(cardTop('Heat'), 1));

    expect(cardLeft('Lost'), lessThan(cardLeft('Heat')));
    expect(cardLeft('Heat'), lessThan(cardLeft('Dune')));

    expect(card('Ronin'), findsNothing);
    expect(card('Fringe'), findsWidgets);

    expect(find.text('Next: S1 E4'), findsWidgets);

    prefs.setHomeContinueApart(true);
    await tester.pumpAndSettle();
    expect(find.text('Continue Watching · Media Hub'), findsOneWidget);
    expect(cardTop('Dune'), greaterThan(cardTop('Heat') + 1));

    playback.setUpNextQueue([episode(10, 'Lost', 102, 'S1E2 — Pilot 2'), e3]);
    prefs.setHomeContinueApart(false);
    await tester.pumpAndSettle();
    expect(find.text('Continue Watching · Media Hub'), findsNothing);
    expect(card('Lost'), findsNothing);
    expect(card('Heat'), findsOneWidget);

    await tester.longPress(card('Heat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide this row'));
    await tester.pumpAndSettle();
    expect(card('Heat'), findsNothing);
    expect(card('Dune'), findsNothing);
    expect(HomeRows.load(storage).hidden,
        containsAll([HomeRowKind.continueWatching, HomeRowKind.hubContinue]));

    await tester.pumpWidget(const SizedBox.shrink());
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
  });
}
