// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// Run manually: flutter test test/benchmarks/title_list_benchmark.dart
// Search's programmes on a big guide, keystroke by keystroke: the title list
// (one row per title, remade after each guide update) against the LIKE
// sieve over the window's programmes. LOG-63BD76 (owner's work Fire Stick,
// 2026-12-08): one sieve keystroke took 26 s on ~200k programmes. PC timings;
// a Fire Stick ran this guide's queries ~40-400x slower (see the dev-notes).
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  'Weather',
  'Cooking',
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
  'Champions',
  'League',
  'Basketball',
  'Tennis',
  'Golf',
  'Racing',
  'Classic',
  'Movie',
  'Spider-Man',
  'Kitchen',
  'Island',
  'Love',
  'Survivor',
  'Hunters',
];

void main() {
  for (final (channels, perChannel) in [(6092, 40), (6092, 118)]) {
    test('title list vs sieve, ~${channels * perChannel ~/ 1000}k programmes',
        () async {
      sqfliteFfiInit();
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final dir = await Directory.systemTemp.createTemp('vesper_title_bench');
      final db = await databaseFactoryFfiNoIsolate
          .openDatabase('${dir.path}/guide.db');
      await db.rawQuery('PRAGMA journal_mode=WAL');
      await EpgDatabase.createSchema(db);
      // A guide from before the title list: its index made after the fill,
      // as the background build would.
      await db.execute('DROP INDEX idx_programme_title');
      final r = math.Random(9);
      // ~40k distinct titles: series names that repeat, a few with numbers.
      final pool = [
        for (var i = 0; i < 40000; i++)
          [
            for (var w = 0; w < 1 + r.nextInt(3); w++)
              _words[r.nextInt(_words.length)],
            if (i % 3 == 0) '${i ~/ 3}',
          ].join(' ')
      ];
      final now = DateTime.now().millisecondsSinceEpoch;
      const span = 8 * 24 * _hour;
      var rows = 0;
      for (var c = 0; c < channels; c += 100) {
        final batch = db.batch();
        for (var ch = c; ch < math.min(c + 100, channels); ch++) {
          final len = span ~/ perChannel;
          for (var i = 0; i < perChannel; i++) {
            final at = now - 24 * _hour + i * len;
            batch.insert('programme', {
              'channel_id': 'ch$ch',
              'start': at,
              'stop': at + len,
              'title': pool[r.nextInt(pool.length)],
              'descr': 'A line about it.',
              'source_url': 'g',
              'gen': 1,
            });
            rows++;
          }
        }
        await batch.commit(noResult: true);
      }
      final guide = EpgDatabase(database: db);
      final epg = EpgService(storage, database: guide);
      const queries = [
        'hoc',
        'hockey',
        'hockey night',
        'telematin',
        'новини',
        'spiderman',
        'xyzzy'
      ];

      Future<String> type([EpgService? via]) async {
        final out = <String>[];
        for (final q in queries) {
          final w = Stopwatch()..start();
          final n = (await (via ?? epg).searchProgrammes(q)).length;
          out.add('"$q" ${w.elapsedMilliseconds} ms ($n)');
        }
        return out.join(', ');
      }

      final w = Stopwatch()..start();
      await guide.buildSearchIndex();
      final build = w.elapsedMilliseconds;
      final count = (await db.rawQuery('SELECT COUNT(*) AS n FROM title_list'))
          .single['n'];
      // An update that brought 200 new titles: only those come into Dart.
      final add = db.batch();
      for (var i = 0; i < 200; i++) {
        add.insert('programme', {
          'channel_id': 'new$i',
          'start': now + i,
          'stop': now + _hour + i,
          'title': 'Brand new title $i',
          'source_url': 'g',
          'gen': 2,
        });
      }
      await add.commit(noResult: true);
      final w2 = Stopwatch()..start();
      await guide.rebuildTitleList();
      final rebuild = w2.elapsedMilliseconds;
      final listed = await type();
      await db.delete('title_list');
      final sieve =
          await type(EpgService(storage, database: EpgDatabase(database: db)));
      // ignore: avoid_print
      print('$rows programmes, $count titles: title index + list built '
          'in $build ms (the list after an update with 200 new titles: $rebuild ms)\n'
          '  title list: $listed\n'
          '  sieve, 48 h: $sieve');
      await db.close();
      await dir.delete(recursive: true);
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
