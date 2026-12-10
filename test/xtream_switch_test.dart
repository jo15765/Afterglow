// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_switch.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// An M3U playlist that is an Xtream panel's get.php export goes through the
/// panel's Xtream login (GitHub #38: a synced playlist whose get.php sent the
/// TV a one-entry list while TiviMate's Xtream login had everything).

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
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

/// A panel: get.php answers a one-entry placeholder list; player_api.php
/// answers the Xtream login while [apiOn].
class _Panel {
  late HttpServer server;
  var apiOn = true;
  var getPhp = 0;
  var playerApi = 0;

  String get m3uUrl => 'http://127.0.0.1:${server.port}/get.php'
      '?username=u&password=p&type=m3u_plus';
  String get base => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final res = request.response;
      const exportLink = '/get.php?username=u&password=p&type=m3u_plus';
      if (request.uri.path == '/s') {
        res.statusCode = HttpStatus.found;
        res.headers.set(HttpHeaders.locationHeader, exportLink);
      } else if (request.uri.path == '/h') {
        // Refuses HEAD; a GET redirects.
        if (request.method == 'HEAD') {
          res.statusCode = HttpStatus.methodNotAllowed;
        } else {
          res.statusCode = HttpStatus.movedPermanently;
          res.headers.set(HttpHeaders.locationHeader, '/s');
        }
      } else if (request.uri.path == '/f') {
        res.statusCode = HttpStatus.found;
        res.headers.set(HttpHeaders.locationHeader, '$exportLink&category=5');
      } else if (request.uri.path == '/get.php') {
        getPhp++;
        res.write('#EXTM3U\n#EXTINF:-1 group-title="Info",Use the app\'s '
            'Xtream login\nhttp://127.0.0.1/none.ts\n');
      } else if (request.uri.path == '/player_api.php') {
        playerApi++;
        if (!apiOn) {
          res.statusCode = 404;
        } else if (request.uri.queryParameters.containsKey('action')) {
          res.write('[]');
        } else {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({
            'user_info': {
              'auth': 1,
              'status': 'Active',
              'username': 'u',
              'max_connections': '1',
            },
            'server_info': {
              'url': '127.0.0.1',
              'port': '${server.port}',
              'server_protocol': 'http',
            },
          }));
        }
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PlaylistProfile m3u(String url, {String? epgUrl}) => PlaylistProfile(
      id: 'p',
      name: 'Provider',
      mode: 'm3u',
      m3uUrl: url,
      epgUrl: epgUrl,
      sortOrder: 0,
      createdAt: DateTime(2026));

  group('XtreamSwitch.profileFor', () {
    tearDown(() => XtreamSwitch.debugCheck = null);

    test('a get.php link whose login answers: an Xtream playlist', () async {
      final asked = <String>[];
      XtreamSwitch.debugCheck = (server, user, pass, id) async =>
          asked.add('$server $user $pass $id');
      const link = 'http://panel.example:8080/get.php'
          '?username=u&password=p&type=m3u_plus&output=ts';
      final x = (await XtreamSwitch.profileFor(m3u(link)))!;
      expect(asked, ['http://panel.example:8080 u p p']);
      expect(x.isXtream, isTrue);
      expect(x.id, 'p');
      expect(x.xtreamServer, 'http://panel.example:8080');
      expect((x.xtreamUsername, x.xtreamPassword), ('u', 'p'));
      expect(x.m3uUrl, link, reason: 'kept for the fallback');
      expect(x.epgUrl, contains('/xmltv.php?username=u&password=p'),
          reason: "a blank guide = the panel's own");
      final typed = await XtreamSwitch.profileFor(
          m3u(link, epgUrl: 'https://mine/guide.xml'));
      expect(typed!.epgUrl, 'https://mine/guide.xml');
    });

    test('its login not answering, another link, already Xtream: null',
        () async {
      var asked = 0;
      XtreamSwitch.debugCheck = (_, __, ___, ____) async {
        asked++;
        throw const SocketException('refused');
      };
      expect(
          await XtreamSwitch.profileFor(
              m3u('http://panel.example/get.php?username=u&password=p')),
          isNull);
      expect(asked, 1);
      expect(
          await XtreamSwitch.profileFor(
              m3u('http://lists.example/my_playlist.m3u')),
          isNull);
      expect(await XtreamSwitch.profileFor(m3u('file:///sdcard/list.m3u')),
          isNull);
      expect(asked, 1, reason: 'only a get.php link is asked');
      final xtream = (await XtreamSwitch.profileFor(
          m3u('http://panel.example/get.php?username=u&password=p')
              .copyWith(mode: 'xtream')));
      expect(xtream, isNull);
    });
  });

  group('links', () {
    late _Panel panel;
    setUp(() async {
      HttpOverrides.global = null;
      panel = _Panel();
      await panel.start();
    });
    tearDown(() => panel.server.close(force: true));

    test('a whole-catalog get.php export, and one with a filter', () {
      expect(
          XtreamSwitch.plainExport('http://x/get.php?username=u&password=p'
              '&type=m3u_plus&output=ts'),
          isTrue);
      expect(
          XtreamSwitch.plainExport(
              'http://x/get.php?username=u&password=p&category=5'),
          isFalse);
    });

    test('a short link leads to its get.php login; never logged', () async {
      final logs = <String?>[];
      final was = debugPrint;
      debugPrint = (m, {wrapWidth}) => logs.add(m);
      addTearDown(() => debugPrint = was);
      final login = (await XtreamSwitch.loginOf('${panel.base}/s'))!;
      expect(login.server, panel.base);
      expect((login.username, login.password), ('u', 'p'));
      final viaGet = (await XtreamSwitch.loginOf('${panel.base}/h'))!;
      expect(viaGet.server, panel.base, reason: 'HEAD refused, GET followed');
      expect(await XtreamSwitch.loginOf('${panel.base}/f'), isNull,
          reason: 'a filtered export stays an M3U');
      expect(await XtreamSwitch.loginOf('${panel.base}/none'), isNull);
      expect(
          await XtreamSwitch.loginOf('${panel.base}/s', followRedirects: false),
          isNull);
      expect(logs.where((l) => '$l'.contains('password')), isEmpty);
    });
  });

  group('StorageService.channelDataFor', () {
    test('every profile\'s channel data for this playlist, nothing else',
        () async {
      SharedPreferences.setMockInitialValues({
        'nox_whats_new_vod_ids': ['p::xt_vod_1'],
        'nox_favorites': <String>[],
        'nox_hidden_channels_other': ['ch_1'],
      });
      final storage = StorageService();
      await storage.init();
      expect(storage.channelDataFor('p'), isEmpty,
          reason: 'caches, empty lists and other playlists');
      SharedPreferences.setMockInitialValues({
        'nox_favorites__vp_kid': ['p::ch_4'],
        'nox_hidden_channels_p': ['ch_1'],
        'nox_playlist_edits_p__vp_kid': '{"renames":{"ch_2":"X"}}',
        'nox_channel_order_p': '{}',
      });
      final more = StorageService();
      await more.init();
      expect(more.channelDataFor('p'),
          ['editor edits', 'hidden channels', 'nox_favorites']);
      expect(more.channelDataFor('q'), isEmpty);
    });
  });

  group('PlaylistManager', () {
    late Directory temp;
    late _Panel panel;

    setUp(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vesper_xtream_switch_');
      panel = _Panel();
      await panel.start();
    });
    tearDown(() async {
      await panel.server.close(force: true);
      await temp.delete(recursive: true);
    });

    Future<PlaylistManager> manager(StorageService storage) async {
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      final m = PlaylistManager(storage, catalog);
      addTearDown(m.dispose);
      return m;
    }

    test(
        'a synced get.php playlist (no copy here) starts through its '
        'Xtream login, never downloading the M3U', () async {
      final storage = _DirStorage(temp);
      await storage.init();
      await storage.setPlaylists([m3u(panel.m3uUrl)]);
      final m = await manager(storage);
      await m.init();
      final saved = storage.getPlaylists().single;
      expect(saved.mode, 'xtream');
      expect(saved.xtreamServer, 'http://127.0.0.1:${panel.server.port}');
      expect(panel.getPhp, 0, reason: 'the placeholder list never came');
      expect(panel.playerApi, greaterThan(0));
    });

    test('its Xtream login refused: the M3U loads as before', () async {
      panel.apiOn = false;
      final storage = _DirStorage(temp);
      await storage.init();
      await storage.setPlaylists([m3u(panel.m3uUrl)]);
      final m = await manager(storage);
      await m.init();
      expect(storage.getPlaylists().single.mode, 'm3u');
      expect(panel.getPhp, 1);
      expect(m.channels, hasLength(1));
    });

    test(
        'a saved M3U starts from its copy (nothing asked); Update Content '
        'then switches it, once its login answers', () async {
      panel.apiOn = false;
      final storage = _DirStorage(temp);
      await storage.init();
      await storage.setPlaylists([m3u(panel.m3uUrl)]);
      final first = await manager(storage);
      await first.init();
      expect(storage.getPlaylists().single.mode, 'm3u');

      // Next start: the saved copy, no request at all.
      panel.apiOn = true;
      panel.getPhp = 0;
      panel.playerApi = 0;
      final m = await manager(storage);
      await m.init();
      expect(storage.getPlaylists().single.mode, 'm3u');
      expect((panel.getPhp, panel.playerApi), (0, 0));

      // Update Content: the refusal is remembered (no request) ...
      await m.loadPlaylist('p');
      expect(storage.getPlaylists().single.mode, 'm3u');
      expect(panel.playerApi, 0, reason: 'refused within 7 days: not asked');

      // ... until it's a week old (a new run).
      await storage.setXtreamSwitchChecked(
          'p', XtreamSwitch.linkHash(panel.m3uUrl),
          at: DateTime.now().subtract(const Duration(days: 8)));
      panel.getPhp = 0;
      final later = await manager(storage);
      await later.init();
      await later.loadPlaylist('p');
      expect(storage.getPlaylists().single.mode, 'xtream');
      expect(panel.getPhp, 0);
      expect(panel.playerApi, greaterThan(0));
    });

    test(
        'favourites, hidden channels, a tunnel, a DNS choice or a filtered '
        'link keep the M3U, with no request to the panel', () async {
      Future<void> stays(Future<void> Function(StorageService) setUpData,
          {String? link}) async {
        panel.getPhp = 0;
        panel.playerApi = 0;
        SharedPreferences.setMockInitialValues({});
        final dir = await Directory.systemTemp.createTemp('vesper_xs_keep_');
        addTearDown(() => dir.delete(recursive: true));
        final storage = _DirStorage(dir);
        await storage.init();
        await storage.setPlaylists([m3u(link ?? panel.m3uUrl)]);
        await setUpData(storage);
        final m = await manager(storage);
        await m.init();
        expect(storage.getPlaylists().single.mode, 'm3u');
        expect(panel.playerApi, 0, reason: 'the panel was never asked');
        expect(panel.getPhp, 1, reason: 'the M3U loads as before');
        await m.loadPlaylist('p');
        expect(storage.getPlaylists().single.mode, 'm3u');
      }

      await stays((s) => s.setFavorites({'p::ch_1'}));
      await stays((s) => s.setHiddenChannels('p', {'ch_1'}));
      await stays((s) => s.setWireGuardPlaylists({'p': 'tunnel'}));
      await stays((s) => s.setPlaylistDns({'p': 'cloudflare'}));
      await stays((_) async {}, link: '${panel.m3uUrl}&category=5');
    });

    test('a short link to a get.php export switches like the link itself',
        () async {
      final storage = _DirStorage(temp);
      await storage.init();
      await storage.setPlaylists([m3u('${panel.base}/s')]);
      final m = await manager(storage);
      await m.init();
      final saved = storage.getPlaylists().single;
      expect(saved.mode, 'xtream');
      expect(saved.m3uUrl, '${panel.base}/s', reason: 'kept for the fallback');
      expect(panel.getPhp, 0);
    });

    test('a refused login is asked once per run, not at every update',
        () async {
      panel.apiOn = false;
      final storage = _DirStorage(temp);
      await storage.init();
      await storage.setPlaylists([m3u(panel.m3uUrl)]);
      final m = await manager(storage);
      await m.init();
      final asked = panel.playerApi;
      await m.loadPlaylist('p');
      await m.loadPlaylist('p');
      expect(panel.playerApi, asked);
      expect(panel.getPhp, 3);
      expect(storage.getPlaylists().single.mode, 'm3u');
    });
  });
}
