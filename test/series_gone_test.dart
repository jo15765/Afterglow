// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// cillfog (LOG-D536X5, 1240): "4K: War (1983)", a movie his provider also
// lists under TV Shows; get_series_info answers 404. The show leaves the
// TV Shows rows / Expand catalog / Search for the run and its page says
// why instead of "Failed to load episodes".

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/gone_series.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

import 'wide_guide_back_test.dart' show GuidePlaylist;

XtreamSeries _show(int id, String name) =>
    XtreamSeries(seriesId: id, playlistId: 'p', name: name, categoryId: 'TV');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  tearDown(GoneSeries.debugReset);

  test('GoneSeries.without keeps the same list when nothing is gone', () {
    final shows = [_show(1, 'WAR'), _show(2, '4K: War (1983)')];
    expect(identical(GoneSeries.without(shows, (s) => s.id), shows), isTrue);
    expect(GoneSeries.add(shows[1].id), isTrue);
    expect(GoneSeries.add(shows[1].id), isFalse);
    expect([for (final s in GoneSeries.without(shows, (s) => s.id)) s.name],
        ['WAR']);
  });

  test('a hidden show comes back: it loads again, or its playlist updates', () {
    GoneSeries.add(_show(1, 'WAR').id);
    GoneSeries.add('p2::series_1');
    expect(GoneSeries.remove(_show(1, 'WAR').id), isTrue);
    expect(GoneSeries.remove(_show(1, 'WAR').id), isFalse);
    GoneSeries.add(_show(1, 'WAR').id);
    GoneSeries.forget('p');
    expect(GoneSeries.has(_show(1, 'WAR').id), isFalse);
    expect(GoneSeries.has('p2::series_1'), isTrue, reason: 'another playlist');
  });

  for (final (gone, text) in [
    (
      true,
      'Your provider has no episodes for this show. If it is also in '
          'Movies, play it from there.'
    ),
    (false, 'Failed to load episodes.'),
  ]) {
    testWidgets('show page message (gone: $gone)', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
      SharedPreferences.setMockInitialValues({});
      await L10n.apply('en');
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      final playlist = GuidePlaylist(storage);
      final playback = PlaybackService(storage, playlist);
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider.value(value: playback),
          ],
          child: MaterialApp(
              home: SeriesDetailScreen(
            series: _show(2, '4K: War (1983)'),
            showFavorite: false,
            loadEpisodes: () async => throw gone
                ? const SeriesGoneError('HTTP 404')
                : Exception('HTTP 500'),
          ))));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      playback.dispose();
      playlist.dispose();
      prefs.dispose();
      await tester.pump();
    });
  }

  test('a 404 from get_series_info is a typed error; rows drop gone shows',
      () async {
    HttpOverrides.global = null;
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('vesper-gone-');
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => request.response
      ..statusCode = 404
      ..close());
    final s = PlaylistSession(
        profile: PlaylistProfile(
            id: 'p',
            name: 'p',
            mode: 'xtream',
            sortOrder: 0,
            createdAt: DateTime(2026)),
        storage: storage,
        catalogDb: catalog,
        favoriteIds: () => {},
        favoriteSeriesIds: () => {},
        isRestrictedViewer: () => false,
        onNotify: () {});
    s.xtreamApi = XtreamApiService(
        server: 'http://127.0.0.1:${server.port}',
        username: 'u',
        password: 'p',
        playlistId: 'p');
    final war = _show(2, '4K: War (1983)');
    s.seriesByCategoryName['TV'] = [_show(1, 'WAR'), war];

    Object? error;
    try {
      await s.loadSeriesEpisodes(war);
    } catch (e) {
      error = e;
    }
    expect(error, isA<XtreamHttpError>());
    expect((error as XtreamHttpError).statusCode, 404);
    // Reads like the plain Exception it replaced.
    expect(error.toString(), startsWith('Exception: '));
    expect(error.toString(), contains('get_series_info'));

    GoneSeries.add(war.id);
    expect([for (final x in s.visibleSeries('TV')) x.name], ['WAR']);
    expect([for (final x in s.visibleSeries(null)) x.name], ['WAR']);

    await server.close(force: true);
    await catalog.close();
    await temp.delete(recursive: true);
  });
}
