import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/launcher_search.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The TV launcher's search (LauncherSearch + LauncherSearchProvider.kt):
/// what goes into its index, what a picked result opens, and that hidden,
/// PIN-locked and adult groups never go out.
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

class _Cache extends ArchiveCache {
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;

  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}

IndexRow _row(String id, String name, {String? image, int? year}) =>
    (id: id, name: name, image: image, year: year);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('index lines', () {
    test('one line per name, folded like Search, copies left out', () {
      final index = LauncherSearch.indexLines((
        rows: [
          _row('p::espn', 'ESPN HD', image: 'http://logo/espn.png'),
          _row('q::espn', 'espn hd'),
          _row('p::tele', 'Télé-Québec'),
          _row('p::dune', 'Dune (2021)', year: 2021),
        ],
        max: 100,
      ));
      expect(index.count, 3);
      expect(index.text.split('\n').where((l) => l.isNotEmpty).toList(), [
        ' espn hd\tp::espn\tESPN HD\thttp://logo/espn.png\t',
        ' tele quebec\tp::tele\tTélé-Québec\t\t',
        ' dune 2021\tp::dune\tDune (2021)\t\t2021',
      ]);
    });

    test('tabs and line breaks never split a line; at most max', () {
      final index = LauncherSearch.indexLines((
        rows: [
          _row('a', 'One\tTwo\nThree'),
          _row('b', 'Four'),
          _row('c', 'Five'),
        ],
        max: 2,
      ));
      expect(index.count, 2);
      final lines = index.text.split('\n').where((l) => l.isNotEmpty);
      expect(lines.first, ' one two three\ta\tOne Two Three\t\t');
      expect(lines.length, 2);
    });

    test('a name with nothing to search is left out', () {
      final index =
          LauncherSearch.indexLines((rows: [_row('a', '★ ★')], max: 9));
      expect(index.count, 0);
      expect(index.text, isEmpty);
    });
  });

  group('scope', () {
    final scope = LauncherSearchScope.fromJson(LauncherSearch.scopeJson(
      live: true,
      movies: true,
      shows: true,
      hub: false,
      catalogDb: '/x/nox_catalog.db',
      playlists: ['p', 'q'],
      hidden: {
        'p': ['HIDDEN'],
      },
      allowed: null,
      locks: {
        'q': ['VAULT'],
      },
    ));

    test('hidden, locked and adult categories never go out', () {
      expect(scope.allows('p', 'MOVIES'), isTrue);
      expect(scope.allows('p', 'HIDDEN'), isFalse);
      expect(scope.allows('q', 'HIDDEN'), isTrue);
      expect(scope.allows('q', 'VAULT'), isFalse);
      expect(scope.allows('p', 'XXX VOD'), isFalse);
      expect(scope.allows('p', '|AR| +18'), isFalse);
      expect(scope.allows('p', 'Adultos'), isFalse);
      // A playlist off for this profile (or removed).
      expect(scope.allows('r', 'MOVIES'), isFalse);
    });

    test('a kids profile: only its allowed groups', () {
      final kids = LauncherSearchScope.fromJson(LauncherSearch.scopeJson(
        live: true,
        movies: true,
        shows: true,
        hub: false,
        catalogDb: null,
        playlists: ['p'],
        hidden: const {},
        allowed: {
          'p': ['KIDS'],
        },
        locks: const {},
      ));
      expect(kids.allows('p', 'KIDS'), isTrue);
      expect(kids.allows('p', 'MOVIES'), isFalse);
    });

    test('scope.json says its version and is on', () {
      final json = LauncherSearch.scopeJson(
          live: false,
          movies: true,
          shows: false,
          hub: false,
          catalogDb: 'db',
          playlists: const [],
          hidden: const {},
          allowed: null,
          locks: const {});
      expect(json['v'], LauncherSearch.version);
      expect(json['on'], isTrue);
      expect(json.containsKey('allowed'), isFalse);
      expect((json['labels'] as Map).keys,
          containsAll(['live', 'movie', 'show', 'hub']));
    });
  });

  group('Media Hub titles kept from an earlier run', () {
    const movies = ArchiveSource(
        manifestUrl: 'https://movies.example/manifest.json', name: 'Movies');
    const other = ArchiveSource(
        manifestUrl: 'https://other.example/manifest.json',
        name: 'Other',
        otherChoice: true);

    Map<String, Object?> item(String src, String id, String name) => {
          'src': src,
          'meta': {
            'id': id,
            'type': 'movie',
            'name': name,
            'releaseInfo': '2008'
          },
        };

    test('only sources still on and not under Other, no adult names', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources:
            jsonEncode([movies.toJson(), other.toJson()]),
      });
      final storage = StorageService();
      await storage.init();
      final hub = ArchiveService(storage, cache: _Cache());
      addTearDown(hub.dispose);
      final kept = LauncherSearch.keptHubTitles(hub, {
        'hs:1': item(movies.manifestUrl, 'tt1254207', 'Big Buck Bunny'),
        'hs:2': item(other.manifestUrl, 'x1', 'Something'),
        'hs:3': item('https://gone.example/manifest.json', 'x2', 'Gone'),
        'hs:4': item(movies.manifestUrl, 'x3', 'XXX Night'),
        'hs:5': {'src': movies.manifestUrl, 'meta': 'broken'},
      });
      expect([for (final h in kept) h.key], ['hs:1']);
      expect(kept.single.meta.name, 'Big Buck Bunny');
      expect(kept.single.year, 2008);
      // No picture of its own: Cinemeta's by IMDb id.
      expect(kept.single.image, contains('tt1254207'));
      expect(LauncherSearch.keptHubTitles(hub, null), isEmpty);
      expect(LauncherSearch.keptHubTitles(null, const {}), isEmpty);
    });
  });

  group('with a playlist', () {
    late Directory temp;
    late _DirStorage storage;
    late PlaylistManager manager;
    late CatalogDatabase catalog;
    late AppPreferences prefs;
    late Directory out;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      temp = await Directory.systemTemp.createTemp('vesper_lsearch_');
      addTearDown(() => temp.delete(recursive: true));
      storage = _DirStorage(temp);
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      manager = PlaylistManager(storage, catalog);
      addTearDown(manager.dispose);
      final file = File('${temp.path}/p.m3u');
      await file.writeAsString([
        '#EXTM3U',
        '#EXTINF:-1 tvg-id="tsn1" group-title="SPORTS",TSN 1',
        'http://x/1.ts',
        '#EXTINF:-1 tvg-id="tsn1b" group-title="SPORTS HD",TSN 1',
        'http://x/1b.ts',
        '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN',
        'http://x/2.ts',
        '#EXTINF:-1 tvg-id="hot" group-title="XXX",Hot TV',
        'http://x/3.ts',
        '#EXTINF:-1 tvg-id="vault" group-title="VAULT",Vault One',
        'http://x/4.ts',
        '#EXTINF:-1 tvg-id="gone" group-title="HIDDEN",Hidden One',
        'http://x/5.ts',
        '#EXTINF:-1 tvg-id="kids" group-title="KIDS",Cartoon Club',
        'http://x/6.ts',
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
      Channel movie(String id, String name, String group) => Channel(
          id: 'p::$id',
          rawId: id,
          playlistId: 'p',
          name: name,
          group: group,
          url: 'http://x/$id.mp4',
          onDemand: true);
      await catalog.upsertVodCategory(
          'p', 'MOVIES', [movie('dune', 'Dune (2021)', 'MOVIES')]);
      await catalog.upsertVodCategory(
          'p', 'VAULT', [movie('secret', 'Secret Film', 'VAULT')]);
      await catalog.upsertVodCategory(
          'p', 'ADULT FILMS', [movie('hot', 'Hot Movie', 'ADULT FILMS')]);
      await catalog.upsertSeriesCategory('p', 'SHOWS', [
        XtreamSeries(
            seriesId: 7,
            playlistId: 'p',
            name: 'The Bear',
            categoryId: 'SHOWS'),
      ]);
      await storage.setHiddenGroups('p', {'HIDDEN'});
      manager.applyActiveViewer();
      await manager.setGroupLocked('p', 'VAULT', true);

      out = Directory('${temp.path}/support');
      LauncherSearch.instance
        ..directoryOverride = out
        ..attach(
            storage: storage,
            playlist: manager,
            hub: ArchiveService(storage),
            prefs: prefs,
            catalog: catalog);
    });

    String file(String name) =>
        File('${out.path}/${LauncherSearch.dirName}/$name').readAsStringSync();

    List<String> liveTitles() => [
          for (final line in file('live.tsv').split('\n'))
            if (line.isNotEmpty) line.split('\t')[2],
        ];

    String idOf(String name) =>
        manager.channels.firstWhere((c) => c.name == name).id;

    test('the index holds what the viewer sees, nothing hidden or locked',
        () async {
      // The PIN opened the locked group in this run: still not out, the
      // launcher is used after VesperTV is left.
      manager.openGroupLock('p', 'VAULT');
      await LauncherSearch.instance.refresh(force: true);
      expect(liveTitles(), ['TSN 1', 'CNN', 'Cartoon Club']);
      final scope = jsonDecode(file('scope.json')) as Map<String, Object?>;
      expect(scope['playlists'], ['p']);
      expect(scope['catalogDb'], '${temp.path}/catalog.db');
      expect(scope['hidden'], {
        'p': ['HIDDEN']
      });
      expect(scope['locks'], {
        'p': ['VAULT']
      });
      final filter = LauncherSearchScope.fromJson(scope);
      expect(filter.allows('p', 'MOVIES'), isTrue);
      expect(filter.allows('p', 'VAULT'), isFalse);
      expect(filter.allows('p', 'ADULT FILMS'), isFalse);
      expect(File('${out.path}/${LauncherSearch.dirName}/hub.tsv').existsSync(),
          isFalse);
    });

    test('a picked result opens for the viewer in use only', () async {
      await LauncherSearch.instance.refresh(force: true);
      Future<dynamic> open(Map<String, String> q) =>
          LauncherSearch.instance.resolve(Uri(
              scheme: 'vespertv',
              host: 'launcher',
              path: '/find',
              queryParameters: q));

      final live = await open({'t': 'live', 'id': idOf('CNN')});
      expect(live?.channel?.name, 'CNN');
      expect(live?.channel?.isLive, isTrue);
      // Locked, even opened with the PIN; hidden; adult.
      manager.openGroupLock('p', 'VAULT');
      expect(await open({'t': 'live', 'id': idOf('Vault One')}), isNull);
      expect(await open({'t': 'live', 'id': 'p::gone'}), isNull);

      final film = await open({'t': 'vod', 'id': 'p::dune'});
      expect(film?.channel?.name, 'Dune (2021)');
      expect(film?.channel?.isLive, isFalse);
      expect(await open({'t': 'vod', 'id': 'p::secret'}), isNull);
      expect(await open({'t': 'vod', 'id': 'p::hot'}), isNull);
      expect(await open({'t': 'vod', 'id': 'p::nothing'}), isNull);

      final show = await open({'t': 'series', 'id': 'p::series_7'});
      expect(show?.series?.name, 'The Bear');

      final typed = await open({'q': ' the bear '});
      expect(typed?.type, 'search');
      expect(typed?.title, 'the bear');
      expect(await open({'t': 'hub', 'k': 'hs:123'}), isNull);
    });

    test('a kids profile: only its groups, no Media Hub', () async {
      await storage.setViewerProfiles([
        ViewerProfile.main(),
        ViewerProfile(
            id: 'kid',
            name: 'Kid',
            colorIndex: 1,
            isRestricted: true,
            createdAt: DateTime(2026)),
      ]);
      await storage.setActiveViewerId('kid');
      await storage.setShownGroups('p', {'KIDS', 'XXX'});
      manager.applyActiveViewer();
      await LauncherSearch.instance.refresh(force: true);
      expect(liveTitles(), ['Cartoon Club']);
      final scope = jsonDecode(file('scope.json')) as Map<String, Object?>;
      // The adult group never, even when allowed.
      expect(scope['allowed'], {
        'p': ['KIDS']
      });
      expect(scope['hub'], isFalse);
    });

    test('Live TV hidden: no live index', () async {
      prefs.hideLiveTv = true;
      await LauncherSearch.instance.refresh(force: true);
      expect(
          File('${out.path}/${LauncherSearch.dirName}/live.tsv').existsSync(),
          isFalse);
      final scope = jsonDecode(file('scope.json')) as Map<String, Object?>;
      expect(scope['live'], isFalse);
      expect(scope['movies'], isTrue);
    });

    test('switched off: the index is gone', () async {
      await LauncherSearch.instance.refresh(force: true);
      expect(Directory('${out.path}/${LauncherSearch.dirName}').existsSync(),
          isTrue);
      prefs.setLauncherSearch(false);
      await LauncherSearch.instance.refresh(force: true);
      expect(Directory('${out.path}/${LauncherSearch.dirName}').existsSync(),
          isFalse);
    });
  });
}
