import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_iptv_sources.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _meta = ArchiveMeta(
    id: 'tmdb:899082',
    type: ArchiveType.movie,
    name: 'Violent Night',
    year: '2022');

const _addon = ArchiveSource(
    manifestUrl: 'https://addon.example/manifest.json',
    name: 'Addon',
    searchCatalogsChecked: true,
    imdbResources: {
      'stream': ['movie', 'series']
    },
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'movies', name: 'Movies')
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('matching', () {
    bool match(String name, {String? tmdb, int? year, String? otherTmdb}) =>
        HubIptvSources.matches(
            key: 'violent night',
            tmdb: tmdb,
            year: 2022,
            name: name,
            otherTmdb: otherTmdb,
            otherYear: year);

    test('same title and year, provider decorations ignored', () {
      expect(match('EN - Violent Night (2022) 4K', year: 2022), isTrue);
      expect(match('Violent Night', year: 2023), isTrue);
      expect(match('Violent Night'), isTrue);
    });
    test('another year or another title is not the same film', () {
      expect(match('Violent Night', year: 1998), isFalse);
      expect(match('Violent Night 2', year: 2022), isFalse);
    });
    test('a TMDB id on both sides decides', () {
      expect(match('Some other name', tmdb: '1', otherTmdb: '1'), isTrue);
      expect(match('Violent Night', tmdb: '1', otherTmdb: '2'), isFalse);
    });
    test('spaces don\'t make another title; the year still decides', () {
      // cillfog (LOG-ZDAGD9): a film the Movies tab played found no copy.
      bool spider(String name, {int? year}) => HubIptvSources.matches(
          key: 'spider man brand new day',
          tmdb: null,
          year: 2026,
          name: name,
          otherTmdb: null,
          otherYear: year);
      expect(spider('Spiderman: Brand New Day (2026)', year: 2026), isTrue);
      expect(spider('EN - Spider-Man: Brand New Day 4K'), isTrue);
      expect(spider('Spiderman: Brand New Day', year: 2002), isFalse);
      expect(spider('Spider-Man: No Way Home', year: 2026), isFalse);
      expect(
          HubIptvSources.mismatch(
              key: 'violent night',
              tmdb: null,
              year: 2022,
              name: 'Violent Night',
              otherTmdb: null,
              otherYear: 1998),
          'other year');
    });
    test('helpers', () {
      expect(HubIptvSources.tmdbOf(_meta), '899082');
      expect(HubIptvSources.yearOf('2019–2023'), 2019);
      expect(HubIptvSources.episodeInName('S1E3 — Pilot'), 3);
      expect(HubIptvSources.episodeInName('Show S02E10 1080p'), 10);
      expect(HubIptvSources.episodeInName('Show 1x07'), 7);
      expect(HubIptvSources.episodeInName('Pilot'), isNull);
    });
  });

  test('a bare year after the title is the year, not part of the title', () {
    // cillfog (LOG-DJBEBQ): the Movies tab's copy was "other title".
    String? odyssey(String name, {int year = 2026}) => HubIptvSources.mismatch(
        key: 'the odyssey',
        tmdb: null,
        year: year,
        name: name,
        otherTmdb: null,
        otherYear: null);
    expect(odyssey('The Odyssey 2026'), isNull);
    expect(odyssey('EN - The Odyssey - 2026 4K'), isNull);
    expect(odyssey('The Odyssey 1997'), 'other year');
    expect(odyssey('The Odyssey 2026 Directors Cut'), 'other title');
    // A year that belongs to the title stays part of it.
    String? film(String key, String name, int year) => HubIptvSources.mismatch(
        key: key,
        tmdb: null,
        year: year,
        name: name,
        otherTmdb: null,
        otherYear: null);
    expect(film('blade runner', 'Blade Runner 2049', 1982), isNotNull);
    expect(film('wonder woman', 'Wonder Woman 1984', 2017), isNotNull);
    expect(
        HubIptvSources.mismatch(
            key: 'blade runner',
            tmdb: null,
            year: null,
            name: 'Blade Runner 2049',
            otherTmdb: null,
            otherYear: null),
        'other title');
    expect(film('wonder woman 1984', 'Wonder Woman 1984 2020', 2020), isNull);
    expect(film('2012', '2012 2009', 2009), isNull);
    expect(HubIptvSources.startsLike('EN - The Odyssey 2026', 'the odyssey'),
        isTrue);
    expect(HubIptvSources.startsLike('2001: A Space Odyssey', 'the odyssey'),
        isFalse);
  });

  group('which catalog rows are copies', () {
    // cillfog (LOG-66V8L3, Dispatcharr): both kept copies answered 404 while
    // the Movies tab played the film; the catalog keeps rows of categories
    // the provider stopped listing, and a stored date can be another film's.
    Channel row(String id, String name, String group, {DateTime? date}) =>
        Channel(
            id: 'pl::$id',
            rawId: id,
            playlistId: 'pl',
            name: name,
            group: group,
            url: 'http://iptv.example/movie/u/p/$id.mkv',
            releaseDate: date);
    String? verdict(Channel c, Set<String>? listed) =>
        HubIptvSources.copyMismatch(
            key: 'violent night',
            tmdb: null,
            year: 2022,
            copy: c,
            listed: listed);

    test('a category the provider no longer lists is not a copy', () {
      final listed = {'EN | Action'};
      expect(
          verdict(
              row('xt_vod_1', 'Violent Night (2022)', 'EN | Action'), listed),
          isNull);
      expect(
          verdict(row('xt_vod_2', 'Violent Night (2022)', 'EN | Old Action'),
              listed),
          'unlisted category');
      // Not known (M3U, list not loaded): kept as before.
      expect(verdict(row('xt_vod_2', 'Violent Night (2022)', 'Old'), null),
          isNull);
      // The title still decides first.
      expect(verdict(row('xt_vod_3', 'Silent Night (2022)', 'Old'), listed),
          'other title');
    });

    test("the year in the provider's title wins over a stored date", () {
      final stamped = DateTime(1998, 5, 1);
      expect(
          verdict(row('xt_vod_1', 'Violent Night (2022)', 'A', date: stamped),
              null),
          isNull);
      expect(
          verdict(row('xt_vod_1', 'Violent Night', 'A', date: stamped), null),
          'other year');
      expect(HubIptvSources.copyYear('Violent Night [2022]', stamped.year), 2022);
      expect(HubIptvSources.copyYear('Violent Night', stamped.year), 1998);
      expect(HubIptvSources.copyYear('Violent Night', null), isNull);
    });
  });

  test('IPTV copies join the Sources list only when the switch is on',
      () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_addon.toJson()])
    });
    final storage = StorageService();
    await storage.init();
    final api = ArchiveApiService(
        client: MockClient((r) async => http.Response(
            jsonEncode({
              'streams': [
                {
                  'url': 'https://media.example/addon.mkv',
                  'name': 'Addon 1080p'
                }
              ]
            }),
            200)));
    final hub = ArchiveService(storage, api: api);
    var asked = 0;
    hub.iptvStreams = (meta, episode, active) async {
      asked++;
      return const [
        ArchiveStream(
            url: 'http://iptv.example/movie/u/p/1.mkv',
            name: 'IPTV 4K',
            title: 'EN - Violent Night (2022) 4K\nHome')
      ];
    };

    var options = await hub.streams(_addon, _meta);
    expect(asked, 0);
    expect(
        options.map((o) => o.stream.url), ['https://media.example/addon.mkv']);

    await hub.setIptvSources(true);
    options = await hub.streams(_addon, _meta);
    expect(asked, 1);
    expect(options.map((o) => o.stream.url).toSet(), {
      'https://media.example/addon.mkv',
      'http://iptv.example/movie/u/p/1.mkv',
    });
    final iptv =
        options.firstWhere((o) => ArchiveService.isIptvSource(o.source));
    expect(iptv.source.name, 'IPTV');
    hub.dispose();
  });
}
