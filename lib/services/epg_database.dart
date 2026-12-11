import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/title_search.dart';
import 'app_database_open.dart';
import 'perf_diagnostics.dart';

typedef EpgRow = ({
  String channelId,
  int startMs,
  int stopMs,
  String title,
  String? description,
});

class EpgDatabase {
  EpgDatabase({@visibleForTesting Database? database}) : _db = database;
  Database? _db;
  String? _path;

  Future<Database> get _database async {
    final existing = _db;
    if (existing != null) return existing;

    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'vesper_epg.db');
    try {
      _db = await _open(path);
    } catch (e) {
      debugPrint('EpgDatabase: reopening from scratch after $e');
      await deleteDatabase(path);
      _db = await _open(path);
    }
    _path = path;
    return _db!;
  }

  bool _readerOff = !_androidReader;
  static bool get _androidReader => !kIsWeb && Platform.isAndroid;
  Database? _reader;
  Future<Database?>? _readerOpening;

  Future<Database> get _readDb async {
    final main = await _database;
    if (_readerOff) return main;
    final reader = _reader ?? await (_readerOpening ??= _openReader());
    return reader ?? main;
  }

  @visibleForTesting
  set debugReader(Database reader) {
    _reader = reader;
    _readerOff = false;
  }

  @visibleForTesting
  bool get debugReaderOff => _readerOff;

  Future<Database?> _openReader() async {
    try {
      final path = _path;
      if (path == null) {
        _readerOff = true;
        return null;
      }
      final reader = await databaseFactory.openDatabase(path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      _reader = reader;
      debugPrint('EpgDatabase: guide reads on their own connection');
      return reader;
    } catch (e) {
      _readerOff = true;
      debugPrint('EpgDatabase: read connection unavailable: $e');
      return null;
    }
  }

  Future<List<Map<String, Object?>>> _read(String sql,
      [List<Object?>? args]) async {
    final db = await _readDb;
    try {
      return await db.rawQuery(sql, args);
    } catch (e) {
      final main = await _database;
      if (identical(db, main)) rethrow;
      _readerOff = true;
      debugPrint('EpgDatabase: read connection failed ($e): main one');
      return main.rawQuery(sql, args);
    }
  }

  Future<Database> _open(String path) => openAppDatabase(
        path,
        version: 4,

        onConfigure: (db) async {
          try {
            await db.rawQuery('PRAGMA journal_mode=WAL');
            await db.rawQuery('PRAGMA synchronous=NORMAL');
          } catch (e) {
            debugPrint('EpgDatabase: WAL skipped: $e');
          }
        },

        onUpgrade: (db, oldVersion, newVersion) =>
            upgradeSchema(db, oldVersion),
        onCreate: (db, version) => createSchema(db),
      );

  @visibleForTesting
  static Future<void> upgradeSchema(Database db, int oldVersion) async {
    if (oldVersion < 3) {
      await db.execute('CREATE INDEX IF NOT EXISTS '
          'idx_programme_stop_start ON programme(stop, start)');
      await db.execute('DROP INDEX IF EXISTS idx_programme_stop');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE programme ADD COLUMN h INTEGER');
    }
  }

  @visibleForTesting
  static Future<void> createSchema(Database db) async {

    await db.execute('''
            CREATE TABLE programme (
              channel_id TEXT NOT NULL,
              start INTEGER NOT NULL,
              stop INTEGER NOT NULL,
              title TEXT NOT NULL,
              descr TEXT,
              source_url TEXT NOT NULL,
              gen INTEGER NOT NULL,
              h INTEGER,
              PRIMARY KEY (channel_id, start)
            ) WITHOUT ROWID
          ''');

    await db.execute(
        'CREATE INDEX $_searchIndex ON programme(stop, start, channel_id, title)');
    await db.execute(
        'CREATE INDEX idx_programme_source ON programme(source_url, gen)');
    await createTitleList(db);
  }

  Future<void> open() async => _database;

  @visibleForTesting
  static Future<void> createTitleList(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS title_list ('
        'title TEXT PRIMARY KEY, joined TEXT NOT NULL, '
        'last_stop INTEGER NOT NULL) WITHOUT ROWID');
    await db.execute('CREATE INDEX IF NOT EXISTS $_titleIndex '
        'ON programme(title, stop)');
  }

  static const _titleIndex = 'idx_programme_title';

  bool _titleListReady = false;

  bool get titleListReady => _titleListReady;

  Future<void> rebuildTitleList() async {
    try {
      final db = await _database;
      final watch = Stopwatch()..start();
      await createTitleList(db);

      final rows = await db.rawQuery(
          'SELECT p.title, MAX(p.stop) AS s FROM programme p '
          'WHERE NOT EXISTS (SELECT 1 FROM title_list t WHERE t.title = p.title) '
          'GROUP BY p.title');
      final titles = [for (final r in rows) r['title'] as String];
      final keys = titles.length < 2000
          ? foldTitleKeys(titles)
          : await compute(foldTitleKeys, titles);
      final read = watch.elapsedMilliseconds;
      await db.transaction((txn) async {
        await txn.execute('DELETE FROM title_list WHERE NOT EXISTS '
            '(SELECT 1 FROM programme p WHERE p.title = title_list.title)');
        await txn.execute('UPDATE title_list SET last_stop = (SELECT '
            'MAX(stop) FROM programme p WHERE p.title = title_list.title)');
        var batch = txn.batch();
        for (var i = 0; i < titles.length; i++) {

          batch.insert(
              'title_list',
              {
                'title': titles[i],
                'joined': keys[i],
                'last_stop': rows[i]['s'],
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
          if (i % 2000 == 1999) {
            await batch.commit(noResult: true);
            batch = txn.batch();
          }
        }
        await batch.commit(noResult: true);
      });
      _titleListReady =
          (await db.rawQuery('SELECT 1 FROM title_list LIMIT 1')).isNotEmpty;
      debugPrint('EpgDatabase: title list +${titles.length} new titles in '
          '${watch.elapsedMilliseconds} ms (new read + fold $read ms)');
    } catch (e) {
      debugPrint('EpgDatabase: title list not made: $e');
    }
  }

  Future<bool> hasTitleIndex() async {
    try {
      return (await _read(
              "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
              [_titleIndex]))
          .isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> checkTitleList() async {
    if (_titleListReady) return true;
    try {

      _titleListReady = (await _read("SELECT 1 FROM sqlite_master "
                  "WHERE type = 'table' AND name = 'title_list'"))
              .isNotEmpty &&
          (await _read('SELECT 1 FROM title_list LIMIT 1')).isNotEmpty;
    } catch (_) {
      _titleListReady = false;
    }
    return _titleListReady;
  }

  Future<List<String>> titlesFromList(
      List<String> terms, String compact, int fromMs,
      {int limit = 1000}) async {
    if (terms.isEmpty) return const [];
    final has = List.filled(terms.length, 'instr(joined, ?) > 0').join(' AND ');
    final rows = await _read(
        'SELECT title FROM title_list WHERE last_stop > ? AND $has '
        'ORDER BY substr(joined, 1, ?) = ? DESC, length(title) LIMIT ?',
        [fromMs, ...terms, compact.length, compact, limit]);
    return [for (final r in rows) r['title'] as String];
  }

  Future<List<EpgRow>> programmesOfTitles(
      List<String> titles, int fromMs, int toMs,
      {int limit = 300}) async {
    if (titles.isEmpty || toMs <= fromMs) return const [];
    final marks = List.filled(titles.length, '?').join(',');
    final rows = await _read(
        'SELECT p.channel_id, p.start, p.stop, p.title, p.descr FROM '
        '(SELECT channel_id, start FROM programme INDEXED BY $_titleIndex '
        'WHERE title IN ($marks) AND stop > ? AND start < ? '
        'ORDER BY start, channel_id LIMIT ?) k '
        'JOIN programme p ON p.channel_id = k.channel_id AND p.start = k.start '
        'ORDER BY p.start, p.channel_id',
        [...titles, fromMs, toMs, limit]);
    return [
      for (final r in rows)
        (
          channelId: r['channel_id'] as String,
          startMs: r['start'] as int,
          stopMs: r['stop'] as int,
          title: r['title'] as String,
          description: r['descr'] as String?,
        )
    ];
  }

  static const _longest = 2 * Duration.millisecondsPerDay;

  static const _searchIndex = 'idx_programme_stop_start_title';
  bool _searchIndexReady = false;
  Future<void>? _searchIndexBuild;

  Future<void> buildSearchIndex() => _searchIndexBuild ??= () async {
        try {
          final db = await _database;
          final has = await db.rawQuery(
              "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
              [_searchIndex]);
          if (has.isEmpty) {
            final watch = Stopwatch()..start();
            await db.execute('CREATE INDEX IF NOT EXISTS $_searchIndex '
                'ON programme(stop, start, channel_id, title)');
            await db.execute('DROP INDEX IF EXISTS idx_programme_stop_start');
            debugPrint('EpgDatabase: search index built in '
                '${watch.elapsedMilliseconds} ms');
          }
          _searchIndexReady = true;

          if (!await checkTitleList()) {
            final watch = Stopwatch()..start();
            await createTitleList(db);
            debugPrint('EpgDatabase: title index built in '
                '${watch.elapsedMilliseconds} ms');
            await rebuildTitleList();
          }
        } catch (e) {
          _searchIndexBuild = null;
          debugPrint('EpgDatabase: search index not built: $e');
        }
      }();

  bool get searchIndexReady => _searchIndexReady;

  @visibleForTesting
  bool? debugReadsApart;

  Future<bool> canSearchBesideWrites() async {
    try {
      final apart =
          debugReadsApart ?? !identical(await _readDb, await _database);
      if (!apart) return false;
      if (!_searchIndexReady) {
        _searchIndexReady = (await _read(
                "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
                [_searchIndex]))
            .isNotEmpty;
      }
      return _searchIndexReady;
    } catch (e) {
      debugPrint('EpgDatabase: no search beside the update: $e');
      return false;
    }
  }

  Future<Map<String, List<EpgRow>>> programmesFor(
      List<String> channelIds, int minStopMs) async {
    final result = <String, List<EpgRow>>{};
    const chunk = 500;
    for (var i = 0; i < channelIds.length; i += chunk) {
      final ids = channelIds.sublist(
          i, i + chunk > channelIds.length ? channelIds.length : i + chunk);
      final placeholders = List.filled(ids.length, '?').join(',');
      final rows = await _read(
        'SELECT channel_id, start, stop, title, descr FROM programme '
        'WHERE channel_id IN ($placeholders) AND stop > ? '
        'ORDER BY channel_id, start',
        [...ids, minStopMs],
      );
      for (final r in rows) {
        final id = r['channel_id'] as String;
        (result[id] ??= []).add((
          channelId: id,
          startMs: r['start'] as int,
          stopMs: r['stop'] as int,
          title: r['title'] as String,
          description: r['descr'] as String?,
        ));
      }
    }
    return result;
  }

  Future<Map<String, List<EpgRow>>> airingNow(int nowMs) async {
    final until = nowMs + const Duration(hours: 6).inMilliseconds;
    final rows = await _read(
        'SELECT channel_id, start, stop, title, descr FROM programme '
        'WHERE stop > ? AND stop < ? AND start <= ?',
        [nowMs, until, nowMs]);
    final result = <String, List<EpgRow>>{};
    for (final r in rows) {
      final id = r['channel_id'] as String;
      (result[id] ??= []).add((
        channelId: id,
        startMs: r['start'] as int,
        stopMs: r['stop'] as int,
        title: r['title'] as String,
        description: r['descr'] as String?,
      ));
    }
    return result;
  }

  Future<Map<String, List<EpgRow>>> programmesBetween(
      int fromMs, int toMs) async {

    final maxStop = toMs + _longest;
    const page = 3000;
    final rows = <Map<String, Object?>>[];
    Map<String, Object?>? last;
    while (true) {
      final next = await _read(
          'SELECT channel_id, start, stop, title FROM programme '
          'WHERE stop > ? AND stop < ? AND start < ? '
          '${last == null ? '' : 'AND (stop > ? OR (stop = ? AND (start > ? '
              'OR (start = ? AND channel_id > ?)))) '}'
          'ORDER BY stop, start, channel_id LIMIT $page',
          [
            last == null ? fromMs : (last['stop'] as int) - 1,
            maxStop,
            toMs,
            if (last != null) ...[
              last['stop'],
              last['stop'],
              last['start'],
              last['start'],
              last['channel_id'],
            ],
          ]);
      rows.addAll(next);
      if (next.length < page) break;
      last = next.last;
    }
    final described = <String, String>{};
    for (final r in await _read(
        'SELECT p.channel_id, p.start, p.descr FROM '
        '(SELECT channel_id, start FROM programme '
        'WHERE stop > ? AND stop < ? AND start <= ? '
        'ORDER BY channel_id, start) k '
        'JOIN programme p ON p.channel_id = k.channel_id AND p.start = k.start '
        'WHERE p.descr IS NOT NULL',
        [fromMs, maxStop, fromMs])) {
      described['${r['channel_id']}\u0000${r['start']}'] = r['descr'] as String;
    }
    final result = <String, List<EpgRow>>{};
    for (final r in rows) {
      final id = r['channel_id'] as String;
      final start = r['start'] as int;
      (result[id] ??= []).add((
        channelId: id,
        startMs: start,
        stopMs: r['stop'] as int,
        title: r['title'] as String,
        description: start <= fromMs ? described['$id\u0000$start'] : null,
      ));
    }
    return result;
  }

  Future<List<EpgRow>> programmesStartingWithTitle(
      int fromMs, int toMs, List<String> terms) async {
    if (terms.isEmpty || toMs <= fromMs) return const [];
    final watch = Stopwatch()..start();
    final result = <EpgRow>[];
    const sliceMs = 6 * Duration.millisecondsPerHour;
    var scans = 0;
    for (var slice = fromMs ~/ sliceMs * sliceMs;
        slice < toMs;
        slice += sliceMs) {
      final rows = await _sportsSlice(slice);

      result.addAll(
          await compute(filterSportsTitles, (rows, terms, fromMs, toMs)));
      scans++;
      await Future<void>.delayed(Duration.zero);
    }
    debugPrint('EpgDatabase: title scan ${terms.length} terms '
        '($scans slices) -> ${result.length} rows '
        'in ${watch.elapsedMilliseconds} ms');
    return result;
  }

  Future<List<String>> titlesMatching(
      List<String> patterns, int fromMs, int toMs,
      {int limit = 1000}) async {
    if (patterns.isEmpty || toMs <= fromMs) return const [];
    final matches = [
      for (final p in patterns)
        p.startsWith('*') || p.startsWith('[') ? 'title GLOB ?' : 'title LIKE ?'
    ].join(' OR ');

    final rows = await _read(
        'SELECT DISTINCT title FROM programme '
        'WHERE stop > ? AND stop < ? AND start < ? AND ($matches) LIMIT ?',
        [fromMs, toMs + _longest, toMs, ...patterns, limit]);
    return [
      for (final r in rows)
        if (r['title'] case final String t) t
    ];
  }

  Future<List<EpgRow>> programmesTitled(
      List<String> titles, int fromMs, int toMs,
      {int limit = 300}) async {
    if (titles.isEmpty || toMs <= fromMs) return const [];
    final marks = List.filled(titles.length, '?').join(',');

    final rows = await _read(
        'SELECT p.channel_id, p.start, p.stop, p.title, p.descr FROM '
        '(SELECT channel_id, start FROM programme '
        'WHERE stop > ? AND stop < ? AND start < ? AND title IN ($marks) '
        'ORDER BY start, channel_id LIMIT ?) k '
        'JOIN programme p ON p.channel_id = k.channel_id AND p.start = k.start '
        'ORDER BY p.start, p.channel_id',
        [fromMs, toMs + _longest, toMs, ...titles, limit]);
    return [
      for (final r in rows)
        (
          channelId: r['channel_id'] as String,
          startMs: r['start'] as int,
          stopMs: r['stop'] as int,
          title: r['title'] as String,
          description: r['descr'] as String?,
        )
    ];
  }

  Future<void>? _sportsIndex;
  final Map<int, (Future<List<EpgRow>>, DateTime)> _sportsSlices = {};

  void _invalidateSports() => _sportsSlices.clear();

  Future<List<EpgRow>> _sportsSlice(int from) {
    final now = DateTime.now();
    _sportsSlices.removeWhere(
        (_, entry) => now.difference(entry.$2) > const Duration(minutes: 15));
    final hit = _sportsSlices[from];
    if (hit != null) return hit.$1;

    while (_sportsSlices.length >= 6) {
      _sportsSlices.remove(_sportsSlices.keys.first);
    }
    final future = _readSportsSlice(from);
    _sportsSlices[from] = (future, now);
    return future;
  }

  Future<List<EpgRow>> _readSportsSlice(int from) async {
    try {
      final db = await _database;
      await (_sportsIndex ??= db.execute(
          'CREATE INDEX IF NOT EXISTS idx_programme_start ON programme(start)'));

      final rows = <EpgRow>[];
      final to = from + 6 * Duration.millisecondsPerHour;
      var start = from;
      String? channel;

      while (true) {
        final batch = await _read(
          'SELECT channel_id, start, stop, title FROM programme '
          'INDEXED BY idx_programme_start WHERE start >= ? AND start < ? '
          '${channel == null ? '' : 'AND (start > ? OR (start = ? AND channel_id > ?)) '}'
          'ORDER BY start, channel_id LIMIT 1000',
          [
            start,
            to,
            if (channel != null) ...[start, start, channel]
          ],
        );
        for (final r in batch) {
          rows.add((
            channelId: r['channel_id'] as String,
            startMs: r['start'] as int,
            stopMs: r['stop'] as int,
            title: r['title'] as String,
            description: null
          ));
        }
        if (batch.length < 1000) break;
        start = batch.last['start'] as int;
        channel = batch.last['channel_id'] as String;
        await Future<void>.delayed(Duration.zero);
      }
      return rows;
    } catch (_) {
      _sportsIndex = null;
      _sportsSlices.remove(from);
      rethrow;
    }
  }

  Future<void> logStats() async {
    try {
      final watch = Stopwatch()..start();
      final r = (await _read('SELECT COUNT(*) AS n, '
              'COUNT(DISTINCT channel_id) AS c, MIN(start) AS a, '
              'MAX(stop) AS b FROM programme'))
          .first;
      String day(Object? ms) => ms is int
          ? DateTime.fromMillisecondsSinceEpoch(ms)
              .toIso8601String()
              .substring(0, 16)
          : '-';
      debugPrint('EpgDatabase: guide ${r['n']} programmes, ${r['c']} '
          'channels, ${day(r['a'])} to ${day(r['b'])} '
          '(counted in ${watch.elapsedMilliseconds} ms)');
    } catch (e) {
      debugPrint('EpgDatabase: stats failed: $e');
    }
  }

  Future<Set<String>> channelIdsWithData(int minStopMs) async {
    final rows = await _read(
        'SELECT DISTINCT channel_id FROM programme WHERE stop > ?',
        [minStopMs]);
    return {for (final r in rows) r['channel_id'] as String};
  }

  Future<int> countAiringAt(int atMs) async {
    final rows = await _read(
        'SELECT COUNT(*) AS n FROM programme WHERE stop > ? AND start <= ?',
        [atMs, atMs]);
    return rows.first['n'] as int? ?? 0;
  }

  Future<bool> isEmpty() async {
    final rows = await _read('SELECT 1 FROM programme LIMIT 1');
    return rows.isEmpty;
  }

  Future<void> insertBatch(List<EpgRow> rows, String sourceUrl, int gen) =>
      PerfDiagnostics.timed('epg insert n=${rows.length}',
          () => _insertBatch(rows, sourceUrl, gen));

  Future<void> _insertBatch(
      List<EpgRow> rows, String sourceUrl, int gen) async {
    if (rows.isEmpty) return;
    final db = await _database;
    final batch = db.batch();
    for (final r in rows) {
      batch.rawInsert(
        'INSERT OR REPLACE INTO programme '
        '(channel_id, start, stop, title, descr, source_url, gen) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          r.channelId,
          r.startMs,
          r.stopMs,
          r.title,
          r.description,
          sourceUrl,
          gen
        ],
      );
    }
    await batch.commit(noResult: true);
    _invalidateSports();
  }

  @visibleForTesting
  static int rowHash(int stopMs, String title, String? description) {
    var h = -3750763034362895579;
    const prime = 1099511628211;
    h = (h ^ (stopMs & 0xffffffff)) * prime;
    h = (h ^ (stopMs >> 32)) * prime;
    for (final c in title.codeUnits) {
      h = (h ^ c) * prime;
    }
    h = (h ^ 0x1f) * prime;
    if (description == null) {
      h = (h ^ 0x1e) * prime;
    } else {
      for (final c in description.codeUnits) {
        h = (h ^ c) * prime;
      }
    }
    return h;
  }

  static const _noHash = 0x7fffffffffffffff;

  EpgSyncRun startSync(String sourceUrl,
          {int Function(String channelId)? keepFrom}) =>
      EpgSyncRun._(sourceUrl, keepFrom);

  Future<void> syncBatch(EpgSyncRun run, List<EpgRow> rows) =>
      PerfDiagnostics.timed(
          'epg sync n=${rows.length}', () => _syncBatch(run, rows));

  Future<void> _syncBatch(EpgSyncRun run, List<EpgRow> rows) async {
    if (rows.isEmpty) return;
    final db = await _database;
    final fresh = <String>{
      for (final r in rows)
        if (!run._stored.containsKey(r.channelId)) r.channelId
    }.toList();
    const chunk = 500;
    for (var i = 0; i < fresh.length; i += chunk) {
      final ids =
          fresh.sublist(i, i + chunk > fresh.length ? fresh.length : i + chunk);
      for (final id in ids) {
        run._stored[id] = <int, int>{};
      }

      final stored = await db.rawQuery(
          'SELECT channel_id, start, stop, h FROM programme WHERE channel_id IN '
          '(${List.filled(ids.length, '?').join(',')}) AND +source_url = ?',
          [...ids, run.sourceUrl]);
      for (final r in stored) {
        final id = r['channel_id'] as String;
        final keepFrom = run._keepFrom?.call(id);

        if (keepFrom != null && (r['stop'] as int) <= keepFrom) continue;
        run._stored[id]![r['start'] as int] = r['h'] as int? ?? _noHash;
      }
    }
    final batch = db.batch();
    var writes = 0;
    for (final r in rows) {
      final h = rowHash(r.stopMs, r.title, r.description);
      final was = run._stored[r.channelId]!.remove(r.startMs);
      if (was == h) {
        run.unchanged++;
        continue;
      }
      batch.rawInsert(
        'INSERT OR REPLACE INTO programme '
        '(channel_id, start, stop, title, descr, source_url, gen, h) '
        'VALUES (?, ?, ?, ?, ?, ?, 0, ?)',
        [
          r.channelId,
          r.startMs,
          r.stopMs,
          r.title,
          r.description,
          run.sourceUrl,
          h
        ],
      );
      writes++;
    }
    if (writes == 0) return;
    await batch.commit(noResult: true);
    run.written += writes;
    _invalidateSports();
  }

  Future<void> finishSync(EpgSyncRun run) =>
      PerfDiagnostics.timed('epg sync finish', () => _finishSync(run));

  Future<void> _finishSync(EpgSyncRun run) async {
    final db = await _database;
    final before = await channelIdsFromSource(run.sourceUrl);
    final batch = db.batch();
    const chunk = 500;
    run._stored.forEach((channel, left) {
      final starts = left.keys.toList();
      for (var i = 0; i < starts.length; i += chunk) {
        final part = starts.sublist(
            i, i + chunk > starts.length ? starts.length : i + chunk);
        batch.rawDelete(
            'DELETE FROM programme WHERE channel_id = ? AND start IN '
            '(${List.filled(part.length, '?').join(',')}) AND source_url = ?',
            [channel, ...part, run.sourceUrl]);
      }
    });
    final gone = before.difference(run._stored.keys.toSet()).toList();
    for (var i = 0; i < gone.length; i += chunk) {
      final part =
          gone.sublist(i, i + chunk > gone.length ? gone.length : i + chunk);
      batch.rawDelete(
          'DELETE FROM programme WHERE channel_id IN '
          '(${List.filled(part.length, '?').join(',')}) AND source_url = ?',
          [...part, run.sourceUrl]);
    }
    final results = await batch.commit();
    for (final n in results) {
      if (n is int) run.removed += n;
    }
    run.channelsGone = gone.length;
    _invalidateSports();
  }

  Future<Set<String>> channelIdsFromSource(String sourceUrl) async {
    final db = await _database;
    final rows = await db.rawQuery(
        'SELECT DISTINCT channel_id FROM programme WHERE source_url = ?',
        [sourceUrl]);
    return {for (final r in rows) r['channel_id'] as String};
  }

  Future<void> deleteSourceChannels(
      String sourceUrl, Set<String> channelIds) async {
    if (channelIds.isEmpty) return;
    final db = await _database;
    final ids = channelIds.toList();
    final batch = db.batch();
    const chunk = 400;
    for (var i = 0; i < ids.length; i += chunk) {
      final end = i + chunk > ids.length ? ids.length : i + chunk;
      final part = ids.sublist(i, end);
      batch.rawDelete(
          'DELETE FROM programme WHERE source_url = ? AND channel_id IN '
          '(${List.filled(part.length, '?').join(',')})',
          [sourceUrl, ...part]);
    }
    await batch.commit(noResult: true);
    _invalidateSports();
  }

  Future<void> deleteChannels(Set<String> channelIds) async {
    if (channelIds.isEmpty) return;
    final db = await _database;
    final ids = channelIds.toList();
    final batch = db.batch();
    const chunk = 400;
    for (var i = 0; i < ids.length; i += chunk) {
      final end = i + chunk > ids.length ? ids.length : i + chunk;
      final part = ids.sublist(i, end);
      batch.rawDelete(
          'DELETE FROM programme WHERE channel_id IN '
          '(${List.filled(part.length, '?').join(',')})',
          part);
    }
    await batch.commit(noResult: true);
    _invalidateSports();
  }

  Future<void> deleteStaleFromSource(String sourceUrl, int gen) async {
    final db = await _database;
    _invalidateSports();
    await db.delete('programme',
        where: 'source_url = ? AND gen <> ?', whereArgs: [sourceUrl, gen]);
  }

  Future<void> deleteEndedBefore(int minStopMs,
          {Map<String, int> keep = const {}}) =>
      PerfDiagnostics.timed('epg trim keep=${keep.length}',
          () => _deleteEndedBefore(minStopMs, keep: keep));

  Future<void> ping() async => (await _database).rawQuery('SELECT 1');

  Future<void> _deleteEndedBefore(int minStopMs,
      {Map<String, int> keep = const {}}) async {
    final db = await _database;
    _invalidateSports();
    if (keep.isEmpty) {
      await db.delete('programme', where: 'stop < ?', whereArgs: [minStopMs]);
      return;
    }
    await db.transaction((txn) async {
      await txn.execute('CREATE TEMP TABLE IF NOT EXISTS catchup_keep '
          '(channel_id TEXT PRIMARY KEY, min_stop INTEGER) WITHOUT ROWID');
      await txn.delete('catchup_keep');
      final batch = txn.batch();
      for (final e in keep.entries) {
        batch
            .insert('catchup_keep', {'channel_id': e.key, 'min_stop': e.value});
      }
      await batch.commit(noResult: true);
      await txn.rawDelete(
          'DELETE FROM programme WHERE stop < ? AND '
          'stop < COALESCE((SELECT min_stop FROM catchup_keep k '
          'WHERE k.channel_id = programme.channel_id), ?)',
          [minStopMs, minStopMs]);
      await txn.delete('catchup_keep');
    });
  }

  Future<void> clearAll() async {
    final db = await _database;
    _invalidateSports();
    await db.delete('programme');
  }
}

class EpgSyncRun {
  EpgSyncRun._(this.sourceUrl, this._keepFrom);

  final String sourceUrl;
  final int Function(String channelId)? _keepFrom;

  final Map<String, Map<int, int>> _stored = {};

  int written = 0;
  int unchanged = 0;
  int removed = 0;

  int channelsGone = 0;

  @override
  String toString() => '$written written, $unchanged unchanged, $removed '
      'removed${channelsGone == 0 ? '' : ' ($channelsGone channel(s) gone)'}';
}

List<EpgRow> filterSportsTitles((List<EpgRow>, List<String>, int, int) input) {
  final (rows, terms, from, to) = input;
  final needles =
      terms.map((s) => s.toLowerCase()).where((s) => s.isNotEmpty).toList();
  return [
    for (final r in rows)
      if (r.startMs >= from &&
          r.startMs < to &&
          r.stopMs > from &&
          needles.any(r.title.toLowerCase().contains))
        r
  ];
}

List<String> foldTitleKeys(List<String> titles) =>
    [for (final t in titles) TitleSearch.key(t)];
