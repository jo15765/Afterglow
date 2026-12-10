import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The owner's Homatics (2026-11-30): a guide update ran ~7 minutes and he
/// suspected it stored his hidden channels too. (1) The channel filter is
/// read once the live lists loaded (an update built before them stored the
/// whole guide); a guide whose playlist has no list yet is skipped, one
/// whose channels are all hidden too. (2) A stall limit replaces the
/// 10-minute cap: a slow guide that keeps coming finishes, a stalled one
/// stops.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const guide = 'http://guide.example/x.xml';
  final now = DateTime.now().toUtc();
  String t(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}'
        '${two(d.hour)}${two(d.minute)}${two(d.second)} +0000';
  }

  String feed(Iterable<String> channels) {
    final b = StringBuffer('<?xml version="1.0"?><tv>');
    final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
    for (final ch in channels) {
      b.write('<channel id="$ch"><display-name>$ch</display-name></channel>');
    }
    for (final ch in channels) {
      for (var h = -1; h < 3; h++) {
        final start = hour.add(Duration(hours: h));
        b.write('<programme start="${t(start)}" '
            'stop="${t(start.add(const Duration(hours: 1)))}" '
            'channel="$ch"><title>$ch $h</title></programme>');
      }
    }
    b.write('</tv>');
    return b.toString();
  }

  late Database db;
  late EpgDatabase epgDb;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    epgDb = EpgDatabase(database: db);
  });

  tearDown(() async {
    EpgService.stallLimit = const Duration(minutes: 2);
    EpgService.downloadLimit = const Duration(minutes: 60);
    EpgService.stallCheckEvery = const Duration(seconds: 5);
    await db.close();
  });

  Future<Set<String>> stored() async {
    final rows = await db.rawQuery('SELECT DISTINCT channel_id FROM programme');
    return {for (final r in rows) r['channel_id'] as String};
  }

  /// One update of [sources] with [body] for every request (a String or
  /// a byte stream).
  Future<EpgService> update(
    List<EpgSource> sources,
    Object Function() body, {
    Map<String, Set<String>?> Function()? filters,
    Future<void> Function()? before,
    List<String>? requested,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final service = EpgService(storage, database: epgDb)
      ..guideFilters = filters
      ..beforeRefresh = before
      ..startAutoRefresh(24 * 60, () => sources)
      ..stopAutoRefresh();
    await http.runWithClient(
        service.refreshAll,
        () => MockClient.streaming((request, _) async {
              requested?.add(request.url.toString());
              final b = body();
              return http.StreamedResponse(
                  b is Stream<List<int>>
                      ? b
                      : Stream.value(utf8.encode(b as String)),
                  200);
            }));
    return service;
  }

  group('the channel filter', () {
    test('is read once the live lists loaded', () async {
      // Built when the update was asked for, before the list: empty.
      var listLoaded = false;
      final s = await update(
        [(url: guide, knownChannelIds: const <String>{})],
        () => feed(['a.us', 'b.us', 'c.us']),
        before: () async => listLoaded = true,
        filters: () => {
          guide: listLoaded ? {'a.us'} : null
        },
      );
      expect(await stored(), {'a.us'},
          reason: 'the empty filter used to store every channel of the guide');
      s.dispose();
    });

    test(
        'a guide whose playlist has no channels yet is skipped, its rows '
        'kept, and retried', () async {
      final first = await update(
        [
          (url: guide, knownChannelIds: {'a.us'})
        ],
        () => feed(['a.us', 'b.us']),
      );
      first.dispose();
      expect(await stored(), {'a.us'});

      final requested = <String>[];
      final s = await update(
        [(url: guide, knownChannelIds: const <String>{})],
        () => feed(['a.us', 'b.us']),
        filters: () => {guide: null},
        requested: requested,
      );
      expect(requested, isEmpty, reason: 'not downloaded');
      expect(await stored(), {'a.us'}, reason: 'the rows it had stay');
      expect(s.debugRetryUrls, {guide});
      s.dispose();
    });

    test('every channel hidden: nothing downloaded or stored', () async {
      final requested = <String>[];
      final s = await update(
        [(url: guide, knownChannelIds: const <String>{})],
        () => feed(['a.us']),
        filters: () => {guide: <String>{}},
        requested: requested,
      );
      expect(requested, isEmpty);
      expect(await stored(), isEmpty);
      expect(s.debugRetryUrls, isEmpty, reason: 'not a failure');
      s.dispose();
    });

    test('a guide the filters do not name keeps its own (other callers)',
        () async {
      final s = await update(
        [
          (url: guide, knownChannelIds: {'b.us'})
        ],
        () => feed(['a.us', 'b.us']),
        filters: () => {
          'http://other/y.xml': {'a.us'}
        },
      );
      expect(await stored(), {'b.us'});
      s.dispose();
    });
  });

  group('the stall limit (was 10 minutes for the whole guide)', () {
    setUp(() {
      EpgService.stallLimit = const Duration(milliseconds: 300);
      EpgService.stallCheckEvery = const Duration(milliseconds: 50);
    });

    test('a slow guide that keeps coming is never cut off', () async {
      final bytes = utf8.encode(feed(['a.us', 'b.us']));
      Stream<List<int>> trickle() async* {
        // 1.2 s in all, never 300 ms without a chunk.
        const parts = 12;
        final size = (bytes.length / parts).ceil();
        for (var i = 0; i < bytes.length; i += size) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          yield bytes.sublist(i, (i + size).clamp(0, bytes.length));
        }
      }

      final s = await update(
          [(url: guide, knownChannelIds: const <String>{})], trickle);
      expect(await stored(), {'a.us', 'b.us'});
      expect(s.debugRetryUrls, isEmpty);
      s.dispose();
    });

    test('a guide that stops sending fails and keeps its old rows', () async {
      final first = await update(
          [(url: guide, knownChannelIds: const <String>{})],
          () => feed(['a.us']));
      first.dispose();

      final bytes = utf8.encode(feed(['a.us', 'b.us']));
      Stream<List<int>> stalls() async* {
        yield bytes.sublist(0, bytes.length ~/ 3);
        await Completer<void>().future; // nothing more, never done
      }

      final watch = Stopwatch()..start();
      final s = await update(
          [(url: guide, knownChannelIds: const <String>{})], stalls);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(s.error, contains('EPG download stopped'));
      expect(await stored(), {'a.us'},
          reason: 'a failed update leaves the guide as it was');
      expect(s.debugRetryUrls, {guide});
      s.dispose();
    });

    test('a download that never ends stops at the download limit', () async {
      EpgService.downloadLimit = const Duration(milliseconds: 600);
      Stream<List<int>> endless() async* {
        yield utf8.encode('<?xml version="1.0"?><tv>');
        while (true) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          yield utf8.encode('<!-- more -->');
        }
      }

      final s = await update(
          [(url: guide, knownChannelIds: const <String>{})], endless);
      expect(s.error, contains('still downloading'));
      s.dispose();
    });
  });

  group('PlaylistManager.guideFilters', () {
    late Directory temp;
    late String listUrl;

    setUp(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vesper_guide_filters_');
      final f = File('${temp.path}/list.m3u');
      await f.writeAsString([
        '#EXTM3U',
        '#EXTINF:-1 tvg-id="news.ca" group-title="News",News',
        'http://x/1.ts',
        '#EXTINF:-1 tvg-id="sports.ca" group-title="Sports",Sports',
        'http://x/2.ts',
      ].join('\n'));
      listUrl = Uri.file(f.path).toString();
    });
    tearDown(() => temp.delete(recursive: true));

    test('the shown channels only; null before the list loads', () async {
      final storage = _DirStorage(temp);
      await storage.init();
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      final m = PlaylistManager(storage, catalog);
      addTearDown(m.dispose);
      await m.addPlaylist(PlaylistProfile(
          id: 'p',
          name: 'List',
          mode: 'm3u',
          m3uUrl: listUrl,
          epgUrl: guide,
          sortOrder: 0,
          createdAt: DateTime(2026)));
      final before = m.guideFilters();
      expect(before.containsKey(guide), isTrue);
      if (before[guide] != null) {
        // The list may already be in (addPlaylist loads small files at
        // once): then both channels are shown.
        expect(before[guide], {'news.ca', 'sports.ca'});
      }
      await m.loadPlaylist('p');
      expect(m.guideFilters(), {
        guide: {'news.ca', 'sports.ca'}
      });
      await m.setGroupHidden('p', 'Sports', true);
      expect(m.guideFilters(), {
        guide: {'news.ca'}
      });
      expect(m.knownChannelIdsFor('p'), {'news.ca'});
      await m.setGroupHidden('p', 'News', true);
      expect(m.guideFilters(), {guide: <String>{}},
          reason: 'every channel hidden: an empty filter, not null');
    });
  });
}
