// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/programme_search.dart';
import 'package:nox_iptv/utils/title_search.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _hour = 3600 * 1000;

final _words = [
  'Hockey',
  'Night',
  'Canada',
  'News',
  'Morning',
  'Live',
  'World',
  'Cup',
  'Football',
  'Soccer',
  'Weather',
  'Cooking',
  'Kitchen',
  'Detective',
  'Murder',
  'Mystery',
  'Wild',
  'Planet',
  'Ocean',
  'Travel',
  'Market',
  'Business',
  'Report',
  'Sports',
  'Centre',
  'Tonight',
  'Show',
  'Family',
  'Comedy',
  'Drama',
  'Doctor',
  'Hospital',
  'Police',
  'Garden',
  'House',
  'Télématin',
  'Journal',
  'Météo',
  'Fútbol',
  'Noticias',
  'НОВИНИ',
  'Спорт',
  'Ειδήσεις',
  'Tagesschau',
  'Straße',
  'Champions',
  'League',
  'Basketball',
  'Baseball',
  'Tennis',
  'Golf',
  'Racing',
  'Formula',
  'Classic',
  'Movie',
];

String _title(math.Random r) {
  final n = 1 + r.nextInt(3);
  final words = [for (var i = 0; i < n; i++) _words[r.nextInt(_words.length)]];

  if (r.nextInt(3) == 0) words.add('${r.nextInt(400)}');
  return words.join(' ');
}

Future<void> _fill(Database db, int channels, int nowMs) async {
  final r = math.Random(7);
  var rows = 0;
  for (var c = 0; c < channels; c += 50) {
    final batch = db.batch();
    for (var ch = c; ch < math.min(c + 50, channels); ch++) {
      var at = nowMs - 24 * _hour;
      while (at < nowMs + 7 * 24 * _hour) {
        final len = (30 + r.nextInt(4) * 15) * 60 * 1000;
        batch.insert('programme', {
          'channel_id': 'ch$ch',
          'start': at,
          'stop': at + len,
          'title': _title(r),
          'descr': 'A programme',
          'source_url': 'g',
          'gen': 1,
        });
        at += len;
        rows++;
      }
    }
    await batch.commit(noResult: true);
  }
  // ignore: avoid_print
  print('guide: $rows programmes, $channels channels');
}

Future<Database> _open(String path) async {
  final db = await databaseFactoryFfiNoIsolate.openDatabase(path);
  await db.rawQuery('PRAGMA journal_mode=WAL');
  await db.rawQuery('PRAGMA synchronous=NORMAL');
  return db;
}

Future<void> _writer((String, int, SendPort) args) async {
  final (path, batches, port) = args;
  sqfliteFfiInit();
  final db = await _open(path);
  final r = math.Random(9);
  final times = <int>[];
  for (var b = 0; b < batches; b++) {
    final w = Stopwatch()..start();
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var i = 0; i < 1000; i++) {
        batch.insert(
            'programme',
            {
              'channel_id': 'w$b',
              'start': i * 60000,
              'stop': i * 60000 + 60000,
              'title': _title(r),
              'descr': null,
              'source_url': 'w',
              'gen': 2,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
    times.add(w.elapsedMilliseconds);
  }
  await db.close();
  port.send(times);
}

String _stats(List<int> ms) {
  final s = [...ms]..sort();
  return 'median ${s[s.length ~/ 2]} ms, max ${s.last} ms';
}

void main() {
  test('programme search on a big guide', () async {
    sqfliteFfiInit();
    final scale =
        double.tryParse(Platform.environment['BENCH_SCALE'] ?? '') ?? 1;
    final dir = await Directory.systemTemp.createTemp('vesper_epg_bench');
    final path = '${dir.path}/guide.db';
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = await _open(path);

    await EpgDatabase.createSchema(db);
    await db.execute('DROP INDEX idx_programme_stop_start_title');
    await db.execute(
        'CREATE INDEX idx_programme_stop_start ON programme(stop, start)');
    await _fill(db, (2800 * scale).round(), now);
    final guide = EpgDatabase(database: db);
    const queries = [
      'hoc', 'hock', 'hockey', 'hockey night', 'news', 'telematin',
      'новини', 'meteo', 'xyzzy',
    ];

    Future<void> keystrokes(String label) async {
      for (final days in [1, 2, 7]) {
        final until = now + days * 24 * _hour;
        final old = Stopwatch()..start();
        final all = await db.rawQuery(
            'SELECT DISTINCT title FROM programme WHERE stop > ? AND start < ?',
            [now, until]);
        final prepared =
            prepareProgrammeTitles([for (final r in all) r['title'] as String]);
        // ignore: avoid_print
        print('$label, $days d window: the old read at each Search open: '
            '${prepared.length} titles in ${old.elapsedMilliseconds} ms');
        for (final q in queries) {
          final w = Stopwatch()..start();
          final search = TitleSearch(q);
          final titles = {
            ...await guide.titlesMatching(
                programmeSievePatterns(search, starts: true), now, until,
                limit: 500),
            ...await guide.titlesMatching(
                programmeSievePatterns(search), now, until),
          }.toList();
          final sieveMs = w.elapsedMilliseconds;
          final picked =
              rankProgrammeTitles(search, prepareProgrammeTitles(titles));
          final rankMs = w.elapsedMilliseconds - sieveMs;
          final rows = await guide.programmesTitled(picked, now, until);
          final ms = w.elapsedMilliseconds;
          if (q == 'hockey') {
            final marks = List.filled(picked.length, '?').join(',');
            final plan = await db.rawQuery(
                'EXPLAIN QUERY PLAN SELECT channel_id, start FROM programme '
                'WHERE stop > ? AND start < ? AND title '
                'IN ($marks) ORDER BY start, channel_id LIMIT ?',
                [now, until, ...picked, 300]);
            // ignore: avoid_print
            print('  sieve $sieveMs ms, rank $rankMs ms, airings '
                '${ms - sieveMs - rankMs} ms | '
                '${plan.map((r) => r['detail']).join(' / ')}');
          }
          final missed = rankProgrammeTitles(search, prepared)
              .toSet()
              .difference(picked.toSet())
              .length;
          // ignore: avoid_print
          print('  "$q": ${titles.length} sieved, ${picked.length} kept, '
              '${rows.length} airings, $ms ms'
              '${missed > 0 ? ' ($missed of the old 60 best titles not '
                  'among these)' : ''}');
        }
      }
    }

    Future<void> update(String label, {required bool searching}) async {
      final port = ReceivePort();
      await Isolate.spawn(_writer, (path, 40, port.sendPort));
      final done = port.first;
      final reads = <int>[];
      var finished = false;
      unawaited(done.then((_) => finished = true));
      while (searching && !finished) {
        final w = Stopwatch()..start();
        await guide.titlesMatching(
            programmeSievePatterns(TitleSearch('hockey')),
            now,
            now + 24 * _hour);
        reads.add(w.elapsedMilliseconds);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      final times = (await done) as List<int>;
      // ignore: avoid_print
      print('$label: update batches (1000 rows) ${_stats(times)}'
          '${reads.isEmpty ? '' : '; ${reads.length} searches meanwhile, '
              '${_stats(reads)}'}');
    }

    await keystrokes('Without the search index');
    await update('Without the index, nobody typing', searching: false);
    await update('Without the index, typing', searching: true);
    final build = Stopwatch()..start();
    await guide.buildSearchIndex();
    // ignore: avoid_print
    print('buildSearchIndex: ${build.elapsedMilliseconds} ms');
    await keystrokes('With the search index');
    await update('With the index, nobody typing', searching: false);
    await update('With the index, typing', searching: true);
    await db.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 30)));
}

void unawaited(Future<void> f) {}
