// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// cillfog (1242, LOG-2VLXYL): he trimmed his Dispatcharr from 135k movies to
// 21k, and Search still found the old titles. An Xtream category replace
// only rewrites the categories the provider lists; rows of a category it
// stopped listing stayed for ever. A content update now prunes them, and
// Search keeps to the listed categories meanwhile.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);

  @override
  Future<String?> readCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

Channel _movie(String playlist, String id, String name, String group) =>
    Channel(
        id: '$playlist::xt_vod_$id',
        rawId: 'xt_vod_$id',
        playlistId: playlist,
        name: name,
        group: group,
        url: 'http://x/$id.mkv',
        onDemand: true);

XtreamSeries _show(String playlist, int id, String name, String category) =>
    XtreamSeries(
        seriesId: id, playlistId: playlist, name: name, categoryId: category);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory temp;
  late CatalogDatabase catalog;
  setUp(() async {
    HttpOverrides.global = null;
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper_prune_');
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
  });
  tearDown(() async {
    await catalog.close();
    await temp.delete(recursive: true);
  });

  Future<List<String>> names(String playlist, String category) async => [
        for (final c in await catalog.getVodCategory(playlist, category)) c.name
      ];

  group('pruneUnlistedCategories', () {
    setUp(() async {
      await catalog.upsertVodCategory(
          'p', 'Action', [_movie('p', '1', 'War (1983)', 'Action')],
          sig: 'a');
      await catalog.upsertVodCategory(
          'p',
          'Old',
          [
            _movie('p', '2', 'Warrior', 'Old'),
            _movie('p', '3', 'Warlord', 'Old'),
          ],
          sig: 'o');
      // Another playlist with a category of the same name.
      await catalog
          .upsertVodCategory('q', 'Old', [_movie('q', '9', 'Warrior', 'Old')]);
      await catalog.upsertSeriesCategory(
          'p', 'Gone shows', [_show('p', 1, 'WAR', 'Gone shows')]);
      await catalog.upsertSeriesCategory(
          'p', 'Drama', [_show('p', 2, 'Warrior Nun', 'Drama')]);
    });

    test('rows of unlisted categories go, listed ones and others stay',
        () async {
      final (movies, cats) = await catalog
          .pruneUnlistedCategories('vod_channels', 'p', {'Action', 'New'});
      expect((movies, cats), (2, 1));
      expect(await names('p', 'Action'), ['War (1983)']);
      expect(await names('p', 'Old'), isEmpty);
      expect(await names('q', 'Old'), ['Warrior']);
      expect([
        for (final c in await catalog.searchVod('war', ['p'])) c.name
      ], [
        'War (1983)'
      ]);
      // The series table is pruned separately.
      expect(
          await catalog.pruneUnlistedCategories('series_items', 'p', {'Drama'}),
          (1, 1));
      expect(await catalog.getSeriesCategory('p', 'Gone shows'), isEmpty);
      expect((await catalog.getSeriesCategory('p', 'Drama')).single.name,
          'Warrior Nun');
    });

    test('an empty list prunes nothing', () async {
      expect(await catalog.pruneUnlistedCategories('vod_channels', 'p', {}),
          (0, 0));
      expect(await names('p', 'Old'), hasLength(2));
    });

    test("a pruned category's saved sig goes: back later, it is written",
        () async {
      await catalog.pruneUnlistedCategories('vod_channels', 'p', {'Action'});
      // Same items and sig as before the prune: rewritten (not "unchanged").
      expect(
          await catalog.upsertVodCategory(
              'p',
              'Old',
              [
                _movie('p', '2', 'Warrior', 'Old'),
                _movie('p', '3', 'Warlord', 'Old'),
              ],
              sig: 'o'),
          isTrue);
      expect(await names('p', 'Old'), hasLength(2));
      // A listed category's sig is kept.
      expect(
          await catalog.upsertVodCategory(
              'p', 'Action', [_movie('p', '1', 'War (1983)', 'Action')],
              sig: 'a'),
          isFalse);
    });
  });

  group('a drop of more than half a big catalog', () {
    final start = DateTime(2026, 12, 8, 10);

    setUp(() async {
      await catalog.upsertVodCategory('p', 'Keep',
          [for (var i = 0; i < 200; i++) _movie('p', 'k$i', 'K $i', 'Keep')]);
      for (final category in ['Old A', 'Old B']) {
        await catalog.upsertVodCategory('p', category, [
          for (var i = 0; i < 600; i++)
            _movie('p', '$category$i', '$category $i', category)
        ]);
      }
    });

    Future<(int, int)> prune(Set<String> listed, Duration after) =>
        catalog.pruneUnlistedCategories('vod_channels', 'p', listed,
            now: start.add(after));

    test('waits for a later load to say so too', () async {
      expect(await prune({'Keep'}, Duration.zero), (0, 0));
      // The same update again at once is no second opinion.
      expect(await prune({'Keep'}, const Duration(minutes: 5)), (0, 0));
      expect(await prune({'Keep'}, const Duration(hours: 3)), (1200, 2));
      expect(await catalog.getVodCategory('p', 'Keep'), isNotEmpty);
    });

    test('a short answer followed by a whole one removes nothing', () async {
      expect(await prune({'Keep'}, Duration.zero), (0, 0));
      const whole = {'Keep', 'Old A', 'Old B'};
      expect(await prune(whole, const Duration(hours: 1)), (0, 0));
      // A second glitch, days later, starts over.
      expect(await prune({'Keep'}, const Duration(days: 3)), (0, 0));
      expect(await catalog.getVodCategory('p', 'Old A'), isNotEmpty);
    });

    test('only what both loads left out goes', () async {
      expect(await prune({'Keep'}, Duration.zero), (0, 0));
      // 'Old B' is back: 600 of 1400 is not more than half.
      expect(
          await prune({'Keep', 'Old B'}, const Duration(hours: 3)), (600, 1));
      expect(await catalog.getVodCategory('p', 'Old B'), isNotEmpty);
    });
  });

  group('a content update', () {
    late HttpServer server;
    var vodCategoriesStatus = 200;
    late _DirStorage storage;
    late PlaylistManager manager;

    setUp(() async {
      vodCategoriesStatus = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        final action = request.uri.queryParameters['action'] ?? '';
        Object? body;
        var status = 200;
        switch (action) {
          case '':
            body = {
              'user_info': {
                'auth': 1,
                'status': 'Active',
                'max_connections': '1',
              },
              'server_info': {'url': '127.0.0.1'},
            };
          case 'get_vod_categories':
            status = vodCategoriesStatus;
            body = [
              {'category_id': '1', 'category_name': 'Action'},
            ];
          case 'get_series_categories':
            body = [
              {'category_id': '2', 'category_name': 'Drama'},
            ];
          default:
            body = <Object>[];
        }
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body))
          ..close();
      });
      SharedPreferences.setMockInitialValues({});
      storage = _DirStorage(temp);
      await storage.init();
      manager = PlaylistManager(storage, catalog);
      // What an earlier, bigger catalog left behind.
      await catalog.upsertVodCategory(
          'p', 'Action', [_movie('p', '1', 'War (1983)', 'Action')]);
      await catalog
          .upsertVodCategory('p', 'Old', [_movie('p', '2', 'Warrior', 'Old')]);
      await catalog.upsertSeriesCategory(
          'p', 'Gone shows', [_show('p', 1, 'WAR', 'Gone shows')]);
      await catalog.upsertSeriesCategory(
          'p', 'Drama', [_show('p', 2, 'Warrior Nun', 'Drama')]);
    });
    tearDown(() async {
      manager.dispose();
      await server.close(force: true);
    });

    Future<void> add() async {
      await manager.addPlaylist(PlaylistProfile(
          id: 'p',
          name: 'Dispatcharr',
          mode: 'xtream',
          xtreamServer: 'http://127.0.0.1:${server.port}',
          xtreamUsername: 'u',
          xtreamPassword: 'p',
          sortOrder: 0,
          createdAt: DateTime(2026)));
      await manager.loadPlaylist('p');
    }

    test('removes the categories the provider no longer lists', () async {
      await add();
      expect(manager.error, isNull);
      expect(await names('p', 'Action'), ['War (1983)']);
      expect(await names('p', 'Old'), isEmpty);
      expect(await catalog.getSeriesCategory('p', 'Gone shows'), isEmpty);
      expect(await catalog.getSeriesCategory('p', 'Drama'), hasLength(1));
    });

    test('a failed category list removes nothing', () async {
      vodCategoriesStatus = 500;
      await add();
      expect(await names('p', 'Old'), ['Warrior']);
      expect(await names('p', 'Action'), ['War (1983)']);
    });

    test("Search keeps to the listed categories before a prune ran", () async {
      await add();
      // A leftover written after the update (or before one ran).
      await catalog
          .upsertVodCategory('p', 'Old', [_movie('p', '2', 'Warrior', 'Old')]);
      await catalog.upsertSeriesCategory(
          'p', 'Gone shows', [_show('p', 1, 'WAR', 'Gone shows')]);
      expect([
        for (final c in await manager.searchVisibleVod('war', ['p'])) c.name
      ], [
        'War (1983)'
      ]);
      expect([
        for (final s in await manager.searchVisibleSeries('war', ['p'])) s.name
      ], [
        'Warrior Nun'
      ]);
    });
  });
}
