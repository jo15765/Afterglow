import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Trakt / Simkl's film backfill reads every movie with a provider TMDB id
/// straight from the database: at 20 s after launch the in-memory catalog
/// holds only the categories the pre-load reached (cillfog, 2026-11-30).
void main() {
  sqfliteFfiInit();
  late Directory temp;
  late CatalogDatabase catalog;
  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper-tmdbids-');
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
  });
  tearDown(() async {
    await catalog.close();
    await temp.delete(recursive: true);
  });

  Channel film(String playlist, String id, String? tmdb) => Channel(
      id: '$playlist::$id',
      rawId: id,
      playlistId: playlist,
      name: id,
      group: 'Films',
      url: 'https://example.test/$playlist/$id.mkv',
      onDemand: true,
      tmdbId: tmdb);

  test('every film with a TMDB id, in every category of the playlists asked',
      () async {
    await catalog.upsertVodCategory('a', 'Action', [
      film('a', 'heat', '949'),
      film('a', 'none', null),
      film('a', 'zero', '0'),
      film('a', 'blank', ''),
    ]);
    await catalog
        .upsertVodCategory('a', 'Drama', [film('a', 'dune', '438631')]);
    await catalog.upsertVodCategory('b', 'Action', [film('b', 'other', '1')]);

    final ids = await catalog.vodTmdbIds(['a']);
    expect(ids.toSet(), {('a::heat', '949'), ('a::dune', '438631')});
    expect(await catalog.vodTmdbIds(const []), isEmpty);
  });
}
