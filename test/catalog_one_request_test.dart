import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_category.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Update Content, owner 2026-11-27: "Build both, if the one request doesn't
/// work on a provider then it falls back to its usual update". (1) A big
/// pass asks for each whole list once; anything wrong = one request per
/// category. (2) A category that came back the same isn't rewritten.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late HttpServer server;
  late StorageService storage;
  late CatalogDatabase catalog;
  final requests = <String>[];

  // 12 movie categories x 3 movies, 11 show categories x 2 shows.
  var movieName = (int category, int i) => 'Movie $category-$i';
  var listStatus = 200;
  Set<String> leftOutOfList = {};

  List<Map<String, Object>> movies(int category) => [
        for (var i = 0; i < 3; i++)
          {
            'stream_id': category * 100 + i,
            'name': movieName(category, i),
            'category_id': '$category',
            'category_ids': [category],
            'container_extension': 'mkv',
            'added': '1700000000',
          }
      ];
  List<Map<String, Object>> shows(int category) => [
        for (var i = 0; i < 2; i++)
          {
            'series_id': category * 100 + i,
            'name': 'Show $category-$i',
            'category_id': '$category',
            'last_modified': '1700000000',
          }
      ];
  const movieCats = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
  const showCats = [21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31];

  setUp(() async {
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper-onereq-');
    XtreamBulkList.debugDirectory = temp;
    requests.clear();
    movieName = (c, i) => 'Movie $c-$i';
    listStatus = 200;
    leftOutOfList = {};
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final q = request.uri.queryParameters;
      final action = q['action'] ?? '';
      final category = q['category_id'];
      requests.add(category == null ? action : '$action $category');
      Object body = const [];
      var status = 200;
      if (action == 'get_vod_streams') {
        if (category == null) {
          status = listStatus;
          body = [
            for (final c in movieCats)
              if (!leftOutOfList.contains('$c')) ...movies(c)
          ];
        } else {
          body = movies(int.parse(category));
        }
      } else if (action == 'get_series') {
        body = category == null
            ? [for (final c in showCats) ...shows(c)]
            : shows(int.parse(category));
      }
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body))
        ..close();
    });
  });

  tearDown(() async {
    XtreamBulkList.debugDirectory = null;
    await server.close(force: true);
    await catalog.close();
    await temp.delete(recursive: true);
  });

  final favorites = <String>{};

  PlaylistSession session() {
    final s = PlaylistSession(
        profile: PlaylistProfile(
            id: 'p',
            name: 'p',
            mode: 'xtream',
            enabled: true,
            sortOrder: 0,
            createdAt: DateTime(2026)),
        storage: storage,
        catalogDb: catalog,
        favoriteIds: () => favorites,
        favoriteSeriesIds: () => {},
        isRestrictedViewer: () => false,
        onNotify: () {});
    s.xtreamApi = XtreamApiService(
        server: 'http://127.0.0.1:${server.port}',
        username: 'u',
        password: 'p',
        playlistId: 'p');
    s.vodCategories = [
      for (final c in movieCats) XtreamCategory(id: '$c', name: 'Movies $c')
    ];
    s.seriesCategories = [
      for (final c in showCats) XtreamCategory(id: '$c', name: 'Shows $c')
    ];
    return s;
  }

  Future<List<String>> moviesIn(int category) async =>
      (await catalog.getVodCategory('p', 'Movies $category'))
          .map((c) => c.name)
          .toList()
        ..sort();

  int perCategoryRequests() => requests.where((r) => r.contains(' ')).length;

  test('one request per list instead of one per category', () async {
    favorites.clear();
    expect(await session().refreshAllCategories(), isTrue);
    expect(requests, ['get_vod_streams', 'get_series']);
    expect(await moviesIn(5), ['Movie 5-0', 'Movie 5-1', 'Movie 5-2']);
    expect((await catalog.getVodCategory('p', 'Movies 5')).first.url,
        endsWith('/movie/u/p/500.mkv'),
        reason: 'the same links a per-category answer gives');
    expect(await catalog.getSeriesCategoryCount('p', 'Shows 30'), 2);
    expect(storage.getLastFullSyncAt('p'), isNotNull);
  });

  test(
      'a list the server refuses: one request per category, then not '
      'asked again for a week', () async {
    favorites.clear();
    listStatus = 500;
    expect(await session().refreshAllCategories(), isTrue);
    expect(requests.first, 'get_vod_streams');
    expect(perCategoryRequests(), movieCats.length + showCats.length,
        reason: 'shows too: the server already failed once');
    expect(await moviesIn(7), ['Movie 7-0', 'Movie 7-1', 'Movie 7-2']);
    expect(storage.getXtreamListFailedAt('p'), isNotNull);

    requests.clear();
    listStatus = 200;
    expect(await session().refreshAllCategories(), isTrue);
    expect(requests.where((r) => !r.contains(' ')), isEmpty,
        reason: 'no list asked for within the week');
  });

  test('no folder for the list file (an error of ours): still updated, '
      'per category, and lists stay on', () async {
    favorites.clear();
    XtreamBulkList.debugDirectory = null; // no path_provider in tests
    expect(await session().refreshAllCategories(), isTrue);
    expect(perCategoryRequests(), movieCats.length + showCats.length);
    expect(storage.getXtreamListFailedAt('p'), isNull);
  });

  test('a category the list leaves out is asked on its own', () async {
    favorites.clear();
    leftOutOfList = {'4'};
    expect(await session().refreshAllCategories(), isTrue);
    expect(requests.where((r) => r.contains(' ')), ['get_vod_streams 4']);
    expect(await moviesIn(4), ['Movie 4-0', 'Movie 4-1', 'Movie 4-2']);
  });

  test('an update that brings nothing new rewrites nothing', () async {
    favorites.clear();
    await session().refreshAllCategories();
    final written = catalog.writeGeneration;

    await session().refreshAllCategories();
    expect(catalog.writeGeneration, written, reason: 'all the same');

    // One movie renamed: only its category is written again.
    movieName = (c, i) => c == 3 && i == 1 ? 'Renamed' : 'Movie $c-$i';
    await session().refreshAllCategories();
    expect(catalog.writeGeneration, written + 1);
    expect(await moviesIn(3), ['Movie 3-0', 'Movie 3-2', 'Renamed']);

    // A favourite in a category: its rows carry it, so it's written.
    favorites.add('p::xt_vod_801');
    await session().refreshAllCategories();
    expect(catalog.writeGeneration, written + 2);
  });

  test('the same goes for one request per category', () async {
    favorites.clear();
    await storage.setXtreamListFailedAt('p', DateTime.now());
    await session().refreshAllCategories();
    final written = catalog.writeGeneration;
    await session().refreshAllCategories();
    expect(catalog.writeGeneration, written);
    expect(requests.where((r) => !r.contains(' ')), isEmpty);
  });

  test('rows deleted behind its back are written again', () async {
    favorites.clear();
    await session().refreshAllCategories();
    // Its own connection: closing it leaves the catalog's open.
    final db =
        await openDatabase('${temp.path}/catalog.db', singleInstance: false);
    await db.delete('vod_channels',
        where: 'category_name = ?', whereArgs: ['Movies 2']);
    await db.close();
    await session().refreshAllCategories();
    expect(await moviesIn(2), ['Movie 2-0', 'Movie 2-1', 'Movie 2-2']);
  });
}
