import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Users (2026-12-03): "Have a 1h interval option" for the automatic guide
/// update, and a cue while the guide updates. Every hour is a choice again
/// (12 h stays the default); an hourly tick never stacks on an update that
/// is running or that started minutes ago; [EpgService.updating] says which
/// guide an update is on, and [EpgService.guideLoading] is true only while
/// one runs (or the first one is due).
void main() {
  sqfliteFfiInit();

  final now = DateTime.now().toUtc();
  String t(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}'
        '${two(d.hour)}${two(d.minute)}${two(d.second)} +0000';
  }

  String feed(String ch) {
    final b = StringBuffer('<?xml version="1.0"?><tv>');
    final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
    for (var h = -1; h < 3; h++) {
      final start = hour.add(Duration(hours: h));
      b.write('<programme start="${t(start)}" '
          'stop="${t(start.add(const Duration(hours: 1)))}" '
          'channel="$ch"><title>$ch $h</title></programme>');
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

  tearDown(() => db.close());

  Future<StorageService> storage([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues(prefs);
    final s = StorageService();
    await s.init();
    return s;
  }

  /// Hourly auto-refresh over [sources], its timer stopped: the test calls
  /// the ticks itself.
  Future<EpgService> hourly(List<EpgSource> sources) async {
    final service = EpgService(await storage(), database: epgDb)
      ..startAutoRefresh(AppConstants.hourlyRefreshMinutes, () => sources)
      ..stopAutoRefresh();
    return service;
  }

  group('Every hour', () {
    test('is an option, kept when picked; 12 h stays the default', () async {
      expect(AppConstants.refreshIntervalOptions, contains(60));
      expect(AppConstants.defaultRefreshIntervalMinutes, 720);
      final s = await storage();
      expect(s.getRefreshInterval(), 720);
      await s.setRefreshInterval(60);
      expect(s.getRefreshInterval(), 60);
      await s.setRefreshInterval(180);
      expect(s.getRefreshInterval(), 180);
      await s.setRefreshInterval(60);
      expect(s.getRefreshInterval(), 60);
    });

    test("an old install's stored 60 (the 15-120 min days) stays 12 h",
        () async {
      final s = await storage({AppConstants.keyRefreshInterval: 60});
      expect(s.getRefreshInterval(), 720,
          reason: 'never picked since Every hour came back');
      final legacy30 = await storage({AppConstants.keyRefreshInterval: 30});
      expect(legacy30.getRefreshInterval(), 720);
    });

    test('a tick is skipped for 45 min after an update started', () {
      expect(EpgService.minAutoGap(const Duration(hours: 1)),
          const Duration(minutes: 45));
    });
  });

  group('auto-refresh ticks', () {
    const url = 'http://guide.example/x.xml';
    final sources = <EpgSource>[(url: url, knownChannelIds: const {})];

    test('never stack: skipped while an update runs and right after one',
        () async {
      final service = await hourly(sources);
      var requests = 0;
      final gate = Completer<void>();
      Future<http.Response> answer(http.Request r) async {
        requests++;
        if (requests == 1) await gate.future;
        return http.Response(feed('a.us'), 200);
      }

      await http.runWithClient(() async {
        // Update EPG Now, still downloading when the hourly tick comes.
        final first = service.refreshAll();
        while (requests == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(service.isLoading, isTrue);
        expect(await service.autoRefreshTick(), isFalse);
        gate.complete();
        await first;
        expect(service.lastUpdated, isNotNull);
        // Ten minutes after it started: skipped.
        expect(
            await service.autoRefreshTick(
                now: DateTime.now().add(const Duration(minutes: 10))),
            isFalse);
        expect(requests, 1, reason: 'one download, not three');
        // 50 minutes after: the hourly update runs.
        expect(
            await service.autoRefreshTick(
                now: DateTime.now().add(const Duration(minutes: 50))),
            isTrue);
        expect(requests, 2);
      }, () => MockClient(answer));
      service.dispose();
    });

    test("a failed update doesn't hold the next tick back; retries stay",
        () async {
      final service = await hourly(sources);
      var requests = 0;
      await http.runWithClient(() async {
        await service.refreshAll();
        expect(service.lastUpdated, isNull);
        expect(service.debugRetryUrls, {url},
            reason: 'the failed guide keeps its own retry');
        expect(
            await service.autoRefreshTick(
                now: DateTime.now().add(const Duration(minutes: 10))),
            isTrue);
        expect(requests, 2);
      },
          () => MockClient((_) async {
                requests++;
                return http.Response('down', 500);
              }));
      service.dispose();
    });
  });

  // LOG-63BD76: Search reads the title list an update leaves behind.
  test('an update remakes the title list Search reads', () async {
    final service = await hourly([
      (url: 'http://one/x.xml', knownChannelIds: const <String>{}),
    ]);
    await http.runWithClient(service.refreshAll,
        () => MockClient((r) async => http.Response(feed('a.us'), 200)));
    final titles = [
      for (final r
          in await db.rawQuery('SELECT title FROM title_list ORDER BY title'))
        r['title']
    ];
    expect(titles, ['a.us -1', 'a.us 0', 'a.us 1', 'a.us 2']);
    expect(epgDb.titleListReady, isTrue);
    expect((await service.searchProgrammes('a.us 2')).single.title, 'a.us 2');
    service.dispose();
  });

  group('updating cue state', () {
    test('which guide an update is on, then nothing', () async {
      final service = await hourly([
        (url: 'http://one/x.xml', knownChannelIds: const <String>{}),
        (url: 'http://two/x.xml', knownChannelIds: const <String>{}),
      ]);
      final seen = <GuideUpdateProgress?>[];
      service.updating.addListener(() => seen.add(service.updating.value));
      await http.runWithClient(
          service.refreshAll,
          () => MockClient((r) async =>
              http.Response(feed(r.url.host == 'one' ? 'a.us' : 'b.us'), 200)));
      expect(seen, [
        (guide: 0, guides: 0),
        (guide: 1, guides: 2),
        (guide: 2, guides: 2),
        null,
      ]);
      expect(service.isLoading, isFalse);
      service.dispose();
    });

    // Owner, 2026-12-03: the cue and "Loading guide…" are for full
    // updates; one failed guide tried again stays quiet.
    test('the retry of a failed guide shows no cue', () async {
      final service = await hourly([
        (url: 'http://one/x.xml', knownChannelIds: const <String>{}),
        (url: 'http://two/x.xml', knownChannelIds: const <String>{}),
      ]);
      var twoUp = false;
      await http.runWithClient(
          service.refreshAll,
          () => MockClient((r) async => r.url.host == 'two' && !twoUp
              ? http.Response('down', 500)
              : http.Response(feed('a.us'), 200)));
      expect(service.debugRetryUrls, {'http://two/x.xml'});

      final seen = <GuideUpdateProgress?>[];
      final loadingSeen = <bool>[];
      service.updating.addListener(() => seen.add(service.updating.value));
      service.loadingGuide
          .addListener(() => loadingSeen.add(service.loadingGuide.value));
      final gate = Completer<void>();
      var asked = false;
      twoUp = true;
      await http.runWithClient(() async {
        final retry = service.debugRunRetry();
        while (!asked) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(service.isLoading, isTrue, reason: 'the retry is running');
        expect(service.updating.value, isNull);
        expect(service.guideLoading, isFalse);
        gate.complete();
        await retry;
      },
          () => MockClient((r) async {
                asked = true;
                await gate.future;
                return http.Response(feed('b.us'), 200);
              }));
      expect(service.debugRetryUrls, isEmpty, reason: 'the retry loaded');
      expect(seen, isEmpty);
      expect(loadingSeen, isEmpty);
      service.dispose();
    });

    test('guideLoading: only while an update runs or the first one is due',
        () async {
      final service = EpgService(await storage(), database: epgDb);
      expect(service.guideLoading, isFalse);
      final gate = Completer<void>();
      var asked = false;
      service
        ..startAutoRefresh(
            60, () => [(url: 'http://one/x.xml', knownChannelIds: const {})])
        ..stopAutoRefresh();
      expect(service.guideLoading, isTrue,
          reason: 'no update ever: the first one is about to start');
      await http.runWithClient(() async {
        final run = service.refreshAll();
        while (!asked) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(service.guideLoading, isTrue);
        gate.complete();
        await run;
      },
          () => MockClient((_) async {
                asked = true;
                await gate.future;
                return http.Response('down', 500);
              }));
      expect(service.lastUpdated, isNull);
      expect(service.guideLoading, isFalse,
          reason: 'the first update failed: back to "No program data"');
      service.dispose();
    });

    test('a playlist without any guide is never "Loading"', () async {
      final service = EpgService(await storage(), database: epgDb)
        ..startAutoRefresh(60, () => const [])
        ..stopAutoRefresh();
      expect(service.guideLoading, isTrue);
      expect(await service.autoRefreshTick(), isTrue);
      expect(service.guideLoading, isFalse);
      service.dispose();
    });
  });
}
