import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A live list that fails to load was tried again on every build (142 times
/// in one session, LOG-JREGT4), and a saved list that couldn't be read was
/// never removed, so it could never load again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late StorageService storage;
  late HttpServer server;
  var downloads = 0;
  var status = 200;

  setUp(() async {
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    temp = await Directory.systemTemp.createTemp('vesper_live_cache_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    downloads = 0;
    status = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      if (request.uri.queryParameters['action'] == 'get_live_streams') {
        downloads++;
      }
      request.response
        ..statusCode = status
        ..write('[{"num":1,"name":"News","stream_id":7}]')
        ..close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    // The session may still be noting first-seen channels.
    for (var i = 0; i < 20; i++) {
      try {
        await temp.delete(recursive: true);
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  const cache = '${AppConstants.cacheFileLiveChannels}_p';

  PlaylistSession session() {
    final s = PlaylistSession(
        profile: PlaylistProfile(
            id: 'p',
            name: 'p',
            mode: 'xtream',
            sortOrder: 0,
            createdAt: DateTime(2026)),
        storage: storage,
        catalogDb: CatalogDatabase(databasePath: '${temp.path}/catalog.db'),
        favoriteIds: () => {},
        favoriteSeriesIds: () => {},
        isRestrictedViewer: () => false,
        onNotify: () {});
    s.xtreamApi = XtreamApiService(
        server: 'http://127.0.0.1:${server.port}',
        username: 'u',
        password: 'p',
        playlistId: 'p');
    return s;
  }

  for (final damaged in {
    'cut short': '[{"id":"p::1","name":"Ne',
    'not a list': '{"id":1}',
  }.entries) {
    test('a saved list ${damaged.key} is downloaded again, once', () async {
      await storage.writeCacheFile(cache, damaged.value);
      final s = session();
      await s.ensureLiveChannelsLoaded();
      await s.ensureLiveChannelsLoaded();

      expect(s.liveChannels.single.name, 'News');
      expect(downloads, 1);
      expect(await storage.readCacheFile(cache), contains('News'));

      // The next launch reads the new copy.
      final again = session();
      await again.ensureLiveChannelsLoaded();
      expect(again.liveChannels.single.name, 'News');
      expect(downloads, 1);
    });
  }

  test('a load that fails waits longer each time before the next', () async {
    status = 500;
    var now = DateTime(2026, 12, 8, 12);
    final s = session()..clock = () => now;

    Future<void> builds() async {
      for (var i = 0; i < 20; i++) {
        await s.ensureLiveChannelsLoaded();
      }
    }

    await builds();
    expect(downloads, 1);
    var asked = 1;
    for (final wait in const [
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
      Duration(minutes: 10),
    ]) {
      now = now.add(wait - const Duration(seconds: 1));
      await builds();
      expect(downloads, asked, reason: 'before $wait');
      now = now.add(const Duration(seconds: 1));
      await builds();
      expect(downloads, ++asked, reason: 'after $wait');
    }

    status = 200;
    now = now.add(const Duration(minutes: 10));
    await s.ensureLiveChannelsLoaded();
    expect(s.liveChannels, hasLength(1));
    expect(s.liveRetryAfter, isNull);
  });

  test('a refused account waits a minute at least', () async {
    status = 403;
    final now = DateTime(2026, 12, 8, 12);
    final s = session()..clock = () => now;
    await s.ensureLiveChannelsLoaded();
    expect(s.liveRetryAfter, now.add(const Duration(minutes: 1)));
  });

  test('a cache file is replaced whole, with nothing left beside it', () async {
    final big = 'x' * (1 << 20);
    await Future.wait([
      storage.writeCacheFile(cache, big),
      storage.writeCacheFile(cache, 'short'),
      storage.writeCacheFile(cache, big),
    ]);
    expect(await storage.readCacheFile(cache), anyOf(big, 'short'));
    expect(
        Directory('${temp.path}/nox_cache')
            .listSync()
            .map((f) => f.uri.pathSegments.last),
        ['$cache.json']);
  });
}
