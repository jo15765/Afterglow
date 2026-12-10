// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// cillfog (LOG-2VLXYL, 1241): his trimmed Dispatcharr's names carry no
// year ("WAR", "Warrior"), so Search's Year chip had nothing to filter by.
// The provider's own list does: Dispatcharr sends `year` + `release_date`
// on movies and `releaseDate` / `release_date` on shows.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/search_sort.dart';
import 'package:nox_iptv/services/search_title_groups.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/utils/catalog_year_filter.dart';
import 'package:nox_iptv/utils/provider_year.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('providerYearOf', () {
    test('dates, years and numbers', () {
      final cases = <Object?, int?>{
        '2026-01-15': 2026,
        '2026-01-15 00:00:00': 2026,
        '2026/1/5': 2026,
        '2026': 2026,
        ' 1983 ': 1983,
        2026: 2026,
        1983.0: 1983,
        '15/01/2026': 2026,
        '15.01.1999': 1999,
        // Nothing to go on.
        '0': null,
        0: null,
        '': null,
        null: null,
        '1970-01-01': null,
        '0000-00-00': null,
        '1899': null,
        '2100-01-01': null,
        'N/A': null,
        'Unknown': null,
        '20261': null,
        '2026-01-15abc': null,
        'Warrior 2026': null,
      };
      for (final MapEntry(key: raw, value: year) in cases.entries) {
        expect(providerYearOf(raw), year, reason: '$raw');
      }
    });

    test('an item: year, releaseDate, release_date, releasedate', () {
      expect(
          providerYearOfItem({'year': '2026', 'release_date': '1999'}), 2026);
      expect(
          providerYearOfItem({'year': '', 'release_date': '2025-03-01'}), 2025);
      expect(providerYearOfItem({'releaseDate': '2026-01-15'}), 2026);
      expect(providerYearOfItem({'releasedate': '2001-09-11'}), 2001);
      expect(providerYearOfItem({'year': '0', 'releaseDate': '0'}), isNull);
      expect(providerYearOfItem({'name': 'WAR'}), isNull);
    });
  });

  group('Xtream lists', () {
    late HttpServer server;
    late XtreamApiService api;
    setUp(() async {
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        final action = request.uri.queryParameters['action'];
        final body = switch (action) {
          // Dispatcharr's get_vod_streams item shape.
          'get_vod_streams' => [
              {'stream_id': 1, 'name': 'War', 'year': 1983, 'release_date': ''},
              {
                'stream_id': 2,
                'name': 'Warrior',
                'year': '',
                'release_date': '2026-01-15'
              },
              {
                'stream_id': 3,
                'name': 'Nothing',
                'year': '',
                'release_date': ''
              },
            ],
          // Dispatcharr's get_series item shape.
          'get_series' => [
              {
                'series_id': 1,
                'name': 'WAR',
                'releaseDate': '2026',
                'release_date': '2026'
              },
              {
                'series_id': 2,
                'name': 'Warrior Nun',
                'releaseDate': '2020-07-02'
              },
              {'series_id': 3, 'name': 'Old', 'releaseDate': '0'},
            ],
          _ => <Object>[],
        };
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body))
          ..close();
      });
      api = XtreamApiService(
          server: 'http://127.0.0.1:${server.port}',
          username: 'u',
          password: 'p',
          playlistId: 'p');
    });
    tearDown(() => server.close(force: true));

    test('movies and shows carry the provider year', () async {
      final movies = await api.getVodStreams('1', 'Movies');
      expect([for (final c in movies) c.providerYear], [1983, 2026, null]);
      expect([for (final c in movies) c.releaseDate], [null, null, null]);
      final shows = await api.getSeriesForCategory('1');
      expect([for (final s in shows) s.providerYear], [2026, 2020, null]);
      expect([for (final s in shows) s.releaseDate], [null, null, null]);
    });
  });

  test('the catalog keeps the provider year apart from TMDB\'s date', () async {
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('vesper-provyear-');
    final catalog = CatalogDatabase(databasePath: '${temp.path}/c.db');
    await catalog.upsertSeriesCategory('p', 'TV', [
      XtreamSeries(
          seriesId: 1,
          playlistId: 'p',
          name: 'WAR',
          categoryId: 'TV',
          providerYear: 2026),
    ]);
    await catalog.upsertVodCategory('p', 'Movies', [
      Channel(
          id: 'p::xt_vod_1',
          rawId: 'xt_vod_1',
          playlistId: 'p',
          name: '4K: War (1983)',
          group: 'Movies',
          url: 'http://x/1.mkv',
          providerYear: 1983),
    ]);
    final show = (await catalog.getSeriesCategory('p', 'TV')).single;
    expect(show.providerYear, 2026);
    expect(show.releaseDate, isNull);
    expect(show.knownYear, 2026);
    final movie = (await catalog.getVodCategory('p', 'Movies')).single;
    expect(movie.providerYear, 1983);
    expect(
        (await catalog.searchSeries('war', ['p'])).single.providerYear, 2026);
    await catalog.close();
    await temp.delete(recursive: true);
  });

  test('knownYear: provider year first, then TMDB', () {
    final s = XtreamSeries(
        seriesId: 1, playlistId: 'p', name: 'WAR', categoryId: 'TV');
    expect(s.knownYear, isNull);
    s.releaseDate = DateTime(2025, 5, 1);
    expect(s.knownYear, 2025);
    final p = XtreamSeries(
        seriesId: 1,
        playlistId: 'p',
        name: 'WAR',
        categoryId: 'TV',
        providerYear: 2026,
        releaseDate: DateTime(2025, 5, 1));
    expect(p.knownYear, 2026);
    // Survives the JSON caches.
    expect(XtreamSeries.fromJson(p.toJson()).providerYear, 2026);
  });

  group("cillfog's TV Shows through the provider year", () {
    // WAR: no year in the name, 2026 from the list; War (1983): the name.
    final shows = [
      XtreamSeries(
          seriesId: 1,
          playlistId: 'p',
          name: 'WAR',
          categoryId: 'TV',
          providerYear: 2026),
      XtreamSeries(
          seriesId: 2,
          playlistId: 'p',
          name: '4K: War (1983)',
          categoryId: 'TV',
          providerYear: 1999), // the name's year wins
      XtreamSeries(
          seriesId: 3,
          playlistId: 'p',
          name: 'Warrior Nun',
          categoryId: 'TV',
          providerYear: 2020),
    ];
    int? yearOf(XtreamSeries s) => searchTitleYear(s.name) ?? s.knownYear;

    test('two War cards, each with its own year', () {
      final groups = groupSearchTitles(shows,
          nameOf: (s) => s.name, yearOf: (s) => s.knownYear);
      expect([for (final g in groups) g.displayTitle],
          ['WAR (2026)', 'War (1983)', 'Warrior Nun (2020)']);
    });

    test('the Year chip counts them', () {
      final years = catalogYears(
          shows, catalogNameYears(shows, (s) => s.name), (s) => s.knownYear);
      expect(years, [2026, 1983, 2020]);
      final choices = catalogYearChoices(years);
      expect([for (final c in choices.decades) (c.filter.label, c.count)],
          [('2020s', 2), ('1980s', 1)]);
      expect(
          [for (final c in choices.years) c.filter.value], [2026, 2020, 1983]);
      expect(
          keepCatalogYear(shows, years, const CatalogYearFilter.decade(2020))
              .map((s) => s.name),
          ['WAR', 'Warrior Nun']);
    });

    test('Sort newest / oldest go by it', () {
      List<String> sorted(SearchSort sort) => [
            for (final s in sortSearchResults(shows, sort,
                name: (s) => s.name, year: yearOf))
              s.name
          ];
      expect(
          sorted(SearchSort.newest), ['WAR', 'Warrior Nun', '4K: War (1983)']);
      expect(
          sorted(SearchSort.oldest), ['4K: War (1983)', 'Warrior Nun', 'WAR']);
    });
  });
}
