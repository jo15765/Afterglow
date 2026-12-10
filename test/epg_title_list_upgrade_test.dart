import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('two remakes at once both go through', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    final guide = EpgDatabase(database: db);
    await db.insert('programme', {
      'channel_id': 'a',
      'start': 0,
      'stop': 1000,
      'title': 'News',
      'source_url': 's',
      'gen': 1,
    });
    final lines = <String>[];
    final print = debugPrint;
    debugPrint = (m, {wrapWidth}) => lines.add(m ?? '');
    addTearDown(() => debugPrint = print);
    await Future.wait([guide.rebuildTitleList(), guide.rebuildTitleList()]);
    expect(lines.where((l) => l.contains('not made')), isEmpty);
    expect(await guide.titlesFromList(['news'], 'news', 0), ['News']);
    await db.close();
  });

  // A guide saved before the title list has no `title_list` table. Asking it
  // there looked like a broken read connection: [EpgDatabase] dropped that
  // connection for the whole run, and guide reads queued behind the updates.
  test('a guide from before the title list keeps its read connection',
      () async {
    final dir = await Directory.systemTemp.createTemp('vtv_titles_');
    final path = '${dir.path}/guide.db';
    final main = await databaseFactoryFfi.openDatabase(path);
    await main.rawQuery('PRAGMA journal_mode=WAL');
    await EpgDatabase.createSchema(main);
    await main.execute('DROP INDEX idx_programme_title');
    await main.execute('DROP TABLE title_list');
    final reader = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
    final guide = EpgDatabase(database: main)..debugReader = reader;

    expect(await guide.checkTitleList(), isFalse);
    expect(guide.debugReaderOff, isFalse);

    // Built later, the same run sees it.
    await main.insert('programme', {
      'channel_id': 'a',
      'start': 0,
      'stop': 1000,
      'title': 'News',
      'source_url': 's',
      'gen': 1,
    });
    await guide.rebuildTitleList();
    expect(await guide.checkTitleList(), isTrue);
    expect(await guide.titlesFromList(['news'], 'news', 0), ['News']);
    expect(guide.debugReaderOff, isFalse);

    await reader.close();
    await main.close();
    await dir.delete(recursive: true);
  });
}
