import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/trending_match.dart';
import 'package:nox_iptv/services/tmdb_enrichment_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/title_search.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner's Homatics, LOG-R9AZZH: after a profile switch What's New searched
/// the 131k-movie catalog once per trending title, ~50 times, 48 s in all,
/// while Movies and Search waited for the database.
TmdbTrendingItem _item(String id, String title, {int year = 2026}) => (
      tmdbId: id,
      title: title,
      originalTitle: null,
      releaseDate: DateTime(year, 3, 1),
      posterUrl: null,
      backdropUrl: null,
    );

Channel _movie(String id, String name, {String group = 'Movies'}) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: group,
    url: 'https://example.test/$id.mkv',
    onDemand: true);

Future<void> _seed(CatalogDatabase catalog, List<Channel> movies) =>
    catalog.writeM3uRows(vod: [
      for (final c in movies) CatalogDatabase.vodRow(c.group, c, importMark: 1)
    ], episodes: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  late CatalogDatabase catalog;
  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper-wn-once-');
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
  });
  tearDown(() async {
    await catalog.close();
    await temp.delete(recursive: true);
  });

  Future<List<String>> match(List<TmdbTrendingItem> items,
      {bool Function(TitleCandidate)? hidden,
      Set<String> claimed = const {}}) async {
    final terms = [for (final i in items) TitleSearch(i.title).terms];
    final picks = await matchTrending(
        items: items,
        terms: terms,
        rows: await catalog.vodTitleCandidates(terms, ['p']),
        claimed: claimed,
        hidden: hidden ?? (_) => false);
    return [for (final p in picks) '${p.item.tmdbId}=${p.row.id}'];
  }

  test('one pass finds every title of the page, by the same rules', () async {
    await _seed(catalog, [
      _movie('1', 'The Navigator: A Medieval Odyssey - 1988'),
      _movie('2', 'EN - The Fantastic 4: First Steps (2025)'),
      _movie('3', 'Hexed (1993)'),
      _movie('4', '4K-EN - The Odyssey (2026)'),
      _movie('5', 'FR - Élite'),
      // A common word: far more than the 40 rows a search used to return.
      for (var i = 0; i < 60; i++) _movie('x$i', 'Steps of Fear $i'),
      _movie('6', 'Steps (2026)'),
    ]);
    expect(
        await match([
          _item('10', 'The Odyssey'),
          _item('11', 'Steps'),
          _item('12', 'Hexed'),
          _item('13', 'Élite'),
          _item('14', 'Nowhere To Be Found'),
        ]),
        ['10=p::4', '11=p::6', '13=p::5']);
  });

  test(
      'a title of two letters reads only short names, not a third of the catalog',
      () async {
    await _seed(catalog, [
      _movie('1', 'It (2017)'),
      _movie('2', 'Kitchen Nightmares USA'),
      _movie('3', 'The City of Lost Children'),
      _movie('4', 'EN - Us (2019)'),
      _movie('5', 'Business Class'),
    ]);
    final rows = await catalog.vodTitleCandidates([
      ['it'],
      ['us'],
    ], [
      'p'
    ]);
    final ids = {for (final r in rows) r.id};
    expect(ids, containsAll(['p::1', 'p::4']));
    // Long names holding the letters stay in the database.
    expect(ids, isNot(contains('p::2')));
    expect(ids, isNot(contains('p::3')));
  });

  test('a hidden copy gives way to another, and a row is used once', () async {
    await _seed(catalog, [
      _movie('1', 'Sinners (2025)', group: 'Adults'),
      _movie('2', 'Sinners (2025)'),
    ]);
    expect(
        await match([_item('1', 'Sinners', year: 2025)],
            hidden: (r) => r.group == 'Adults'),
        ['1=p::2']);
    // Two TMDB films of one name: the second gets the other copy.
    expect(
        await match([
          _item('1', 'Sinners', year: 2025),
          _item('2', 'Sinners', year: 2025),
        ]),
        ['1=p::1', '2=p::2']);
    expect(
        await match([_item('1', 'Sinners', year: 2025)],
            claimed: {'p::1', 'p::2'}),
        isEmpty);
  });

  test('another profile and back never matches the catalog twice', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    await storage.setViewerProfiles([
      for (final id in [AppConstants.mainViewerId, 'wife'])
        ViewerProfile(
            id: id,
            name: id,
            colorIndex: 1,
            isRestricted: false,
            createdAt: DateTime(2026)),
    ]);
    await storage.setTmdbApiKey('key');
    final manager = PlaylistManager(storage, catalog);
    var pages = 0;
    manager.tmdbClient = MockClient((request) async {
      final movies = request.url.path.contains('/trending/movie/');
      final first = request.url.queryParameters['page'] == '1';
      if (request.url.path.contains('/trending/')) pages++;
      return http.Response(
          jsonEncode({
            'results': [
              if (movies && first) ...[
                {'id': 1, 'title': 'Sinners', 'release_date': '2025-04-01'},
                {'id': 2, 'title': 'Hexed', 'release_date': '2026-04-01'},
              ]
            ]
          }),
          200);
    });
    await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'p',
        mode: 'xtream',
        xtreamServer: 'http://127.0.0.1:1',
        xtreamUsername: 'u',
        xtreamPassword: 'x',
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await _seed(catalog, [
      _movie('1', 'Sinners (2025)', group: 'Hers'),
      _movie('2', 'Hexed (2026)', group: 'His'),
    ]);

    Future<void> switchTo(String id) async {
      await storage.setActiveViewerId(id);
      manager.applyActiveViewer();
    }

    await switchTo('wife');
    await manager.setGroupHidden('p', 'His', true, loadImmediately: false);
    await switchTo(AppConstants.mainViewerId);
    await manager.setGroupHidden('p', 'Hers', true, loadImmediately: false);

    await manager.refreshWhatsNewTmdbIfDue();
    expect(storage.getWhatsNewVodIds(), ['p::2']);
    final afterMain = pages;
    expect(afterMain, greaterThan(0));

    // Main's list is all hidden for her: hers is made, once.
    await switchTo('wife');
    expect(storage.getWhatsNewVodIds(), ['p::2'], reason: "Main's, until then");
    await manager.whatsNewVod();
    while (storage.getOwnWhatsNewVodIds().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(storage.getWhatsNewVodIds(), ['p::1']);
    final afterBoth = pages;
    expect(afterBoth, greaterThan(afterMain));

    for (var i = 0; i < 3; i++) {
      await switchTo(AppConstants.mainViewerId);
      expect((await manager.whatsNewVod()).single.id, 'p::2');
      await switchTo('wife');
      expect((await manager.whatsNewVod()).single.id, 'p::1');
      await manager.refreshWhatsNewTmdbIfDue();
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(pages, afterBoth);
    // Neither list goes to another device.
    expect(storage.exportForSync().keys.where((k) => k.contains('whats_new_')),
        isEmpty);
    expect(
        storage.exportForBackup().keys.where((k) => k.contains('whats_new_')),
        isEmpty);
  });
}
