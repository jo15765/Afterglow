// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// Run manually: flutter test test/benchmarks/epg_slice_benchmark.dart
// The launch's / 15-minute "on in the next hours" slice
// (EpgDatabase.programmesBetween) on a guide like the owner's work Fire
// Stick (LOG-XDMFCK, 2026-12-08: 6,092 channels, 239k programmes, `epg
// soon` 20.7 s at launch and 7-14 s every 15 minutes). PC timings: compare
// the ways, never a substitute for the box's Send log.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _hour = 3600 * 1000;

void main() {
  test('the next hours slice on a 6k-channel guide', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('vesper_slice_bench');
    final db = await databaseFactoryFfiNoIsolate
        .openDatabase('${dir.path}/guide.db');
    await db.rawQuery('PRAGMA journal_mode=WAL');
    await EpgDatabase.createSchema(db);
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = math.Random(5);
    var rows = 0;
    for (var c = 0; c < 6092; c += 100) {
      final batch = db.batch();
      for (var ch = c; ch < math.min(c + 100, 6092); ch++) {
        // ~40 programmes a channel: 1 day back, 7 days ahead, 1-6 h long.
        var at = now - 24 * _hour + r.nextInt(_hour);
        while (at < now + 7 * 24 * _hour) {
          final len = (1 + r.nextInt(6)) * _hour;
          batch.insert('programme', {
            'channel_id': 'ch$ch',
            'start': at,
            'stop': at + len,
            'title': 'Programme ${r.nextInt(5000)}',
            'descr': 'A description of this programme, a line or two long.',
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
    print('guide: $rows programmes, 6092 channels');
    final guide = EpgDatabase(database: db);
    {
      final to = now + 4 * _hour, maxStop = to + 48 * _hour;
      Future<int> q(String label, String sql, List<Object?> args) async {
        final plan = await db.rawQuery('EXPLAIN QUERY PLAN $sql', args);
        final w = Stopwatch()..start();
        final rows = await db.rawQuery(sql, args);
        // ignore: avoid_print
        print('$label: ${rows.length} rows ${w.elapsedMilliseconds} ms | '
            '${plan.map((r) => r['detail']).join(' / ')}');
        return rows.length;
      }
      const cols = 'channel_id, start, stop, title, '
          'CASE WHEN start <= ? THEN descr END AS descr';
      await q('one query, no paging',
          'SELECT $cols FROM programme WHERE stop > ? AND stop < ? AND start < ? '
              'ORDER BY stop, start, channel_id',
          [now, now, maxStop, to]);
      await q('keys only (covering)',
          'SELECT channel_id, start FROM programme WHERE stop > ? AND stop < ? '
              'AND start < ?',
          [now, maxStop, to]);
      await q('count window entries',
          'SELECT count(*) FROM programme WHERE stop > ? AND stop < ?',
          [now, maxStop]);
      await q('index only: keys + title',
          'SELECT channel_id, start, stop, title FROM programme '
              'WHERE stop > ? AND stop < ? AND start < ?',
          [now, maxStop, to]);
      await q('descr for on-now, table order',
          'SELECT p.channel_id, p.start, p.descr FROM (SELECT channel_id, start '
              'FROM programme WHERE stop > ? AND stop < ? AND start <= ?) k '
              'JOIN programme p ON p.channel_id = k.channel_id AND '
              'p.start = k.start ORDER BY p.channel_id, p.start',
          [now, maxStop, now]);
      await q('descr for on-now, keys sorted first',
          'SELECT p.channel_id, p.start, p.descr FROM (SELECT channel_id, start '
              'FROM programme WHERE stop > ? AND stop < ? AND start <= ? '
              'ORDER BY channel_id, start) k '
              'JOIN programme p ON p.channel_id = k.channel_id AND '
              'p.start = k.start',
          [now, maxStop, now]);
      await q('descr for on-now, keys sorted, stop < now+12h',
          'SELECT p.channel_id, p.start, p.descr FROM (SELECT channel_id, start '
              'FROM programme WHERE stop > ? AND stop < ? AND start <= ? '
              'ORDER BY channel_id, start) k '
              'JOIN programme p ON p.channel_id = k.channel_id AND '
              'p.start = k.start',
          [now, now + 12 * _hour, now]);
      await q('descr for on-now, plain',
          'SELECT channel_id, start, descr FROM programme '
              'WHERE stop > ? AND stop < ? AND start <= ?',
          [now, maxStop, now]);
      // A later page as the code asks it.
      final mid = await db.rawQuery(
          'SELECT stop, start, channel_id FROM programme WHERE stop > ? AND '
          'stop < ? AND start < ? ORDER BY stop, start, channel_id '
          'LIMIT 1 OFFSET 9000',
          [now, maxStop, to]);
      final m = mid.single;
      await q('page 4, as now (OR keyset)',
          'SELECT $cols FROM programme WHERE stop > ? AND stop < ? AND start < ? '
              'AND (stop > ? OR (stop = ? AND (start > ? OR (start = ? AND '
              'channel_id > ?)))) ORDER BY stop, start, channel_id LIMIT 3000',
          [now, now, maxStop, to, m['stop'], m['stop'], m['start'],
              m['start'], m['channel_id']]);
      await q('page 4, + stop >= last',
          'SELECT $cols FROM programme WHERE stop > ? AND stop >= ? AND stop < ? '
              'AND start < ? AND (stop > ? OR (stop = ? AND (start > ? OR '
              '(start = ? AND channel_id > ?)))) '
              'ORDER BY stop, start, channel_id LIMIT 3000',
          [now, now, m['stop'], maxStop, to, m['stop'], m['stop'],
              m['start'], m['start'], m['channel_id']]);
    }
    for (var i = 0; i < 3; i++) {
      final w = Stopwatch()..start();
      final slice = await guide.programmesBetween(now, now + 4 * _hour);
      final n = slice.values.fold<int>(0, (a, l) => a + l.length);
      // ignore: avoid_print
      print('programmesBetween(now, +4 h): ${slice.length} channels, $n '
          'programmes in ${w.elapsedMilliseconds} ms');
    }
    await db.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)));
}
