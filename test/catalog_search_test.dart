import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/utils/title_search.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory temp;
  late String path;
  late CatalogDatabase catalog;
  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper-search-');
    path = '${temp.path}/catalog.db';
    catalog = CatalogDatabase(databasePath: path);
  });
  tearDown(() async {
    await catalog.close();
    expect(
        temp.absolute.path,
        startsWith(
            '${Directory.systemTemp.absolute.path}${Platform.pathSeparator}vesper-search-'));
    await temp.delete(recursive: true);
  });

  Channel movie(String id, String name, {String playlist = 'p'}) => Channel(
      id: '$playlist::$id',
      rawId: id,
      playlistId: playlist,
      name: name,
      group: 'Movies',
      url: 'https://example.test/film',
      onDemand: true);

  test(
      'entire SQLite movie/series catalog shares separator and accent matching',
      () async {
    await catalog.upsertVodCategory('p', 'Movies', [
      movie('1', 'Spider-Man: Homecoming'),
      movie('2', 'The Amazing Spider Man'),
      movie('3', 'Élite'),
      movie('4', 'Αθήνα')
    ]);
    await catalog.upsertVodCategory(
        'disabled', 'Movies', [movie('5', 'Spider-Man', playlist: 'disabled')]);
    await catalog.upsertSeriesCategory('p', 'Shows', [
      XtreamSeries(
          seriesId: 1,
          playlistId: 'p',
          name: 'Spider-Man: The Animated Series',
          categoryId: 'Shows')
    ]);
    for (final query in ['spiderman', 'spider man', 'Spider-Man']) {
      expect((await catalog.searchVod(query, ['p'])).map((m) => m.rawId),
          ['1', '2']);
      expect((await catalog.searchSeries(query, ['p'])).single.seriesId, 1);
    }
    expect((await catalog.searchVod('homecoming spider', ['p'])).single.rawId,
        '1');
    expect((await catalog.searchVod('elite', ['p'])).single.rawId, '3');
    expect((await catalog.searchVod('αθηνα', ['p'])).single.rawId, '4');
    expect(await catalog.searchVod('spiderman', []), isEmpty);
    expect((await catalog.searchVod('spiderman', ['p'], limit: 1)).length, 1);
    expect(await catalog.searchVod('%_', ['p']), isEmpty);
  });

  test(
      'v8 upgrade preserves cached titles and backfills beyond multiple batches',
      () async {
    final legacy = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 8,
            onCreate: (db, version) async {
              await db.execute(
                  'CREATE TABLE vod_channels (id TEXT PRIMARY KEY, playlist_id TEXT, '
                  'category_name TEXT, name TEXT, url TEXT, is_favorite INTEGER DEFAULT 0)');
              await db.execute(
                  'CREATE TABLE series_items (id TEXT PRIMARY KEY, series_id INTEGER, '
                  'playlist_id TEXT, category_name TEXT, name TEXT, is_favorite INTEGER DEFAULT 0)');
            }));
    final batch = legacy.batch();
    for (var i = 0; i < 1201; i++) {
      batch.insert('vod_channels', {
        'id': 'p::$i',
        'playlist_id': 'p',
        'category_name': 'Movies',
        'name': i == 1200 ? 'Spider-Man: Homecoming' : 'Other $i',
        'url': 'https://example.test/film'
      });
    }
    batch.insert('series_items', {
      'id': 'p::7',
      'series_id': 7,
      'playlist_id': 'p',
      'category_name': 'Shows',
      'name': 'Élite'
    });
    await batch.commit(noResult: true);
    await legacy.close();
    expect((await catalog.searchVod('spiderman', ['p'])).single.rawId, '1200');
    expect((await catalog.searchSeries('elite', ['p'])).single.seriesId, 7);
    final db = await databaseFactoryFfi.openDatabase(path);
    expect(
        (await db.rawQuery('SELECT COUNT(*) AS n FROM vod_channels'))
            .single['n'],
        1201);
    expect(
        (await db
                .rawQuery("SELECT name FROM vod_channels WHERE id = 'p::1200'"))
            .single['name'],
        'Spider-Man: Homecoming');
    // 11: tmdb_checked (TMDB lookups remembered, 2026-11-26).
    // 12: provider_year (the provider list's own year, 2026-12-08).
    expect(await db.getVersion(), 12);
    final columns = await db.rawQuery('PRAGMA table_info(series_items)');
    expect(columns.map((c) => c['name']), contains('provider_year'));
  });

  test('catalog replacement refreshes normalized keys with the real title',
      () async {
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Spider-Man')]);
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Batman')]);
    expect(await catalog.searchVod('spiderman', ['p']), isEmpty);
    expect((await catalog.searchVod('batman', ['p'])).single.name, 'Batman');
  });

  Channel film(String id, String name,
          {required String category, String playlist = 'p'}) =>
      Channel(
          id: '$playlist::$id',
          rawId: id,
          playlistId: playlist,
          name: name,
          group: category,
          url: 'https://example.test/$id',
          onDemand: true);

  test('equal matches: the shorter name, then catalog order, to the limit',
      () async {
    await catalog.upsertVodCategory('q', 'Action',
        [film('1', 'War Zulu', category: 'Action', playlist: 'q')]);
    await catalog.upsertVodCategory(
        'p', 'Drama', [film('2', 'War Yankee', category: 'Drama')]);
    await catalog.upsertVodCategory('p', 'Action', [
      film('3', 'War Zebra', category: 'Action'),
      film('4', 'Peace', category: 'Action'),
      film('5', 'War Alpha', category: 'Action'),
    ]);
    Future<List<String>> names(int limit) async => [
          for (final c
              in await catalog.searchVod('war', ['p', 'q'], limit: limit))
            c.name
        ];
    expect(
        await names(200), ['War Zulu', 'War Zebra', 'War Alpha', 'War Yankee']);
    expect(await names(3), ['War Zulu', 'War Zebra', 'War Alpha']);
    expect((await catalog.searchVod('war', ['q'])).single.url,
        'https://example.test/1');
  });

  test('search picks its titles off the index alone, and only it uses it',
      () async {
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Spider-Man')]);
    await catalog.buildSearchIndexes();
    final db = await databaseFactoryFfi.openDatabase(path);
    Future<String> plan(String sql, List<Object?> args) async => [
          for (final row in await db.rawQuery('EXPLAIN QUERY PLAN $sql', args))
            row['detail']
        ].join(' | ');
    for (final (table, index) in [
      ('vod_channels', 'idx_vod_search'),
      ('series_items', 'idx_series_search'),
    ]) {
      final search = await plan(
          CatalogDatabase.searchCandidatesSql(table, words: 2, playlists: 2),
          ['spider', 'man', 'p', 'q', 'spiderman', 200]);
      expect(search, contains('USING COVERING INDEX $index'));
      // Browse rows keep their order: no other query may take the index.
      for (final other in [
        'SELECT * FROM $table WHERE playlist_id = ?',
        'SELECT * FROM $table WHERE playlist_id = ? AND category_name = ?',
      ]) {
        final p =
            await plan(other, List.filled('?'.allMatches(other).length, 'p'));
        expect(p, isNot(contains(index)), reason: other);
      }
    }
  });

  // cillfog (Discord, 2026-12-08): "War" in TV Shows gave 200 hits in
  // catalog order; "WAR" wasn't in the first 150. "Swat" found "...takes
  // watch" first. Ranked before the cut now.
  test('the title itself first, then what starts with it, words before parts',
      () async {
    await catalog.upsertVodCategory('p', 'Docs', [
      for (var i = 0; i < 300; i++)
        film('d$i', '4K: Impossible Escapes: Civil War $i', category: 'Docs'),
      film('h', 'Halo 4: Forward Unto Dawn', category: 'Docs'),
      film('o', 'Award Night', category: 'Docs'),
    ]);
    await catalog.upsertVodCategory('p', 'Films', [
      film('w', 'WAR', category: 'Films'),
      film('k', '4K: War (1983)', category: 'Films'),
      film('g', 'War Games', category: 'Films'),
      film('t', 'The Night Shift takes watch', category: 'Films'),
      film('s', 'S.W.A.T. (2017)', category: 'Films'),
    ]);
    await catalog.buildSearchIndexes();
    Future<List<String>> names(String q, {int limit = 200}) async => [
          for (final c in await catalog.searchVod(q, ['p'], limit: limit))
            c.name
        ];
    final war = await names('war', limit: 150);
    expect(war.take(3), ['WAR', '4K: War (1983)', 'War Games']);
    // A whole word before one inside another word.
    expect(war.indexOf('4K: Impossible Escapes: Civil War 0'),
        lessThan(war.indexOf('Award Night').let((i) => i < 0 ? 999 : i)));
    final swat = await names('swat');
    expect(swat.first, 'S.W.A.T. (2017)');
    expect(swat.last, 'The Night Shift takes watch');
  });

  // The index is in name order: a plain cut at 5000 kept "Award..." and
  // lost "WAR" and "War Games" behind it.
  test('a word in thousands of names still finds the title itself', () async {
    await catalog.upsertVodCategory('p', 'Films', [
      for (var i = 0; i < 5200; i++)
        film('a$i', 'Award Ceremony Number $i', category: 'Films'),
      film('g', 'War Games', category: 'Films'),
      film('w', 'WAR', category: 'Films'),
      film('k', 'MULTI | War (1983)', category: 'Films'),
    ]);
    await catalog.buildSearchIndexes();
    final found = await catalog.searchVod('war', ['p']);
    expect([for (final c in found.take(3)) c.name],
        ['WAR', 'MULTI | War (1983)', 'War Games']);
  });

  test('a word that only ends like the query is not the title', () async {
    await catalog.upsertVodCategory('p', 'Films', [
      film('s', 'Subway', category: 'Films'),
      film('t', 'The Way', category: 'Films'),
    ]);
    final found = await catalog.searchVod('way', ['p']);
    expect([for (final c in found) c.name], ['The Way', 'Subway']);
  });

  test('a search tier per name key', () {
    int tier(String name, String q) =>
        CatalogDatabase.searchTier(TitleSearch.key(name), TitleSearch(q));
    expect(tier('WAR', 'war'), 0);
    expect(tier('4K: War (1983)', 'war'), 0);
    expect(tier('SUB - War', 'war'), 0);
    expect(tier('War Games', 'war'), 1);
    expect(tier('Civil War', 'war'), 2);
    expect(tier('Award', 'war'), 2);
    // A title that only looks like a tag stays itself.
    expect(tier('Entourage', 'tourage'), 2);
  });

  Future<Set<Object?>> searchIndexes() async {
    final db = await databaseFactoryFfi.openDatabase(path);
    return {
      for (final r in await db.rawQuery("SELECT name FROM sqlite_master "
          "WHERE type = 'index' AND name LIKE '%_search'"))
        r['name']
    };
  }

  const both = {'idx_vod_search', 'idx_series_search'};

  // LOG-XDMFCK (2026-12-08): a first search 40 s after a launch built them
  // on top of the launch's work. Only main.dart's idle timer builds them.
  test('opening and searching make no search index; the timer does', () async {
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Spider-Man')]);
    expect(await searchIndexes(), isEmpty, reason: 'not at open');
    expect(await catalog.searchVod('spider', ['p']), hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await searchIndexes(), isEmpty, reason: 'not from a search');
    await catalog.buildSearchIndexes();
    expect(await searchIndexes(), both);
    expect(await catalog.searchVod('spider', ['p']), hasLength(1));
  });

  test('a big write pass drops the indexes; the last pass to end makes them',
      () async {
    catalog.bulkWriteRows = 3;
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Spider-Man')]);
    await catalog.buildSearchIndexes();
    await catalog.beginBulkWrite();
    await catalog.beginBulkWrite();
    await catalog.upsertVodCategory('p', 'A', [movie('2', 'Heat')]);
    expect(await searchIndexes(), both, reason: 'not a lot yet');
    await catalog.upsertVodCategory(
        'p', 'B', [movie('3', 'Alien'), movie('4', 'Aliens')]);
    expect(await searchIndexes(), isEmpty);
    expect(await catalog.searchVod('alien', ['p']), hasLength(2),
        reason: 'search goes on without them');
    await catalog.buildSearchIndexes();
    expect(await searchIndexes(), isEmpty, reason: 'not during a pass');
    await catalog.endBulkWrite();
    expect(await searchIndexes(), isEmpty, reason: 'one pass still open');
    await catalog.endBulkWrite();
    expect(await searchIndexes(), both);
  });

  test('a pass where nothing changed leaves the indexes alone', () async {
    catalog.bulkWriteRows = 1;
    final items = [movie('1', 'Spider-Man')];
    expect(
        await catalog.upsertVodCategory('p', 'Movies', items, sig: 's'), true);
    await catalog.buildSearchIndexes();
    await catalog.beginBulkWrite();
    expect(
        await catalog.upsertVodCategory('p', 'Movies', items, sig: 's'), false);
    expect(await searchIndexes(), both);
    await catalog.endBulkWrite();
    expect(await searchIndexes(), both);
  });

  test('an index dropped by another instance: the search still answers',
      () async {
    await catalog.upsertVodCategory('p', 'Movies', [movie('1', 'Spider-Man')]);
    await catalog.buildSearchIndexes();
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.execute('DROP INDEX idx_vod_search');
    expect(await catalog.searchVod('spider', ['p']), hasLength(1));
    await catalog.buildSearchIndexes();
    expect(await searchIndexes(), both);
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
