import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_editor_server.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/favorite_live_sort.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The playlist editor's Favourites tab (Thefibertek, Discord 2026-12-05:
/// "edit my channels list and order in the FAVORITE group"), against real
/// playlists and a real server: the list is the TV's Favourites, a saved
/// order is what the TV shows, a channel listed only through its starred
/// group is never "removed" by giving it a star, and the TV tab redraws.
class _RealHttp extends HttpOverrides {}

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
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  late PlaylistManager manager;
  late PlaybackService playback;
  late PlaylistEditorServer server;
  late HttpClient client;
  late Uri base;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_editor_fav_');
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    for (final (id, name, rows) in [
      (
        'p',
        'Home',
        [
          '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN',
          'http://x/1.ts',
          '#EXTINF:-1 tvg-id="cp24" group-title="NEWS",CP24',
          'http://x/2.ts',
          '#EXTINF:-1 tvg-id="rds" group-title="SPORTS",RDS',
          'http://x/3.ts',
          '#EXTINF:-1 tvg-id="tsn" group-title="SPORTS",TSN',
          'http://x/4.ts',
        ],
      ),
      (
        'q',
        'Other',
        [
          '#EXTINF:-1 tvg-id="bbc" group-title="UK",BBC One',
          'http://y/1.ts',
          '#EXTINF:-1 tvg-id="itv" group-title="UK",ITV',
          'http://y/2.ts',
          '#EXTINF:-1 tvg-id="espn" group-title="SPORTS",ESPN',
          'http://y/3.ts',
          '#EXTINF:-1 tvg-id="sky" group-title="SPORTS",Sky Sports',
          'http://y/4.ts',
          '#EXTINF:-1 tvg-id="cnni" group-title="NEWS",CNN International',
          'http://y/5.ts',
          // A movie: the same favourite ids hold movies.
          '#EXTINF:-1 group-title="Action",Heat (1995)',
          'http://y/movie/u/p/10.mkv',
        ],
      ),
    ]) {
      final file = File('${temp.path}/$id.m3u');
      await file.writeAsString(['#EXTM3U', ...rows, ''].join('\n'));
      await manager.addPlaylist(
        PlaylistProfile(
          id: id,
          name: name,
          mode: 'm3u',
          m3uUrl: Uri.file(file.path).toString(),
          sortOrder: id == 'p' ? 0 : 1,
          createdAt: DateTime(2026),
        ),
      );
      await manager.loadPlaylist(id);
    }
    playback = PlaybackService(storage, manager);
    server = PlaylistEditorServer(manager, playback, storage);
    await server.start();
    base = Uri.parse(server.address!);
    client = HttpOverrides.runWithHttpOverrides(
      () => HttpClient(),
      _RealHttp(),
    );
  });

  tearDown(() async {
    client.close(force: true);
    await server.stop();
    server.dispose();
    playback.dispose();
    manager.dispose();
  });

  /// As the page sends it: the code and the viewer the page opened with.
  Future<({int status, Map data})> request(String path,
      {Object? body, String? viewer}) async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      base.resolve(path),
    );
    req.headers.set('x-editor-code', server.code);
    req.headers.set('x-editor-viewer', viewer ?? storage.getActiveViewerId());
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final data = await utf8.decoder.bind(res).join();
    return (
      status: res.statusCode,
      data: data.isEmpty ? {} : jsonDecode(data) as Map,
    );
  }

  Channel ch(String name) =>
      manager.visibleChannels(category: 'tv').firstWhere((c) => c.name == name);
  List<String> tv() => [
        for (final c in manager.orderedFavoriteLiveChannels(
            mixPlaylists: storage.getMixFavoritePlaylists()))
          c.name,
      ];
  List<Map> items(Map data) => (data['items'] as List).cast<Map>();
  List<String> listed(Map data) => [for (final i in items(data)) i['n']];
  Map row(Map data, String name) =>
      items(data).firstWhere((i) => i['n'] == name);

  test('lists the TV Favourites in its order: starred and starred-group rows',
      () async {
    await manager.toggleFavorite(ch('ITV'));
    await manager.toggleFavorite(ch('CNN'));
    await manager.setGroupFavorited('q', 'SPORTS', true);
    final r = await request('/api/favorites');
    expect(r.status, 200);
    expect(listed(r.data), tv());
    // Mix off: per playlist, its starred channels, then its starred groups'.
    expect(listed(r.data), ['CNN', 'ITV', 'ESPN', 'Sky Sports']);
    expect(row(r.data, 'CNN'), {
      'id': ch('CNN').id,
      'n': 'CNN',
      'pl': 'p',
      'pn': 'Home',
      'g': 'NEWS',
      'via': 'star',
    });
    expect(row(r.data, 'ESPN')['via'], 'group');
    expect(row(r.data, 'ESPN')['group'], 'SPORTS');
    expect(row(r.data, 'ESPN')['pn'], 'Other');
    expect(r.data['mix'], false);
    expect(r.data['sort'], 'original');
    expect(r.data['total'], 4);
    expect([for (final p in r.data['playlists'] as List) p['id']], ['p', 'q']);
  });

  test('Save order: the TV lists exactly that order, across playlists',
      () async {
    await manager.toggleFavorite(ch('CNN'));
    await manager.toggleFavorite(ch('CP24'));
    await manager.toggleFavorite(ch('ITV'));
    await manager.setGroupFavorited('q', 'SPORTS', true);
    final ids = [
      for (final i in items((await request('/api/favorites')).data))
        i['id'] as String,
    ];
    expect(ids.length, 5);
    // Playlists mixed: the TV labels each run with its playlist.
    final wanted = [ids[3], ids[0], ids[2], ids[1], ids[4]];
    final before = manager.liveViewSignature();
    final saved = await request('/api/favorites/order', body: {'ids': wanted});
    expect(saved.status, 200);
    expect([for (final i in items(saved.data)) i['id']], wanted);
    expect(
        [for (final c in manager.orderedFavoriteLiveChannels()) c.id], wanted);
    expect(manager.liveViewSignature(), isNot(before),
        reason: 'the TV tab redraws');
    expect(server.lastChange, 'Favourites');

    // Not a list of ids: refused, nothing changes.
    final bad = await request('/api/favorites/order', body: {
      'ids': [1, 2],
    });
    expect(bad.status, isNot(200));
    expect(
        [for (final c in manager.orderedFavoriteLiveChannels()) c.id], wanted);
  });

  test(
      'mix on and sorted A-Z: the page gets the sorted list; saving an order '
      'puts the TV back on its own order', () async {
    await storage.setMixFavoritePlaylists(true);
    for (final n in ['TSN', 'BBC One', 'CNN', 'ITV']) {
      await manager.toggleFavorite(ch(n));
    }
    await manager.setFavoriteLiveSort(FavoriteLiveSort.aToZ);
    final sorted = await request('/api/favorites');
    expect(sorted.data['mix'], true);
    expect(sorted.data['sort'], 'aToZ');
    expect(listed(sorted.data), ['BBC One', 'CNN', 'ITV', 'TSN']);
    expect(listed(sorted.data), tv());
    final reversed = [
      for (final i in items(sorted.data).reversed) i['id'] as String,
    ];
    final saved = await request('/api/favorites/order', body: {
      'ids': reversed,
    });
    expect(saved.data['sort'], 'original');
    expect(manager.favoriteLiveSort, FavoriteLiveSort.original);
    expect(tv(), ['TSN', 'ITV', 'CNN', 'BBC One']);
  });

  test(
      'Remove: starred channels leave at once; a starred-group row never '
      'gets a star of its own', () async {
    await manager.toggleFavorite(ch('CNN'));
    await manager.toggleFavorite(ch('ESPN'));
    await manager.setGroupFavorited('q', 'SPORTS', true);
    final r = await request('/api/favorites/remove', body: {
      'ids': [ch('CNN').id, ch('ESPN').id, ch('Sky Sports').id],
    });
    expect(r.status, 200);
    expect(r.data['removed'], 2);
    expect(r.data['skipped'], [ch('Sky Sports').id],
        reason: 'only there because SPORTS is starred');
    expect(r.data['stay'], [ch('ESPN').id],
        reason: 'unstarred, but its group is starred too');
    expect(manager.isChannelFavorited(ch('CNN').id), isFalse);
    expect(manager.isChannelFavorited(ch('ESPN').id), isFalse);
    expect(manager.isChannelFavorited(ch('Sky Sports').id), isFalse,
        reason: 'toggleFavorite would have starred it');
    expect(listed(r.data), ['ESPN', 'Sky Sports']);
    expect(row(r.data, 'ESPN')['via'], 'group');
    expect(listed(r.data), tv());
  });

  test(
      'unstar a group: its channels leave and the TV redraws; Undo stars it '
      'again', () async {
    await manager.toggleFavorite(ch('CNN'));
    await manager.setGroupFavorited('q', 'SPORTS', true);
    final version = manager.favoritesVersion;
    final before = manager.liveViewSignature();
    final r = await request('/api/favorites/group', body: {
      'pl': 'q',
      'group': 'SPORTS',
    });
    expect(r.status, 200);
    expect(r.data['changed'], 1);
    expect(listed(r.data), ['CNN']);
    expect(manager.isGroupFavorited('q', 'SPORTS'), isFalse);
    expect(manager.favoritesVersion, greaterThan(version));
    expect(manager.liveViewSignature(), isNot(before),
        reason: 'the TV tab redraws without its channels');
    expect(tv(), ['CNN']);

    final again = await request('/api/favorites/group', body: {
      'pl': 'q',
      'group': 'SPORTS',
      'star': true,
    });
    expect(again.data['changed'], 1);
    expect(listed(again.data), ['CNN', 'ESPN', 'Sky Sports']);
    // Already that way: nothing to do.
    final same = await request('/api/favorites/group', body: {
      'pl': 'q',
      'group': 'SPORTS',
      'star': true,
    });
    expect(same.data['changed'], 0);
    // A group the playlist doesn't have can't be starred.
    final nope = await request('/api/favorites/group', body: {
      'pl': 'q',
      'group': 'Nope',
      'star': true,
    });
    expect(nope.data['error'], isNotNull);
    expect(manager.isGroupFavorited('q', 'Nope'), isFalse);
  });

  test("the TV's own group star redraws the TV tab too", () async {
    // Hold OK on a group > Add to / Remove from Favourites.
    var before = manager.liveViewSignature();
    await manager.setGroupFavorited('p', 'SPORTS', true);
    expect(manager.liveViewSignature(), isNot(before));
    expect(tv(), ['RDS', 'TSN']);
    before = manager.liveViewSignature();
    await manager.setGroupFavorited('p', 'SPORTS', false);
    expect(manager.liveViewSignature(), isNot(before));
    expect(tv(), isEmpty);
  });

  test(
      'Add: live channels of any playlist by id; movies and unknown ids are '
      'skipped', () async {
    // An M3U playlist's movies live in the catalog database.
    await manager.ensureCategoryLoaded('q', 'Action', 'vod');
    final movie = manager
        .visibleChannels(playlistId: 'q', groupTitle: 'Action', category: 'vod')
        .single
        .id;
    final r = await request('/api/favorites/add', body: {
      'ids': [ch('RDS').id, ch('BBC One').id, movie, 'q::nope'],
    });
    expect(r.status, 200);
    expect(r.data['added'], 2);
    expect(r.data['unknown'], unorderedEquals([movie, 'q::nope']));
    expect(r.data['notShown'], isEmpty);
    expect(listed(r.data), ['RDS', 'BBC One']);
    expect(listed(r.data), tv());
    expect(manager.isChannelFavorited(movie), isFalse);
    expect(server.lastChange, 'Favourites');

    // Listed through its starred group: "Star it too" gives it its own
    // star, so it stays when the group is unstarred.
    await manager.setGroupFavorited('q', 'SPORTS', true);
    final star = await request('/api/favorites/add', body: {
      'ids': [ch('ESPN').id],
    });
    expect(star.data['added'], 1);
    expect(row(star.data, 'ESPN')['via'], 'star');
    expect(row(star.data, 'ESPN')['group'], 'SPORTS');
    final after = await request('/api/favorites/group', body: {
      'pl': 'q',
      'group': 'SPORTS',
    });
    expect(listed(after.data), ['RDS', 'BBC One', 'ESPN']);
  });

  test('find: every playlist the viewer sees, live only, flags favourites',
      () async {
    await manager.toggleFavorite(ch('CNN'));
    await manager.setGroupFavorited('q', 'SPORTS', true);
    var r = await request('/api/favorites/find?q=cnn');
    expect(r.status, 200);
    var results = (r.data['results'] as List).cast<Map>();
    expect([for (final x in results) x['n']], ['CNN', 'CNN International']);
    expect(results.first['f'], 1);
    expect(results.first['pn'], 'Home');
    expect(results.last['pl'], 'q');
    expect(results.last.containsKey('f'), isFalse);

    r = await request('/api/favorites/find?q=sky');
    results = (r.data['results'] as List).cast<Map>();
    expect(results.single['gf'], 1, reason: 'listed through SPORTS');

    // One playlist only.
    r = await request('/api/favorites/find?q=cnn&pl=q');
    expect([for (final x in r.data['results'] as List) x['n']],
        ['CNN International']);
    // Movies are not live channels.
    r = await request('/api/favorites/find?q=heat');
    expect(r.data['results'], isEmpty);
    // A renamed channel is found by its provider name too.
    await request('/api/edits?pl=q', body: {
      'edits': {
        'names': {ch('BBC One').rawId: 'Beeb'},
      },
    });
    r = await request('/api/favorites/find?q=bbc');
    expect([for (final x in r.data['results'] as List) x['n']], ['Beeb']);
  });

  test("another profile's favourites are safe: a stale page gets 409",
      () async {
    await manager.toggleFavorite(ch('CNN'));
    for (final (path, body) in [
      ('/api/favorites', null),
      (
        '/api/favorites/remove',
        {
          'ids': [ch('CNN').id],
        }
      ),
      (
        '/api/favorites/add',
        {
          'ids': [ch('ITV').id],
        }
      ),
      (
        '/api/favorites/order',
        {
          'ids': [ch('CNN').id],
        }
      ),
      ('/api/favorites/group', {'pl': 'p', 'group': 'NEWS', 'star': true}),
    ]) {
      final r = await request(path, body: body, viewer: 'someone-else');
      expect(r.status, HttpStatus.conflict, reason: path);
    }
    expect(manager.isChannelFavorited(ch('CNN').id), isTrue);
    expect(manager.isChannelFavorited(ch('ITV').id), isFalse);
    expect(manager.isGroupFavorited('p', 'NEWS'), isFalse);
    expect(tv(), ['CNN']);
  });
}
