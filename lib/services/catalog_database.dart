import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../utils/adult_groups.dart';
import '../utils/title_search.dart';
import 'app_database_open.dart';
import 'perf_diagnostics.dart';

typedef TitleCandidate = ({
  String id,
  String playlistId,
  String group,
  String name,
  String searchName,
  String? tmdbId,
  DateTime? releaseDate,
});

class CatalogDatabase {
  CatalogDatabase({String? databasePath, this.resetOnFailure = true})
      : _databasePath = databasePath;
  final String? _databasePath;
  Database? _db;

  final bool resetOnFailure;

  Future<String> get path async =>
      _databasePath ??
      p.join((await getApplicationDocumentsDirectory()).path, 'nox_catalog.db');

  bool Function(String channelId)? isVodFavorite;
  bool Function(String seriesId)? isSeriesFavorite;

  Future<Database>? _opening;

  Future<Database> get _database {
    final existing = _db;
    if (existing != null) return Future.value(existing);
    return _opening ??= _openOnce().whenComplete(() => _opening = null);
  }

  Future<Database> _openOnce() async {
    final path = await this.path;
    try {
      _db = await _open(path);
    } catch (e) {
      if (!resetOnFailure) rethrow;

      debugPrint('CatalogDatabase: reopening from scratch after $e');
      await deleteDatabase(path);
      _db = await _open(path);
    }
    return _db!;
  }

  Future<Database> _open(String path) async {
    final db = await openAppDatabase(
      path,
      version: 12,

      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.rawQuery('PRAGMA synchronous=NORMAL');
        } catch (e) {
          debugPrint('CatalogDatabase: WAL skipped: $e');
        }

        try {
          await db.rawQuery('PRAGMA busy_timeout=10000');
        } catch (e) {
          debugPrint('CatalogDatabase: busy_timeout skipped: $e');
        }
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE vod_channels (
            id TEXT PRIMARY KEY,
            playlist_id TEXT NOT NULL,
            category_name TEXT NOT NULL,
            name TEXT NOT NULL,
            search_name TEXT NOT NULL DEFAULT '',
            url TEXT NOT NULL,
            logo_url TEXT,
            subtitle_url TEXT,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            rating TEXT,
            added_at INTEGER,
            series_id INTEGER,
            series_name TEXT,
            series_cover_url TEXT,
            tmdb_id TEXT,
            release_date INTEGER,
            provider_year INTEGER,
            poster_url TEXT,
            backdrop_url TEXT,
            provider_poster_url TEXT,
            provider_backdrop_url TEXT,
            import_mark INTEGER,
            tmdb_checked INTEGER
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_vod_category ON vod_channels(category_name)');
        await db.execute(
            'CREATE INDEX idx_vod_playlist ON vod_channels(playlist_id)');

        await db.execute('''
          CREATE TABLE series_items (
            id TEXT PRIMARY KEY,
            series_id INTEGER NOT NULL,
            playlist_id TEXT NOT NULL,
            category_name TEXT NOT NULL,
            name TEXT NOT NULL,
            search_name TEXT NOT NULL DEFAULT '',
            cover_url TEXT,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            rating TEXT,
            added_at INTEGER,
            tmdb_id TEXT,
            release_date INTEGER,
            provider_year INTEGER,
            poster_url TEXT,
            backdrop_url TEXT,
            provider_backdrop_url TEXT,
            import_mark INTEGER,
            tmdb_checked INTEGER
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_series_category ON series_items(category_name)');
        await db.execute(
            'CREATE INDEX idx_series_playlist ON series_items(playlist_id)');
        await db.execute(_m3uEpisodesTable);
      },

      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE series_items ADD COLUMN rating TEXT');
        }
        if (oldVersion < 3) {
          await db.execute('DROP TABLE IF EXISTS vod_channels');
          await db.execute('DROP TABLE IF EXISTS series_items');
          await db.execute('''
            CREATE TABLE vod_channels (
              id TEXT PRIMARY KEY,
              playlist_id TEXT NOT NULL,
              category_name TEXT NOT NULL,
              name TEXT NOT NULL,
              url TEXT NOT NULL,
              logo_url TEXT,
              subtitle_url TEXT,
              is_favorite INTEGER NOT NULL DEFAULT 0,
              rating TEXT,
              series_id INTEGER,
              series_name TEXT,
              series_cover_url TEXT
            )
          ''');
          await db.execute(
              'CREATE INDEX idx_vod_category ON vod_channels(category_name)');
          await db.execute(
              'CREATE INDEX idx_vod_playlist ON vod_channels(playlist_id)');
          await db.execute('''
            CREATE TABLE series_items (
              id TEXT PRIMARY KEY,
              series_id INTEGER NOT NULL,
              playlist_id TEXT NOT NULL,
              category_name TEXT NOT NULL,
              name TEXT NOT NULL,
              cover_url TEXT,
              is_favorite INTEGER NOT NULL DEFAULT 0,
              rating TEXT
            )
          ''');
          await db.execute(
              'CREATE INDEX idx_series_category ON series_items(category_name)');
          await db.execute(
              'CREATE INDEX idx_series_playlist ON series_items(playlist_id)');
        }
        if (oldVersion < 4) {

          await _addColumnIfMissing(db, 'vod_channels', 'added_at', 'INTEGER');
          await _addColumnIfMissing(db, 'series_items', 'added_at', 'INTEGER');
        }
        if (oldVersion < 5) {

          await _addColumnIfMissing(db, 'vod_channels', 'tmdb_id', 'TEXT');
          await _addColumnIfMissing(
              db, 'vod_channels', 'release_date', 'INTEGER');
          await _addColumnIfMissing(db, 'series_items', 'tmdb_id', 'TEXT');
          await _addColumnIfMissing(
              db, 'series_items', 'release_date', 'INTEGER');
        }
        if (oldVersion < 6) {

          await _addColumnIfMissing(db, 'vod_channels', 'poster_url', 'TEXT');
          await _addColumnIfMissing(db, 'series_items', 'poster_url', 'TEXT');
        }
        if (oldVersion < 7) {

          await _addColumnIfMissing(db, 'vod_channels', 'backdrop_url', 'TEXT');
          await _addColumnIfMissing(db, 'series_items', 'backdrop_url', 'TEXT');
        }
        if (oldVersion < 8) {

          await _addColumnIfMissing(
              db, 'vod_channels', 'provider_poster_url', 'TEXT');
          await _addColumnIfMissing(
              db, 'vod_channels', 'provider_backdrop_url', 'TEXT');
          await _addColumnIfMissing(
              db, 'series_items', 'provider_backdrop_url', 'TEXT');
        }
        if (oldVersion < 9) {

          for (final table in ['vod_channels', 'series_items']) {
            await _addColumnIfMissing(
                db, table, 'search_name', "TEXT NOT NULL DEFAULT ''");
            var after = 0;
            while (true) {
              final rows = await db.rawQuery(
                  'SELECT rowid AS cursor_id, id, name FROM $table WHERE rowid > ? ORDER BY rowid LIMIT 500',
                  [after]);
              if (rows.isEmpty) break;
              final batch = db.batch();
              for (final row in rows) {
                batch.update(table,
                    {'search_name': TitleSearch.key(row['name'] as String)},
                    where: 'id = ?', whereArgs: [row['id']]);
              }
              await batch.commit(noResult: true);
              after = rows.last['cursor_id'] as int;
            }
          }
        }
        if (oldVersion < 10) {

          await _addColumnIfMissing(
              db, 'vod_channels', 'import_mark', 'INTEGER');
          await _addColumnIfMissing(
              db, 'series_items', 'import_mark', 'INTEGER');
          await db.execute(_m3uEpisodesTable);
        }
        if (oldVersion < 11) {

          await _addColumnIfMissing(
              db, 'vod_channels', 'tmdb_checked', 'INTEGER');
          await _addColumnIfMissing(
              db, 'series_items', 'tmdb_checked', 'INTEGER');
        }
        if (oldVersion < 12) {

          await _addColumnIfMissing(
              db, 'vod_channels', 'provider_year', 'INTEGER');
          await _addColumnIfMissing(
              db, 'series_items', 'provider_year', 'INTEGER');
        }
      },
    );

    for (final (table, index, columns) in [

      ('vod_channels', 'idx_vod_playlist_added', 'playlist_id, added_at'),
      ('series_items', 'idx_series_playlist_added', 'playlist_id, added_at'),
      ('vod_channels', 'idx_vod_playlist_cat', 'playlist_id, category_name'),
      ('series_items', 'idx_series_playlist_cat', 'playlist_id, category_name'),
      ('m3u_episodes', 'idx_m3u_episodes_show', 'playlist_id, series_id'),
    ]) {

      try {
        await PerfDiagnostics.timed(
            'create $index',
            () => db.execute(
                'CREATE INDEX IF NOT EXISTS $index ON $table($columns)'));
      } catch (e) {
        debugPrint('CatalogDatabase: $index skipped: $e');
      }
    }

    for (final (table, cover, drop) in [
      (
        'vod_channels',
        'idx_vod_playlist_cat',
        ['idx_vod_category', 'idx_vod_playlist']
      ),
      (
        'series_items',
        'idx_series_playlist_cat',
        ['idx_series_category', 'idx_series_playlist']
      ),
      ('vod_channels', 'idx_vod_playlist_added', ['idx_vod_added']),
      ('series_items', 'idx_series_playlist_added', ['idx_series_added']),
    ]) {
      try {
        final has = await db.rawQuery(
            "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
            [cover]);
        if (has.isEmpty) continue;
        for (final index in drop) {
          await db.execute('DROP INDEX IF EXISTS $index');
        }
      } catch (e) {
        debugPrint('CatalogDatabase: $table index cleanup skipped: $e');
      }
    }
    _sigsReady = await _createSigTable(db);
    for (final MapEntry(key: table, value: index) in _searchIndexes.entries) {
      try {
        final has = await db.rawQuery(
            "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
            [index]);
        if (has.isNotEmpty) _indexedForSearch.add(table);
      } catch (e) {
        debugPrint('CatalogDatabase: $index not checked: $e');
      }
    }
    return db;
  }

  static const _searchIndexes = {
    'vod_channels': 'idx_vod_search',
    'series_items': 'idx_series_search',
  };

  final Set<String> _indexedForSearch = {};

  int bulkWriteRows = defaultBulkWriteRows;
  static const defaultBulkWriteRows = 5000;

  int _bulkPasses = 0;
  int _bulkRows = 0;
  bool _searchDropped = false;
  bool _searchBuildWanted = false;
  int _searchDrops = 0;
  Future<void>? _searchBuild;

  Future<void> beginBulkWrite({bool dropNow = false}) async {
    _bulkPasses++;
    if (dropNow && !_searchDropped) {
      await _dropSearchIndexes(await _database);
    }
  }

  Future<void> endBulkWrite() async {
    if (--_bulkPasses > 0) return;
    final build = _searchDropped || _searchBuildWanted;
    _bulkRows = 0;
    _searchDropped = false;
    _searchBuildWanted = false;
    if (build) await buildSearchIndexes();
  }

  Future<void> _noteBulkRows(Database db, int rows) async {
    if (_bulkPasses == 0 || _searchDropped) return;
    _bulkRows += rows;
    if (_bulkRows >= bulkWriteRows) await _dropSearchIndexes(db);
  }

  Future<void> _dropSearchIndexes(Database db) async {

    _searchDropped = true;
    _searchDrops++;
    _searchBuild = null;
    _indexedForSearch.clear();
    for (final index in _searchIndexes.values) {
      try {
        await db.execute('DROP INDEX IF EXISTS $index');
      } catch (e) {
        debugPrint('CatalogSearch: $index not dropped: $e');
      }
    }
  }

  Future<void> buildSearchIndexes() {
    if (_bulkPasses > 0) {
      _searchBuildWanted = true;
      return Future.value();
    }
    return _searchBuild ??=
        _buildSearchIndexes().whenComplete(() => _searchBuild = null);
  }

  Future<void> _buildSearchIndexes() async {
    try {
      final db = await _database;
      for (final MapEntry(key: table, value: index) in _searchIndexes.entries) {
        if (_indexedForSearch.contains(table)) continue;
        if (_searchDropped) return;
        final drops = _searchDrops;
        final watch = Stopwatch()..start();

        await db.execute('CREATE INDEX IF NOT EXISTS $index '
            'ON $table(search_name, playlist_id, category_name)');

        if (drops != _searchDrops) return;
        _indexedForSearch.add(table);
        debugPrint('CatalogSearch: index built in '
            '${watch.elapsedMilliseconds} ms ($index)');
      }
    } catch (e) {

      debugPrint('CatalogSearch: index not built: $e');
    }
  }

  Future<int> searchRowCount(String playlistId) async {
    final db = await _database;
    final rows = await db.rawQuery(
        'SELECT (SELECT COUNT(*) FROM vod_channels WHERE playlist_id = ?) '
        '+ (SELECT COUNT(*) FROM series_items WHERE playlist_id = ?) AS n',
        [playlistId, playlistId]);
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  bool _sigsReady = false;

  static Future<bool> _createSigTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS category_sigs (
          playlist_id TEXT NOT NULL,
          kind TEXT NOT NULL,
          category_name TEXT NOT NULL,
          sig TEXT NOT NULL,
          PRIMARY KEY (playlist_id, kind, category_name)
        )''');
      return true;
    } catch (e) {
      debugPrint('CatalogDatabase: category_sigs skipped: $e');
      return false;
    }
  }

  Future<bool> _unchanged(Database db, String kind, String table,
      String playlistId, String categoryName, String sig, int count) async {
    if (!_sigsReady) return false;
    try {
      final saved = await db.rawQuery(
          'SELECT sig FROM category_sigs '
          'WHERE playlist_id = ? AND kind = ? AND category_name = ?',
          [playlistId, kind, categoryName]);
      if (saved.isEmpty || saved.first['sig'] != sig) return false;
      final rows = await db.rawQuery(
          'SELECT COUNT(*) AS n FROM $table '
          'WHERE playlist_id = ? AND category_name = ?',
          [playlistId, categoryName]);
      return rows.first['n'] == count;
    } catch (_) {
      return false;
    }
  }

  void _noteSig(Batch batch, String kind, String playlistId,
      String categoryName, String? sig) {
    if (!_sigsReady) return;
    if (sig == null) {
      batch.delete('category_sigs',
          where: 'playlist_id = ? AND kind = ? AND category_name = ?',
          whereArgs: [playlistId, kind, categoryName]);
    } else {
      batch.insert(
          'category_sigs',
          {
            'playlist_id': playlistId,
            'kind': kind,
            'category_name': categoryName,
            'sig': sig,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> ping() async => (await _database).rawQuery('SELECT 1');

  Future<void> bulkWrites(bool on) async {
    try {
      await (await _database)
          .rawQuery('PRAGMA cache_size=${on ? -65536 : -2000}');
    } catch (e) {
      debugPrint('CatalogDatabase: cache_size: $e');
    }
  }

  Future<Map<String, (int, int)>> rowCounts() async {
    final db = await _database;
    final out = <String, (int, int)>{};
    for (final (i, table) in ['vod_channels', 'series_items'].indexed) {
      final rows = await db.rawQuery(
          'SELECT playlist_id, COUNT(*) AS cnt FROM $table GROUP BY playlist_id');
      for (final r in rows) {
        final id = r['playlist_id'] as String;
        final n = r['cnt'] as int? ?? 0;
        final old = out[id] ?? (0, 0);
        out[id] = i == 0 ? (n, old.$2) : (old.$1, n);
      }
    }
    return out;
  }

  static Future<void> _addColumnIfMissing(
      Database db, String table, String column, String type) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any((c) => c['name'] == column);
    if (exists) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  static const _m3uEpisodesTable = '''
    CREATE TABLE IF NOT EXISTS m3u_episodes (
      id TEXT PRIMARY KEY,
      playlist_id TEXT NOT NULL,
      series_id INTEGER NOT NULL,
      category_name TEXT NOT NULL,
      season INTEGER NOT NULL,
      episode INTEGER NOT NULL,
      name TEXT NOT NULL,
      url TEXT NOT NULL,
      logo_url TEXT,
      subtitle_url TEXT,
      import_mark INTEGER
    )
  ''';

  Map<String, Object?> _channelToRow(String categoryName, Channel c) =>
      vodRow(categoryName, c);

  static Map<String, Object?> vodRow(String categoryName, Channel c,
          {int? importMark}) =>
      {
        'id': c.id,
        'playlist_id': c.playlistId,
        'category_name': categoryName,
        'name': c.name,
        'search_name': TitleSearch.key(c.name),
        'url': c.url,
        'logo_url': c.logoUrl,
        'subtitle_url': c.subtitleUrl,
        'is_favorite': c.isFavorite ? 1 : 0,
        'rating': c.rating,
        'added_at': c.addedAt?.millisecondsSinceEpoch,
        'series_id': c.seriesId,
        'series_name': c.seriesName,
        'series_cover_url': c.seriesCoverUrl,
        'tmdb_id': c.tmdbId,
        'release_date': c.releaseDate?.millisecondsSinceEpoch,
        'provider_year': c.providerYear,
        'poster_url': c.posterUrl,
        'backdrop_url': c.backdropUrl,
        'provider_poster_url': c.providerPosterUrl,
        'provider_backdrop_url': c.providerBackdropUrl,
        'tmdb_checked': c.tmdbCheckedMs,
        if (importMark != null) 'import_mark': importMark,
      };

  Channel _rowToChannel(Map<String, Object?> row) {
    final id = row['id'] as String;
    final playlistId = row['playlist_id'] as String;

    final prefix = '$playlistId::';
    final rawId = id.startsWith(prefix) ? id.substring(prefix.length) : id;
    final addedAt = row['added_at'] as int?;
    final releaseDate = row['release_date'] as int?;
    return Channel(
      id: id,
      rawId: rawId,
      playlistId: playlistId,
      name: row['name'] as String,
      group: row['category_name'] as String,
      url: row['url'] as String,
      logoUrl: row['logo_url'] as String?,
      subtitleUrl: row['subtitle_url'] as String?,

      onDemand: true,
      isFavorite: isVodFavorite?.call(id) ?? (row['is_favorite'] as int) == 1,
      rating: row['rating'] as String?,
      addedAt:
          addedAt != null ? DateTime.fromMillisecondsSinceEpoch(addedAt) : null,
      seriesId: row['series_id'] as int?,
      seriesName: row['series_name'] as String?,
      seriesCoverUrl: row['series_cover_url'] as String?,
      tmdbId: row['tmdb_id'] as String?,
      releaseDate: releaseDate != null
          ? DateTime.fromMillisecondsSinceEpoch(releaseDate)
          : null,
      providerYear: row['provider_year'] as int?,
      posterUrl: row['poster_url'] as String?,
      backdropUrl: row['backdrop_url'] as String?,
      providerPosterUrl: row['provider_poster_url'] as String?,
      providerBackdropUrl: row['provider_backdrop_url'] as String?,
      tmdbCheckedMs: row['tmdb_checked'] as int?,
    );
  }

  Map<String, Object?> _seriesToRow(String categoryName, XtreamSeries s) =>
      seriesRow(categoryName, s);

  static Map<String, Object?> seriesRow(String categoryName, XtreamSeries s,
          {int? importMark}) =>
      {
        'id': s.id,
        'series_id': s.seriesId,
        'playlist_id': s.playlistId,
        'category_name': categoryName,
        'name': s.name,
        'search_name': TitleSearch.key(s.name),
        'cover_url': s.coverUrl,
        'is_favorite': s.isFavorite ? 1 : 0,
        'rating': s.rating,
        'added_at': s.addedAt?.millisecondsSinceEpoch,
        'tmdb_id': s.tmdbId,
        'release_date': s.releaseDate?.millisecondsSinceEpoch,
        'provider_year': s.providerYear,
        'poster_url': s.posterUrl,
        'backdrop_url': s.backdropUrl,
        'provider_backdrop_url': s.providerBackdropUrl,
        'tmdb_checked': s.tmdbCheckedMs,
        if (importMark != null) 'import_mark': importMark,
      };

  static Map<String, Object?> episodeRow(Channel c,
          {required int seriesId,
          required int season,
          required int episode,
          required int importMark}) =>
      {
        'id': c.id,
        'playlist_id': c.playlistId,
        'series_id': seriesId,
        'category_name': c.group,
        'season': season,
        'episode': episode,
        'name': c.name,
        'url': c.url,
        'logo_url': c.logoUrl,
        'subtitle_url': c.subtitleUrl,
        'import_mark': importMark,
      };

  Future<void> writeM3uRows(
      {List<Map<String, Object?>> vod = const [],
      List<Map<String, Object?>> series = const [],
      List<Map<String, Object?>> episodes = const []}) async {
    writeGeneration++;
    final db = await _database;
    for (final (table, rows) in [
      ('vod_channels', vod),
      ('series_items', series)
    ]) {
      if (rows.isEmpty) continue;
      final playlistId = rows.first['playlist_id'] as String;
      final kept = await (_m3uKept['$table\u0000$playlistId'] ??=
          _keptValues(db, table, 'playlist_id = ?', [playlistId]));
      if (kept.isEmpty) continue;
      for (final r in rows) {
        final old = kept[r['id']];
        if (old == null) continue;
        for (final column in _keptColumns(table)) {
          if (r.containsKey(column) && r[column] == null) {
            r[column] = old[column];
          }
        }
      }
    }
    final batch = db.batch();
    for (final (table, rows) in [
      ('vod_channels', vod),
      ('series_items', series),
      ('m3u_episodes', episodes),
    ]) {
      _insertMany(batch, table, rows);
    }
    await batch.commit(noResult: true);
  }

  final _m3uKept = <String, Future<Map<String, Map<String, Object?>>>>{};

  static List<String> _keptColumns(String table) => table == 'vod_channels'
      ? const [
          'release_date',
          'poster_url',
          'backdrop_url',
          'provider_poster_url',
          'provider_backdrop_url',
          'tmdb_checked',
        ]
      : const [
          'release_date',
          'poster_url',
          'backdrop_url',
          'provider_backdrop_url',
          'tmdb_checked',
        ];

  Future<Map<String, Map<String, Object?>>> _keptValues(
      Database db, String table, String where, List<Object?> whereArgs) async {
    final columns = _keptColumns(table);
    final rows = await db.rawQuery(
        'SELECT id, ${columns.join(', ')} FROM $table WHERE $where AND '
        '(${columns.map((c) => '$c IS NOT NULL').join(' OR ')})',
        whereArgs);
    return {for (final r in rows) r['id'] as String: r};
  }

  static DateTime? _date(Object? ms) =>
      ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;

  Future<void> setVodTmdb(String id,
          {DateTime? releaseDate,
          String? posterUrl,
          String? backdropUrl,
          required int checkedMs}) =>
      _setTmdb(
          'vod_channels', id, releaseDate, posterUrl, backdropUrl, checkedMs);

  Future<void> setSeriesTmdb(String id,
          {DateTime? releaseDate,
          String? posterUrl,
          String? backdropUrl,
          required int checkedMs}) =>
      _setTmdb(
          'series_items', id, releaseDate, posterUrl, backdropUrl, checkedMs);

  Future<void> _setTmdb(String table, String id, DateTime? releaseDate,
      String? posterUrl, String? backdropUrl, int checkedMs) async {
    final db = await _database;
    await db.update(
        table,
        {
          if (releaseDate != null)
            'release_date': releaseDate.millisecondsSinceEpoch,
          if (posterUrl != null) 'poster_url': posterUrl,
          if (backdropUrl != null) 'backdrop_url': backdropUrl,
          'tmdb_checked': checkedMs,
        },
        where: 'id = ?',
        whereArgs: [id]);
  }

  static void _insertMany(
      Batch batch, String table, List<Map<String, Object?>> rows) {
    if (rows.isEmpty) return;
    final columns = rows.first.keys.toList();
    final perStatement = (999 ~/ columns.length).clamp(1, 500);
    final one = '(${List.filled(columns.length, '?').join(',')})';
    for (var start = 0; start < rows.length; start += perStatement) {
      final chunk =
          rows.sublist(start, (start + perStatement).clamp(0, rows.length));

      final same = chunk.every(
          (r) => r.length == columns.length && columns.every(r.containsKey));
      if (!same) {
        for (final r in chunk) {
          batch.insert(table, r, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        continue;
      }
      batch.rawInsert(
          'INSERT OR REPLACE INTO $table (${columns.join(',')}) VALUES '
          '${List.filled(chunk.length, one).join(',')}',
          [
            for (final r in chunk)
              for (final c in columns) r[c]
          ]);
    }
  }

  Future<void> finishM3uImport(String playlistId, int importMark) async {
    writeGeneration++;
    _m3uKept.removeWhere((k, _) => k.endsWith('\u0000$playlistId'));
    final db = await _database;
    for (final table in ['vod_channels', 'series_items', 'm3u_episodes']) {
      await db.delete(table,
          where:
              'playlist_id = ? AND (import_mark IS NULL OR import_mark != ?)',
          whereArgs: [playlistId, importMark]);
    }
  }

  Future<Map<int, List<Channel>>> getM3uEpisodes(
      String playlistId, int seriesId) async {
    final db = await _database;
    final rows = await db.query('m3u_episodes',
        where: 'playlist_id = ? AND series_id = ?',
        whereArgs: [playlistId, seriesId],
        orderBy: 'season, episode, rowid');
    final out = <int, List<Channel>>{};
    for (final row in rows) {
      final id = row['id'] as String;
      final prefix = '$playlistId::';
      out.putIfAbsent(row['season'] as int, () => []).add(Channel(
            id: id,
            rawId: id.startsWith(prefix) ? id.substring(prefix.length) : id,
            playlistId: playlistId,
            name: row['name'] as String,
            group: row['category_name'] as String,
            url: row['url'] as String,
            logoUrl: row['logo_url'] as String?,
            subtitleUrl: row['subtitle_url'] as String?,
            onDemand: true,
            isFavorite: isVodFavorite?.call(id) ?? false,
          ));
    }
    return out;
  }

  XtreamSeries _rowToSeries(Map<String, Object?> row) {
    final addedAt = row['added_at'] as int?;
    final releaseDate = row['release_date'] as int?;
    final id = row['id'] as String;
    return XtreamSeries(
      seriesId: row['series_id'] as int,
      playlistId: row['playlist_id'] as String,
      name: row['name'] as String,
      categoryId: row['category_name'] as String,
      coverUrl: row['cover_url'] as String?,
      isFavorite:
          isSeriesFavorite?.call(id) ?? (row['is_favorite'] as int) == 1,
      rating: row['rating'] as String?,
      addedAt:
          addedAt != null ? DateTime.fromMillisecondsSinceEpoch(addedAt) : null,
      tmdbId: row['tmdb_id'] as String?,
      releaseDate: releaseDate != null
          ? DateTime.fromMillisecondsSinceEpoch(releaseDate)
          : null,
      providerYear: row['provider_year'] as int?,
      posterUrl: row['poster_url'] as String?,
      backdropUrl: row['backdrop_url'] as String?,
      providerBackdropUrl: row['provider_backdrop_url'] as String?,
      tmdbCheckedMs: row['tmdb_checked'] as int?,
    );
  }

  int writeGeneration = 0;

  Future<Map<String, int>> categoryCounts(String table) =>
      PerfDiagnostics.timed(
          'categoryCounts $table', () => _categoryCounts(table));

  Future<Map<String, int>> _categoryCounts(String table) async {
    assert(table == 'vod_channels' || table == 'series_items');
    final db = await _database;
    final rows = await db.rawQuery(
        'SELECT playlist_id, category_name, COUNT(*) AS cnt FROM $table GROUP BY playlist_id, category_name');
    return {
      for (final r in rows)
        '${r['playlist_id']}\u0000${r['category_name']}': r['cnt'] as int? ?? 0
    };
  }

  Future<bool> upsertVodCategory(
          String playlistId, String categoryName, List<Channel> items,
          {String? sig}) =>
      PerfDiagnostics.timed('upsertVod n=${items.length}',
          () => _upsertVodCategory(playlistId, categoryName, items, sig));

  Future<bool> _upsertVodCategory(String playlistId, String categoryName,
      List<Channel> items, String? sig) async {
    final db = await _database;
    final kept = await _keptValues(db, 'vod_channels',
        'category_name = ? AND playlist_id = ?', [categoryName, playlistId]);
    for (final c in items) {
      if (kept[c.id] case final old?) {
        c.releaseDate ??= _date(old['release_date']);
        c.posterUrl ??= old['poster_url'] as String?;
        c.backdropUrl ??= old['backdrop_url'] as String?;
        c.providerPosterUrl ??= old['provider_poster_url'] as String?;
        c.providerBackdropUrl ??= old['provider_backdrop_url'] as String?;
        c.tmdbCheckedMs ??= old['tmdb_checked'] as int?;
      }
    }
    if (sig != null &&
        await _unchanged(db, 'vod', 'vod_channels', playlistId, categoryName,
            sig, items.length)) {
      return false;
    }
    await _noteBulkRows(db, items.length);
    writeGeneration++;
    final batch = db.batch();
    batch.delete('vod_channels',
        where: 'category_name = ? AND playlist_id = ?',
        whereArgs: [categoryName, playlistId]);

    _insertMany(batch, 'vod_channels',
        [for (final c in items) _channelToRow(categoryName, c)]);
    _noteSig(batch, 'vod', playlistId, categoryName, sig);
    await batch.commit(noResult: true);
    return true;
  }

  static const bigPrune = 1000;
  static const pruneConfirmAfter = Duration(minutes: 30);

  Future<(int, int)> pruneUnlistedCategories(
      String table, String playlistId, Set<String> listed,
      {DateTime? now}) async {
    assert(table == 'vod_channels' || table == 'series_items');
    if (listed.isEmpty) return (0, 0);
    final db = await _database;
    final stored = await db.rawQuery(
        'SELECT category_name, COUNT(*) AS n FROM $table '
        'WHERE playlist_id = ? GROUP BY category_name',
        [playlistId]);
    var gone = [
      for (final r in stored)
        if (!listed.contains(r['category_name'] as String))
          (r['category_name'] as String, r['n'] as int? ?? 0)
    ];
    final kind = table == 'vod_channels' ? 'vod' : 'series';
    final total = stored.fold<int>(0, (n, r) => n + (r['n'] as int? ?? 0));
    final goneRows = gone.fold<int>(0, (n, g) => n + g.$2);
    final big = goneRows > bigPrune &&
        (goneRows * 2 > total || gone.length * 2 > stored.length);
    await db.execute('CREATE TABLE IF NOT EXISTS prune_pending ('
        'playlist_id TEXT NOT NULL, kind TEXT NOT NULL, '
        'names TEXT NOT NULL, seen INTEGER NOT NULL, '
        'PRIMARY KEY (playlist_id, kind))');
    const mine = 'playlist_id = ? AND kind = ?';
    if (big) {
      final at = now ?? DateTime.now();
      final pending = await db
          .query('prune_pending', where: mine, whereArgs: [playlistId, kind]);
      final first = pending.firstOrNull;
      final since = first == null
          ? null
          : at.difference(
              DateTime.fromMillisecondsSinceEpoch(first['seen'] as int));
      if (since == null || since < pruneConfirmAfter) {
        if (first == null) {
          await db.insert('prune_pending', {
            'playlist_id': playlistId,
            'kind': kind,
            'names': jsonEncode([for (final g in gone) g.$1]),
            'seen': at.millisecondsSinceEpoch,
          });
        }
        debugPrint('CatalogPrune: $table held back, the list drops $goneRows '
            'of $total titles: removed if a later load says so too');
        return (0, 0);
      }
      final before = (jsonDecode(first!['names'] as String) as List).toSet();
      gone = [
        for (final g in gone)
          if (before.contains(g.$1)) g
      ];
    }
    await db
        .delete('prune_pending', where: mine, whereArgs: [playlistId, kind]);
    if (gone.isEmpty) return (0, 0);
    writeGeneration++;
    await db.transaction((txn) async {

      for (var i = 0; i < gone.length; i += 400) {
        final names = [
          for (final g in gone.skip(i).take(400)) g.$1,
        ];
        final marks = List.filled(names.length, '?').join(', ');
        await txn.rawDelete(
            'DELETE FROM $table WHERE playlist_id = ? '
            'AND category_name IN ($marks)',
            [playlistId, ...names]);
        if (_sigsReady) {
          await txn.rawDelete(
              'DELETE FROM category_sigs WHERE playlist_id = ? AND kind = ? '
              'AND category_name IN ($marks)',
              [playlistId, kind, ...names]);
        }
      }
    });
    return (gone.fold<int>(0, (n, g) => n + g.$2), gone.length);
  }

  Future<List<Channel>> getVodCategory(String playlistId, String categoryName,
      {int? limit, String? orderBy}) async {
    final db = await _database;
    final rows = await db.query('vod_channels',
        where: 'category_name = ? AND playlist_id = ?',
        whereArgs: [categoryName, playlistId],
        orderBy: orderBy,
        limit: limit);
    return rows.map(_rowToChannel).toList();
  }

  Future<int> getVodCategoryCount(
      String playlistId, String categoryName) async {
    final db = await _database;
    final result = await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM vod_channels WHERE category_name = ? AND playlist_id = ?',
        [categoryName, playlistId]);
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<List<Channel>> searchVod(String query, List<String> playlistIds,
          {int limit = 200}) =>
      PerfDiagnostics.timed(
          'searchVod', () => _searchVod(query, playlistIds, limit: limit));

  Future<List<Channel>> _searchVod(String query, List<String> playlistIds,
      {int limit = 200}) async {
    final search = TitleSearch(query);
    if (playlistIds.isEmpty || search.isEmpty) return [];
    final rows = await _searchRows('vod_channels', search, playlistIds, limit);
    return rows.map(_rowToChannel).toList();
  }

  Future<List<TitleCandidate>> vodTitleCandidates(
          List<List<String>> titles, List<String> playlistIds) =>
      PerfDiagnostics.timed('vodTitleCandidates',
          () => _titleCandidates('vod_channels', titles, playlistIds));

  Future<List<TitleCandidate>> seriesTitleCandidates(
          List<List<String>> titles, List<String> playlistIds) =>
      PerfDiagnostics.timed('seriesTitleCandidates',
          () => _titleCandidates('series_items', titles, playlistIds));

  Future<List<TitleCandidate>> _titleCandidates(
      String table, List<List<String>> titles, List<String> playlistIds) async {

    final wanted = [
      for (final terms in titles)
        if (terms.isNotEmpty) terms.take(8).toList()
    ];
    if (playlistIds.isEmpty || wanted.isEmpty) return [];
    final db = await _database;
    final placeholders = List.filled(playlistIds.length, '?').join(', ');

    String test(List<String> terms) {
      final joined = terms.join();
      final words = terms.map((_) => 'instr(search_name, ?) > 0').join(' AND ');
      return joined.runes.length <= 3
          ? '($words AND length(search_name) <= ${joined.length + 16})'
          : '($words)';
    }

    final any = wanted.map(test).join(' OR ');
    final rows = await db.query(
      table,
      columns: const [
        'id',
        'playlist_id',
        'category_name',
        'name',
        'search_name',
        'tmdb_id',
        'release_date',
      ],
      where: 'playlist_id IN ($placeholders) AND ($any)',
      whereArgs: [...playlistIds, for (final terms in wanted) ...terms],
    );
    return rows.map((row) {
      final date = row['release_date'] as int?;
      return (
        id: row['id'] as String,
        playlistId: row['playlist_id'] as String,
        group: row['category_name'] as String,
        name: row['name'] as String,
        searchName: row['search_name'] as String,
        tmdbId: row['tmdb_id'] as String?,
        releaseDate:
            date != null ? DateTime.fromMillisecondsSinceEpoch(date) : null,
      );
    }).toList();
  }

  Future<List<Map<String, Object?>>> _searchRows(String table,
      TitleSearch search, List<String> playlistIds, int limit) async {
    final db = await _database;
    final args = [
      ...search.terms,
      ...playlistIds,
      search.compact,
      _searchCandidates,
    ];
    Future<List<Map<String, Object?>>> ask(bool indexed) => db.rawQuery(
        searchCandidatesSql(table,
            words: search.terms.length,
            playlists: playlistIds.length,
            indexed: indexed),
        args);
    List<Map<String, Object?>> candidates;
    try {
      if (!_indexedForSearch.contains(table)) throw StateError('no index');
      candidates = await ask(true);
    } catch (e) {
      if (_indexedForSearch.remove(table)) {

        debugPrint('CatalogSearch: searching without the index: $e');
      }

      candidates = await ask(false);
    }

    final keep = rankSearchCandidates(
        [for (final c in candidates) (c['r'] as int, c['k'] as String)], search,
        keep: limit * 2);
    if (keep.isEmpty) return const [];
    final rows = <Map<String, Object?>>[];
    for (var i = 0; i < keep.length; i += 500) {
      final part = keep.sublist(i, math.min(i + 500, keep.length));
      rows.addAll(await db.rawQuery(
          'SELECT rowid AS search_rowid, * FROM $table WHERE rowid IN '
          '(${List.filled(part.length, '?').join(', ')})',
          part));
    }
    final place = {for (final (i, id) in keep.indexed) id: i};

    final ranked = [
      for (final r in rows)
        (
          row: r,
          word: search.rank(r['name'] as String? ?? '') ?? 4,
          tier: searchTier(r['search_name'] as String, search),
          place: place[r['search_rowid']]!,
        )
    ];

    int tierOf(int tier, int word) => word >= 2 && tier < 2 ? 2 : tier;
    ranked.sort((a, b) {
      final ta = tierOf(a.tier, a.word), tb = tierOf(b.tier, b.word);
      if (ta != tb) return ta - tb;
      if (a.word != b.word) return a.word - b.word;
      return a.place - b.place;
    });
    return [for (final r in ranked.take(limit)) r.row];
  }

  static const _searchCandidates = 5000;

  static const _titleTags = [
    '4k',
    'uhd',
    'fhd',
    'hdr',
    'sub',
    'subs',
    'vost',
    'vostfr',
    'multi',
    'imax',
    '3d',
    'latino',
  ];

  static final _trailingYear = RegExp(r'(19|20)\d\d$');

  static String _coreKey(String key, int queryLength) {
    var core = key;
    for (var pass = 0; pass < 2; pass++) {
      String? cut;
      for (final tag in _titleTags) {
        if (core.startsWith(tag) && core.length - tag.length >= queryLength) {
          if (cut == null || tag.length > cut.length) cut = tag;
        }
      }
      if (cut == null) break;
      core = core.substring(cut.length);
    }
    if (core.length - 4 >= queryLength) {
      core = core.replaceFirst(_trailingYear, '');
    }
    return core;
  }

  @visibleForTesting
  static int searchTier(String key, TitleSearch search) {
    final q = search.compact;
    final core = _coreKey(key, q.length);
    if (core == q || key == q) return 0;
    if (core.startsWith(q) || key.startsWith(q)) return 1;
    if (key.contains(q)) return 2;
    return 3;
  }

  @visibleForTesting
  static List<int> rankSearchCandidates(
      List<(int, String)> candidates, TitleSearch search,
      {required int keep}) {
    final q = search.compact.length;
    final scored = [
      for (final (id, key) in candidates)
        (searchTier(key, search), _coreKey(key, q).length, id)
    ]..sort((a, b) {
        if (a.$1 != b.$1) return a.$1 - b.$1;
        if (a.$2 != b.$2) return a.$2 - b.$2;
        return a.$3 - b.$3;
      });
    return [for (final s in scored.take(keep)) s.$3];
  }

  @visibleForTesting
  static String searchCandidatesSql(String table,
      {required int words, required int playlists, bool indexed = true}) {
    final index = indexed ? ' INDEXED BY ${_searchIndexes[table]}' : '';
    final named = List.filled(words, 'instr(search_name, ?) > 0').join(' AND ');
    final ids = List.filled(playlists, '?').join(', ');
    return 'SELECT rowid AS r, search_name AS k FROM $table$index '
        'WHERE $named AND +playlist_id IN ($ids) '
        'ORDER BY instr(search_name, ?) NOT BETWEEN 1 AND 7, '
        'length(search_name) LIMIT ?';
  }

  Future<List<Channel>> getVodByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final db = await _database;
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await db.query('vod_channels',
        where: 'id IN ($placeholders)', whereArgs: ids);
    return rows.map(_rowToChannel).toList();
  }

  static String _excludeAdultCategoriesClause() =>
      adultGroupWords.map((_) => 'category_name NOT LIKE ?').join(' AND ');

  static List<String> _excludeAdultCategoriesArgs() =>
      adultGroupWords.map((k) => '%$k%').toList();

  Future<List<Map<String, Object?>>> _newestRows(
      String table, List<String> playlistIds, int limit) async {
    final db = await _database;
    final rows = <Map<String, Object?>>[];
    for (final id in playlistIds.toSet()) {
      rows.addAll(await db.query(
        table,
        where: 'playlist_id = ? AND added_at IS NOT NULL'
            ' AND ${_excludeAdultCategoriesClause()}',
        whereArgs: [id, ..._excludeAdultCategoriesArgs()],
        orderBy: 'added_at DESC',
        limit: limit,
      ));
    }
    if (rows.length > 1) {
      rows.sort(
          (a, b) => (b['added_at'] as int).compareTo(a['added_at'] as int));
    }
    return rows.length > limit ? rows.sublist(0, limit) : rows;
  }

  Future<List<Channel>> getRecentlyAddedVod(List<String> playlistIds,
          {int limit = 5}) =>
      PerfDiagnostics.timed(
          'recentVod', () => _getRecentlyAddedVod(playlistIds, limit: limit));

  Future<List<Channel>> _getRecentlyAddedVod(List<String> playlistIds,
      {int limit = 5}) async {
    if (playlistIds.isEmpty) return [];
    final rows = await _newestRows('vod_channels', playlistIds, limit);
    return rows.map(_rowToChannel).toList();
  }

  Future<bool> upsertSeriesCategory(
          String playlistId, String categoryName, List<XtreamSeries> items,
          {String? sig}) =>
      PerfDiagnostics.timed('upsertSeries n=${items.length}',
          () => _upsertSeriesCategory(playlistId, categoryName, items, sig));

  Future<bool> _upsertSeriesCategory(String playlistId, String categoryName,
      List<XtreamSeries> items, String? sig) async {
    final db = await _database;
    final kept = await _keptValues(db, 'series_items',
        'category_name = ? AND playlist_id = ?', [categoryName, playlistId]);
    for (final s in items) {
      if (kept[s.id] case final old?) {
        s.releaseDate ??= _date(old['release_date']);
        s.posterUrl ??= old['poster_url'] as String?;
        s.backdropUrl ??= old['backdrop_url'] as String?;
        s.providerBackdropUrl ??= old['provider_backdrop_url'] as String?;
        s.tmdbCheckedMs ??= old['tmdb_checked'] as int?;
      }
    }
    if (sig != null &&
        await _unchanged(db, 'series', 'series_items', playlistId, categoryName,
            sig, items.length)) {
      return false;
    }
    await _noteBulkRows(db, items.length);
    writeGeneration++;
    final batch = db.batch();
    batch.delete('series_items',
        where: 'category_name = ? AND playlist_id = ?',
        whereArgs: [categoryName, playlistId]);
    _insertMany(batch, 'series_items',
        [for (final s in items) _seriesToRow(categoryName, s)]);
    _noteSig(batch, 'series', playlistId, categoryName, sig);
    await batch.commit(noResult: true);
    return true;
  }

  Future<List<XtreamSeries>> getSeriesCategory(
      String playlistId, String categoryName,
      {int? limit, String? orderBy}) async {
    final db = await _database;
    final rows = await db.query('series_items',
        where: 'category_name = ? AND playlist_id = ?',
        whereArgs: [categoryName, playlistId],
        orderBy: orderBy,
        limit: limit);
    return rows.map(_rowToSeries).toList();
  }

  Future<List<XtreamSeries>> searchSeries(
          String query, List<String> playlistIds, {int limit = 200}) =>
      PerfDiagnostics.timed('searchSeries',
          () => _searchSeries(query, playlistIds, limit: limit));

  Future<List<XtreamSeries>> _searchSeries(
      String query, List<String> playlistIds,
      {int limit = 200}) async {
    final search = TitleSearch(query);
    if (playlistIds.isEmpty || search.isEmpty) return [];
    final rows = await _searchRows('series_items', search, playlistIds, limit);
    return rows.map(_rowToSeries).toList();
  }

  Future<List<XtreamSeries>> getSeriesByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final db = await _database;
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await db.query('series_items',
        where: 'id IN ($placeholders)', whereArgs: ids);
    return rows.map(_rowToSeries).toList();
  }

  Future<List<XtreamSeries>> getRecentlyAddedSeries(List<String> playlistIds,
          {int limit = 5}) =>
      PerfDiagnostics.timed('recentSeries',
          () => _getRecentlyAddedSeries(playlistIds, limit: limit));

  Future<List<XtreamSeries>> _getRecentlyAddedSeries(List<String> playlistIds,
      {int limit = 5}) async {
    if (playlistIds.isEmpty) return [];
    final rows = await _newestRows('series_items', playlistIds, limit);
    return rows.map(_rowToSeries).toList();
  }

  Future<int> getSeriesCategoryCount(
      String playlistId, String categoryName) async {
    final db = await _database;
    final result = await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM series_items WHERE category_name = ? AND playlist_id = ?',
        [categoryName, playlistId]);
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<List<Channel>> getAllFavoriteVod(List<String> playlistIds) async {
    if (playlistIds.isEmpty) return [];
    final db = await _database;
    final placeholders = List.filled(playlistIds.length, '?').join(', ');
    final rows = await db.query('vod_channels',
        where: 'is_favorite = 1 AND playlist_id IN ($placeholders)',
        whereArgs: playlistIds);
    return rows.map(_rowToChannel).toList();
  }

  Future<List<(String, String)>> vodTmdbIds(List<String> playlistIds) async {
    if (playlistIds.isEmpty) return const [];
    final db = await _database;
    final placeholders = List.filled(playlistIds.length, '?').join(', ');
    final rows = await db.query('vod_channels',
        columns: ['id', 'tmdb_id'],
        where: "playlist_id IN ($placeholders) AND tmdb_id IS NOT NULL "
            "AND tmdb_id NOT IN ('', '0')",
        whereArgs: playlistIds);
    return [
      for (final r in rows)
        if (r['id'] is String && r['tmdb_id'] != null)
          (r['id'] as String, '${r['tmdb_id']}'),
    ];
  }

  Future<List<XtreamSeries>> getAllFavoriteSeries(
      List<String> playlistIds) async {
    if (playlistIds.isEmpty) return [];
    final db = await _database;
    final placeholders = List.filled(playlistIds.length, '?').join(', ');
    final rows = await db.query('series_items',
        where: 'is_favorite = 1 AND playlist_id IN ($placeholders)',
        whereArgs: playlistIds);
    return rows.map(_rowToSeries).toList();
  }

  Future<void> setVodReleaseDate(String id, DateTime date) async {
    final db = await _database;
    await db.update(
        'vod_channels', {'release_date': date.millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesReleaseDate(String id, DateTime date) async {
    final db = await _database;
    await db.update(
        'series_items', {'release_date': date.millisecondsSinceEpoch},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setVodPosterUrl(String id, String url) async {
    final db = await _database;
    await db.update('vod_channels', {'poster_url': url},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesPosterUrl(String id, String url) async {
    final db = await _database;
    await db.update('series_items', {'poster_url': url},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setVodBackdropUrl(String id, String url) async {
    final db = await _database;
    await db.update('vod_channels', {'backdrop_url': url},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesBackdropUrl(String id, String url) async {
    final db = await _database;
    await db.update('series_items', {'backdrop_url': url},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setVodProviderImages(String id,
      {String? posterUrl, String? backdropUrl}) async {
    final values = <String, Object?>{
      if (posterUrl != null) 'provider_poster_url': posterUrl,
      if (backdropUrl != null) 'provider_backdrop_url': backdropUrl,
    };
    if (values.isEmpty) return;
    final db = await _database;
    await db.update('vod_channels', values, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesProviderBackdropUrl(String id, String url) async {
    final db = await _database;
    await db.update('series_items', {'provider_backdrop_url': url},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearVodTmdb(String id) => _clearTmdb('vod_channels', id);

  Future<void> clearSeriesTmdb(String id) => _clearTmdb('series_items', id);

  Future<void> _clearTmdb(String table, String id) async {
    final db = await _database;
    await db.update(
        table,
        {
          'tmdb_id': null,
          'release_date': null,
          'poster_url': null,
          'backdrop_url': null,
        },
        where: 'id = ?',
        whereArgs: [id]);
  }

  Future<void> setVodTmdbId(String id, String tmdbId) async {
    final db = await _database;
    await db.update('vod_channels', {'tmdb_id': tmdbId},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesTmdbId(String id, String tmdbId) async {
    final db = await _database;
    await db.update('series_items', {'tmdb_id': tmdbId},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setVodFavorite(String id, bool value) async {
    final db = await _database;
    await db.update('vod_channels', {'is_favorite': value ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSeriesFavorite(String id, bool value) async {
    final db = await _database;
    await db.update('series_items', {'is_favorite': value ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearForPlaylist(String playlistId) async {
    writeGeneration++;
    final db = await _database;
    final others = await db.rawQuery(
        'SELECT 1 FROM m3u_episodes WHERE playlist_id != ? LIMIT 1',
        [playlistId]);
    if (others.isEmpty) {
      await db.delete('m3u_episodes');
    } else {
      await _deleteInChunks(db, 'm3u_episodes', playlistId);
    }
    await _deleteInChunks(db, 'vod_channels', playlistId);
    await _deleteInChunks(db, 'series_items', playlistId);
  }

  static Future<void> _deleteInChunks(
      Database db, String table, String playlistId) async {
    while (await db.rawDelete(
            'DELETE FROM $table WHERE rowid IN (SELECT rowid FROM $table '
            'WHERE playlist_id = ? LIMIT 20000)',
            [playlistId]) >
        0) {}
  }

  Future<void> clearAll() async {
    final db = await _database;
    await db.delete('vod_channels');
    await db.delete('series_items');
    await db.delete('m3u_episodes');
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _indexedForSearch.clear();
  }
}
