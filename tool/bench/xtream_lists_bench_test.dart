// ignore_for_file: invalid_use_of_visible_for_testing_member
// Update Content against a real Xtream playlist, on this computer: the
// whole lists in one request each, then again with nothing new. Not part of
// the suite; runs only with
//   VESPER_BENCH_PREFS=<the app's shared_preferences.json>
//   VESPER_BENCH_PLAYLIST=<playlist name>
//   flutter test tool/bench/xtream_lists_bench_test.dart
// The account stays in that file: the account name and password are masked
// in everything printed. Writes to a throwaway database, never the app's.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final prefsPath = Platform.environment['VESPER_BENCH_PREFS'];
  final name = Platform.environment['VESPER_BENCH_PLAYLIST'];
  final skip = prefsPath == null || name == null
      ? 'set VESPER_BENCH_PREFS and VESPER_BENCH_PLAYLIST'
      : null;

  test('Update Content: one request per list, then nothing new', () async {
    final prefs = jsonDecode(File(prefsPath!).readAsStringSync()) as Map;
    final playlist =
        (jsonDecode(prefs['flutter.nox_playlists'] as String) as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((p) => p['name'] == name);
    final user = playlist['xtreamUsername'] as String;
    final password = playlist['xtreamPassword'] as String;
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => original(
        message?.replaceAll(password, '***').replaceAll(user, '***'),
        wrapWidth: wrapWidth);
    addTearDown(() => debugPrint = original);

    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('vesper-bench-');
    addTearDown(() => temp.delete(recursive: true));
    XtreamBulkList.debugDirectory = temp;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);

    final api = XtreamApiService(
        server:
            (playlist['xtreamServer'] as String).replaceAll(RegExp(r'/$'), ''),
        username: user,
        password: password,
        playlistId: 'bench');
    await api.authenticate();
    final session = PlaylistSession(
        profile: PlaylistProfile(
            id: 'bench',
            name: 'bench',
            mode: 'xtream',
            enabled: true,
            sortOrder: 0,
            createdAt: DateTime(2026)),
        storage: storage,
        catalogDb: catalog,
        favoriteIds: () => {},
        favoriteSeriesIds: () => {},
        isRestrictedViewer: () => false,
        onNotify: () {})
      ..xtreamApi = api
      ..vodCategories = await api.getVodCategories()
      ..seriesCategories = await api.getSeriesCategories();
    debugPrint('Bench: ${session.vodCategories.length} movie and '
        '${session.seriesCategories.length} show categories, account '
        'connections ${api.maxConnections}');

    for (final run in ['first update', 'again, nothing new']) {
      final watch = Stopwatch()..start();
      final ok = await session.refreshAllCategories();
      debugPrint('Bench: $run: ${ok ? 'done' : 'NOT done'} in '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s, '
          'max memory ${ProcessInfo.maxRss >> 20} MB');
    }
    final movies = await catalog.categoryCounts('vod_channels');
    final shows = await catalog.categoryCounts('series_items');
    debugPrint('Bench: saved ${movies.values.fold(0, (a, b) => a + b)} '
        'movies in ${movies.length} categories, '
        '${shows.values.fold(0, (a, b) => a + b)} shows in ${shows.length}');

    // A few categories asked the old way: the same rows?
    String movieRow(c) => [
          c.id,
          c.name,
          c.url,
          c.logoUrl,
          c.rating,
          c.addedAt,
          c.tmdbId,
          c.providerBackdropUrl
        ].join('|');
    String showRow(s) => [
          s.id,
          s.name,
          s.coverUrl,
          s.rating,
          s.addedAt,
          s.tmdbId,
          s.providerBackdropUrl
        ].join('|');
    var same = 0, compared = 0;
    for (final cat in session.vodCategories.take(4)) {
      final oneByOne = (await api.getVodStreams(cat.id, cat.name))
          .map(movieRow)
          .toList()
        ..sort();
      final saved = (await catalog.getVodCategory('bench', cat.name))
          .map(movieRow)
          .toList()
        ..sort();
      compared++;
      if (listEquals(oneByOne, saved)) same++;
    }
    for (final cat in session.seriesCategories.take(4)) {
      final oneByOne = (await api.getSeriesForCategory(cat.id))
          .map(showRow)
          .toList()
        ..sort();
      final saved = (await catalog.getSeriesCategory('bench', cat.name))
          .map(showRow)
          .toList()
        ..sort();
      compared++;
      if (listEquals(oneByOne, saved)) same++;
    }
    debugPrint('Bench: $same of $compared categories identical to asking '
        'them one by one');
    expect(same, compared);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 30)));
}
