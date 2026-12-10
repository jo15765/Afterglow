// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
//
// Run manually: flutter test test/benchmarks/catalog_rank_benchmark.dart
// Search's movies on a catalog like the owner's (184k movies): the ranked
// search (candidates off the index, best first, then the rows of the best)
// against the old first-200-in-catalog-order. PC timings.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _words = [
  'War', 'Love', 'Night', 'Dark', 'Star', 'King', 'Dead', 'City', 'Lost',
  'Home', 'Award', 'Forward', 'Warrior', 'Swat', 'Watch', 'Takes', 'Escape',
  'Civil', 'Impossible', 'Story', 'Man', 'Spider', 'Girl', 'House', 'Black',
];
const _tags = ['', '', '', '4K: ', 'SUB: ', 'EN - ', 'MULTI | '];

void main() {
  test('ranked search on 184k movies', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('vesper_rank_bench');
    final catalog = CatalogDatabase(databasePath: '${dir.path}/c.db');
    final r = math.Random(4);
    for (var c = 0; c < 184; c++) {
      await catalog.upsertVodCategory('p', 'Cat $c', [
        for (var i = 0; i < 1000; i++)
          Channel(
              id: 'p::xt_vod_${c * 1000 + i}',
              rawId: 'xt_vod_${c * 1000 + i}',
              playlistId: 'p',
              name: _tags[r.nextInt(_tags.length)] +
                  [
                    for (var w = 0; w < 1 + r.nextInt(3); w++)
                      _words[r.nextInt(_words.length)]
                  ].join(' ') +
                  (r.nextBool() ? ' (${1950 + r.nextInt(75)})' : ''),
              group: 'Cat $c',
              url: 'https://example.test/$i',
              onDemand: true)
      ]);
    }
    await catalog.buildSearchIndexes();
    for (final q in ['war', 'swat', 'spider man', 'xyzzy']) {
      final w = Stopwatch()..start();
      final found = await catalog.searchVod(q, ['p']);
      // ignore: avoid_print
      print('"$q": ${found.length} in ${w.elapsedMilliseconds} ms, first: '
          '${found.take(3).map((c) => c.name).join(' | ')}');
    }
    await catalog.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)));
}
