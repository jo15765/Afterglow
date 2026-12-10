// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/programme_art.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/programme_art_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A fake TMDB: [tv] / [movie] = search results by query.
MockClient fakeTmdb(
    {Map<String, List<Map<String, Object?>>> tv = const {},
    Map<String, List<Map<String, Object?>>> movie = const {},
    List<Uri>? asked,
    int limitedFirst = 0}) {
  var limited = limitedFirst;
  return MockClient((req) async {
    asked?.add(req.url);
    if (limited > 0) {
      limited--;
      return http.Response('', 429, headers: {'retry-after': '1'});
    }
    final path = req.url.path;
    final query = req.url.queryParameters['query'] ?? '';
    if (path == '/3/search/tv') {
      return http.Response.bytes(
          utf8.encode(jsonEncode({'results': tv[query] ?? []})), 200);
    }
    if (path == '/3/search/movie') {
      return http.Response.bytes(
          utf8.encode(jsonEncode({'results': movie[query] ?? []})), 200);
    }
    if (path.endsWith('/images')) {
      return http.Response(
          jsonEncode({
            'logos': [
              {'iso_639_1': 'en', 'file_path': '/logo.png'}
            ]
          }),
          200);
    }
    return http.Response('', 404);
  });
}

Map<String, Object?> show(String name,
        {int id = 1,
        String? backdrop = '/b.jpg',
        String date = '2005-04-12',
        num popularity = 10}) =>
    {
      'id': id,
      'name': name,
      'original_name': name,
      'first_air_date': date,
      'backdrop_path': backdrop,
      'popularity': popularity,
    };

void main() {
  group('which titles are asked', () {
    test('generic listings, idle events and games are never asked', () {
      for (final t in [
        'News',
        'Paid Programming',
        'No program data',
        'Movie',
        'SIGN OFF',
        'No event',
        'No game at this time',
        'TBA',
        '',
        'Leafs vs Canadiens',
        'NBA: Lakers @ Celtics',
        'Arsenal v Chelsea',
      ]) {
        expect(ProgrammeArt.lookupTitle(t), isNull, reason: t);
      }
    });

    test('tags come off, the title stays', () {
      expect(
          ProgrammeArt.lookupTitle('New: Deadliest Catch'), 'Deadliest Catch');
      expect(ProgrammeArt.lookupTitle('LIVE - Hockey Night'), 'Hockey Night');
      expect(ProgrammeArt.lookupTitle('Survivor (New)'), 'Survivor');
      expect(ProgrammeArt.withoutEpisode('Deadliest Catch: Runaway Train'),
          'Deadliest Catch');
      expect(ProgrammeArt.withoutEpisode('Friends S02E04'), 'Friends');
      expect(ProgrammeArt.withoutEpisode('Friends'), isNull);
    });
  });

  group('matching', () {
    test('an exact title, case and accents aside, is taken', () async {
      final art = ProgrammeArt(
          client: fakeTmdb(tv: {
        'Pokemon': [show('Pokémon', backdrop: '/poke.jpg')]
      }));
      expect(await art.matchBackdrop('Pokemon', 'k'), '/poke.jpg');
    });

    test('a near title is not', () async {
      final art = ProgrammeArt(
          client: fakeTmdb(tv: {
        'Deadliest Catch': [show('Deadliest Catch: The Bait')]
      }));
      expect(await art.matchBackdrop('Deadliest Catch', 'k'), isNull);
    });

    test('the episode part comes off when the full title has no match',
        () async {
      final art = ProgrammeArt(
          client: fakeTmdb(tv: {
        'Deadliest Catch': [show('Deadliest Catch', backdrop: '/dc.jpg')]
      }));
      expect(await art.matchBackdrop('Deadliest Catch: Runaway Train', 'k'),
          '/dc.jpg');
    });

    test('a show first, then a film; a year in the title must agree', () async {
      final art = ProgrammeArt(
          client: fakeTmdb(movie: {
        'Heat': [
          {
            'id': 9,
            'title': 'Heat',
            'original_title': 'Heat',
            'release_date': '1995-12-15',
            'backdrop_path': '/heat.jpg',
          }
        ]
      }));
      expect(await art.matchBackdrop('Heat', 'k'), '/heat.jpg');
      expect(await art.matchBackdrop('Heat (1995)', 'k'), '/heat.jpg');
      expect(await art.matchBackdrop('Heat (2013)', 'k'), isNull);
    });

    test('two exact matches: the more popular, nothing guessed', () async {
      final art = ProgrammeArt(
          client: fakeTmdb(tv: {
        'Shameless': [
          show('Shameless', id: 1, backdrop: '/uk.jpg', popularity: 5),
          show('Shameless', id: 2, backdrop: '/us.jpg', popularity: 50),
        ]
      }));
      expect(await art.matchBackdrop('Shameless', 'k'), '/us.jpg');
    });
  });

  group('cache', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('one request per title, kept and read back', () async {
      final storage = StorageService();
      await storage.init();
      final asked = <Uri>[];
      final art = ProgrammeArt(
          client: fakeTmdb(asked: asked, tv: {
        'Survivor': [show('Survivor', backdrop: '/s.jpg')]
      }));
      art.use(storage);
      var heard = 0;
      art.addListener(() => heard++);
      art.want('Survivor', apiKey: 'k');
      art.want('New: Survivor', apiKey: 'k');
      await pumpEventQueue();
      expect(art.peek('Survivor')?.backdropPath, '/s.jpg');
      expect(asked.where((u) => u.path == '/3/search/tv'), hasLength(1));
      expect(heard, 1);
      art.want('Survivor', apiKey: 'k');
      await pumpEventQueue();
      expect(asked.where((u) => u.path == '/3/search/tv'), hasLength(1));

      // A miss is kept too.
      art.want('Nothing Like It', apiKey: 'k');
      await pumpEventQueue();
      final before = asked.length;
      art.want('Nothing Like It', apiKey: 'k');
      await pumpEventQueue();
      expect(asked.length, before);

      await art.save();
      final again = ProgrammeArt(client: fakeTmdb(asked: asked));
      again.use(storage);
      expect(again.peek('Survivor')?.backdropPath, '/s.jpg');
      expect(again.cached, 2);
    });

    test('entries older than 30 days are dropped when read', () async {
      final storage = StorageService();
      await storage.init();
      var now = DateTime(2026, 12, 7);
      final art = ProgrammeArt(
          now: () => now,
          client: fakeTmdb(tv: {
            'Survivor': [show('Survivor')]
          }));
      art.use(storage);
      art.want('Survivor', apiKey: 'k');
      await pumpEventQueue();
      await art.save();
      now = now.add(const Duration(days: 31));
      final later = ProgrammeArt(now: () => now, client: fakeTmdb());
      later.use(storage);
      expect(later.peek('Survivor'), isNull);
      expect(later.cached, 0);
    });

    test('the logo is asked only where one shows', () async {
      final asked = <Uri>[];
      final art = ProgrammeArt(
          client: fakeTmdb(asked: asked, tv: {
        'Survivor': [show('Survivor')]
      }));
      art.want('Survivor', apiKey: 'k');
      await pumpEventQueue();
      expect(art.peek('Survivor')?.logoPath, isNull);
      expect(asked.where((u) => u.path.endsWith('/images')), isEmpty);
      art.want('Survivor', apiKey: 'k', logo: true);
      await pumpEventQueue();
      expect(art.peek('Survivor')?.logoPath, '/logo.png');
      expect(art.peek('Survivor')?.logoUrl(300), contains('/logo.png'));
    });

    test('TMDB\'s 429 waits, then asks again', () async {
      final art = ProgrammeArt(
          client: fakeTmdb(limitedFirst: 1, tv: {
        'Survivor': [show('Survivor', backdrop: '/s.jpg')]
      }));
      art.want('Survivor', apiKey: 'k');
      await pumpEventQueue();
      expect(art.peek('Survivor'), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await pumpEventQueue();
      expect(art.peek('Survivor')?.backdropPath, '/s.jpg');
    });

    test('no key: nothing is asked', () async {
      final asked = <Uri>[];
      final art = ProgrammeArt(client: fakeTmdb(asked: asked));
      art.want('Survivor', apiKey: '');
      art.want('Survivor', apiKey: '   ');
      await pumpEventQueue();
      expect(asked, isEmpty);
    });
  });

  group('ProgrammeArtBuilder', () {
    Future<List<Object?>> built(WidgetTester tester,
        {String? key, bool? switchOn}) async {
      SharedPreferences.setMockInitialValues({
        if (key != null) AppConstants.keyTmdbApiKey: key,
        if (switchOn != null) AppConstants.keyProgrammeArt: switchOn,
      });
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      final seen = <Object?>[];
      await tester.pumpWidget(ChangeNotifierProvider<AppPreferences>.value(
        value: prefs,
        child: MaterialApp(
          home: ProgrammeArtBuilder(
            title: 'A Title Nobody Has',
            builder: (context, art) {
              seen.add(art);
              return const Text('logo');
            },
          ),
        ),
      ));
      return seen;
    }

    testWidgets('no key: the place keeps its own look', (tester) async {
      final seen = await built(tester);
      expect(seen, [null]);
      expect(find.text('logo'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(ProgrammeArtBuilder),
              matching: find.byType(ListenableBuilder)),
          findsNothing);
    });

    testWidgets('switch off: the same', (tester) async {
      final seen = await built(tester, key: 'abc', switchOn: false);
      expect(seen, [null]);
      expect(
          find.descendant(
              of: find.byType(ProgrammeArtBuilder),
              matching: find.byType(ListenableBuilder)),
          findsNothing);
    });
  });
}
