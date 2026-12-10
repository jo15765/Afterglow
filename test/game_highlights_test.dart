import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/game_highlight.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/game_highlights.dart';

/// Sports Trak > a finished game > Highlights (owner, 2026-12-04, from Nuvio
/// One's list). The fixtures are real answers (2026-12-03 FLA @ TOR, 2026
/// World Series game 2), trimmed.
void main() {
  String fixture(String name) =>
      File('test/fixtures/highlights/$name').readAsStringSync();

  SportsLeague league(String id) =>
      kSportsLeagues.firstWhere((l) => l.id == id);

  SportsTeam team(String id, String name, String short, String abbrev) =>
      SportsTeam(id: id, name: name, shortName: short, abbreviation: abbrev);

  SportsGame game(
          String leagueId, SportsTeam away, SportsTeam home, DateTime start,
          {GameState state = GameState.post}) =>
      SportsGame(
          id: '401892843',
          league: league(leagueId),
          start: start,
          state: state,
          statusText: 'Final',
          home: home,
          away: away);

  final flaTor = game(
      'nhl',
      team('26', 'Florida Panthers', 'Panthers', 'FLA'),
      team('21', 'Toronto Maple Leafs', 'Maple Leafs', 'TOR'),
      DateTime.utc(2026, 12, 4));

  final tbMil = game(
      'mlb',
      team('30', 'Tampa Bay Rays', 'Rays', 'TB'),
      team('8', 'Milwaukee Brewers', 'Brewers', 'MIL'),
      DateTime.utc(2026, 10, 25));

  test('ESPN videos: the HLS link, duration, a clip', () {
    final videos =
        (jsonDecode(fixture('espn_videos.json'))['videos'] as List).cast<Map>();
    final h = espnHighlight(videos.first)!;
    expect(h.url, contains('playlist.m3u8'));
    expect(h.source, 'ESPN');
    expect(h.kind, HighlightKind.play);
    expect(h.duration, const Duration(seconds: 29));
    expect(h.title, contains('Marchand'));
    expect(h.thumbnail, startsWith('https://'));
    expect(espnHighlight({'headline': 'No link'}), isNull);
    expect(
        espnHighlight({
          'id': 1,
          'headline': 'Highlights: Panthers vs. Maple Leafs',
          'links': {
            'source': {'href': 'https://x/a.mp4'}
          }
        })!
            .kind,
        HighlightKind.recap);
  });

  test("the leagues' day of a game", () {
    // 7 PM Eastern = midnight UTC the next day.
    expect(highlightDates(DateTime.utc(2026, 12, 4)),
        ['2026-12-03', '2026-12-04']);
    // An afternoon game: one day.
    expect(highlightDates(DateTime.utc(2026, 12, 3, 18)), ['2026-12-03']);
  });

  test('NHL: condensed game, recap, every goal; French versions', () {
    final list = nhlHighlights(fixture('nhl_score.json'), flaTor)!;
    expect(list.map((h) => h.kind), [
      HighlightKind.condensed,
      HighlightKind.recap,
      HighlightKind.play,
      HighlightKind.play,
      HighlightKind.play,
    ]);
    expect(list.first.brightcoveId, '6409247618112');
    expect(list[1].brightcoveId, '6409246460112');
    expect(list.first.title, contains('FLA @ TOR'));
    expect(list[2].title, 'B. Marchand (FLA) · P1 01:37 · 1-0');
    expect(list[2].brightcoveId, '6409237995112');
    expect(list.every((h) => h.url == null && h.source == 'NHL'), isTrue);

    final fr = nhlHighlights(fixture('nhl_score.json'), flaTor, french: true)!;
    expect(fr[2].brightcoveId, '6409238901112');

    // ESPN's short abbreviation for the Devils.
    final njOtt = game(
        'nhl',
        team('11', 'New Jersey Devils', 'Devils', 'NJ'),
        team('14', 'Ottawa Senators', 'Senators', 'OTT'),
        DateTime.utc(2026, 12, 4));
    final devils = nhlHighlights(fixture('nhl_score.json'), njOtt)!;
    expect(devils.first.title, contains('NJD @ OTT'));

    // Not on that day: null (the next day is tried).
    final other = game(
        'nhl',
        team('1', 'Boston Bruins', 'Bruins', 'BOS'),
        team('2', 'Buffalo Sabres', 'Sabres', 'BUF'),
        DateTime.utc(2026, 12, 4));
    expect(nhlHighlights(fixture('nhl_score.json'), other), isNull);
  });

  test('MLB: the game by its teams, condensed game, recap, clips', () {
    expect(mlbGamePk(fixture('mlb_schedule.json'), tbMil), 849802);
    final swapped = game('mlb', tbMil.home, tbMil.away, tbMil.start);
    expect(mlbGamePk(fixture('mlb_schedule.json'), swapped), isNull,
        reason: 'home and away must match');
    final list = mlbHighlights(fixture('mlb_content.json'));
    expect(list.map((h) => h.kind), [
      HighlightKind.condensed,
      HighlightKind.recap,
      HighlightKind.play,
    ]);
    expect(list.first.title, startsWith('Condensed Game'));
    expect(list.first.duration, const Duration(minutes: 26, seconds: 26));
    expect(list.first.url, endsWith('.m3u8'));
    expect(list.every((h) => h.source == 'MLB'), isTrue);
    expect(list.last.thumbnail, startsWith('https://'));
  });

  test('Brightcove: the HTTPS HLS link; the key from the player', () {
    expect(brightcoveSource(fixture('brightcove.json')),
        allOf(startsWith('https://'), contains('/hls/')));
    expect(
        brightcovePolicyKey('var a={accountId:"1",policyKey:"BCpkAbc-_1",x:2}'),
        'BCpkAbc-_1');
    expect(brightcovePolicyKey('nothing here'), isNull);
    // MP4 only: the tallest up to 1080.
    final mp4 = jsonEncode({
      'sources': [
        {'container': 'MP4', 'height': 2160, 'src': 'https://x/2160.mp4'},
        {'container': 'MP4', 'height': 720, 'src': 'https://x/720.mp4'},
        {'container': 'MP4', 'height': 1080, 'src': 'https://x/1080.mp4'},
        {'container': 'MP4', 'height': 1080, 'src': 'http://x/plain.mp4'},
      ]
    });
    expect(brightcoveSource(mp4), 'https://x/1080.mp4');
  });

  test('official first, kinds in order, one copy of each link', () {
    GameHighlight h(String id, HighlightKind kind, String source,
            [String? url]) =>
        GameHighlight(
            id: id,
            title: id,
            kind: kind,
            source: source,
            url: url ?? 'https://x/$id');
    final merged = mergeHighlights([
      h('goal1', HighlightKind.play, 'NHL'),
      h('recap', HighlightKind.recap, 'NHL'),
      h('condensed', HighlightKind.condensed, 'NHL'),
    ], [
      h('espn-recap', HighlightKind.recap, 'ESPN'),
      h('save', HighlightKind.play, 'ESPN'),
      h('dup', HighlightKind.play, 'ESPN', 'https://x/goal1'),
    ]);
    expect(merged.map((x) => x.id),
        ['condensed', 'recap', 'espn-recap', 'goal1', 'save']);
  });

  test('offered: finished ESPN games only', () {
    expect(GameHighlights.offered(flaTor), isTrue);
    expect(
        GameHighlights.offered(game(
            'nhl', flaTor.away, flaTor.home, flaTor.start,
            state: GameState.live)),
        isFalse);
    final cfl = game('cfl', flaTor.away, flaTor.home, flaTor.start);
    expect(GameHighlights.offered(cfl), isFalse);
  });

  // Alpha 1195 review part 2, H3: an empty short name matched every team.
  test('MLB: a team without a short name matches only by its name', () {
    final noShort = game('mlb', team('30', 'Tampa Bay Rays', '', 'TB'),
        team('8', 'Milwaukee Brewers', '', 'MIL'), DateTime.utc(2026, 10, 25));
    final other = jsonEncode({
      'dates': [
        {
          'games': [
            {
              'gamePk': 1,
              'gameDate': '2026-10-25T00:00:00Z',
              'teams': {
                'home': {
                  'team': {'name': 'Boston Red Sox'}
                },
                'away': {
                  'team': {'name': 'New York Yankees'}
                }
              }
            },
            {
              'gamePk': 2,
              'gameDate': '2026-10-25T00:00:00Z',
              'teams': {
                'home': {
                  'team': {'name': 'Milwaukee Brewers'}
                },
                'away': {
                  'team': {'name': 'Tampa Bay Rays'}
                }
              }
            }
          ]
        }
      ]
    });
    expect(mlbGamePk(other, noShort), 2);
  });

  group('the service', () {
    final highlights = GameHighlights.instance;
    setUp(highlights.debugReset);
    tearDown(highlights.debugReset);

    test(
        'an NHL game: league videos first, ESPN clips after; NHL links '
        'asked for at play time', () async {
      final asked = <String>[];
      var keyReads = 0;
      highlights.client = MockClient((request) async {
        final url = request.url.toString();
        asked.add(url);
        if (url.contains('api-web.nhle.com/v1/score/2026-12-03')) {
          return http.Response(fixture('nhl_score.json'), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        if (url.contains('players.brightcove.net')) {
          keyReads++;
          return http.Response('x={policyKey:"KEY$keyReads"}', 200);
        }
        if (url.contains('edge.api.brightcove.com')) {
          // The first key stopped working: refused once.
          if (request.headers['Accept'] == 'application/json;pk=KEY1') {
            return http.Response('{"error_code":"INVALID_POLICY_KEY"}', 401);
          }
          return http.Response(fixture('brightcove.json'), 200);
        }
        return http.Response('', 404);
      });
      final espn = (jsonDecode(fixture('espn_videos.json'))['videos'] as List)
          .cast<Map>()
          .map(espnHighlight)
          .whereType<GameHighlight>()
          .toList();
      highlights.summaryOf = (_) async => SportsGameSummary(videos: espn);

      final list = await highlights.forGame(flaTor);
      expect(list.map((h) => h.source).toList(),
          ['NHL', 'NHL', 'NHL', 'NHL', 'NHL', 'ESPN', 'ESPN']);
      expect(list.first.kind, HighlightKind.condensed);
      // Kept: asked once.
      final before = asked.length;
      expect(await highlights.forGame(flaTor), same(list));
      expect(asked.length, before);

      final url = await highlights.resolve(list.first);
      expect(url, contains('/hls/'));
      expect(keyReads, 2, reason: 'a refused key is read again once');
      // An ESPN clip plays its own link.
      expect(await highlights.resolve(list.last), list.last.url);
    });

    // Alpha 1195 review part 2, H1: a source that failed isn't kept (the
    // next open asks again instead of an empty list for 10 minutes).
    test('a failed lookup is not kept', () async {
      var down = true;
      var scoreAsks = 0;
      highlights.client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('api-web.nhle.com/v1/score/')) {
          scoreAsks++;
          if (down) throw const SocketException('no network');
          if (url.contains('2026-12-03')) {
            return http.Response(fixture('nhl_score.json'), 200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }
        }
        return http.Response('', 404);
      });
      highlights.summaryOf = (_) async => const SportsGameSummary();
      expect(await highlights.forGame(flaTor), isEmpty);
      down = false;
      final again = await highlights.forGame(flaTor);
      expect(again, isNotEmpty);
      expect(scoreAsks, greaterThan(1));
    });

    // H2: the list resolves every NHL video at once: NHL's player script
    // (the Brightcove key) is read once, not once per video.
    test("NHL's key is read once for videos resolved together", () async {
      var keyReads = 0;
      highlights.client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('api-web.nhle.com/v1/score/2026-12-03')) {
          return http.Response(fixture('nhl_score.json'), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        if (url.contains('players.brightcove.net')) {
          keyReads++;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return http.Response('x={policyKey:"KEY"}', 200);
        }
        if (url.contains('edge.api.brightcove.com')) {
          return http.Response(fixture('brightcove.json'), 200);
        }
        return http.Response('', 404);
      });
      highlights.summaryOf = (_) async => const SportsGameSummary();
      final nhl = (await highlights.forGame(flaTor))
          .where((h) => h.brightcoveId != null)
          .toList();
      expect(nhl.length, greaterThan(1));
      final urls = await Future.wait(nhl.map(highlights.resolve));
      expect(urls, everyElement(contains('/hls/')));
      expect(keyReads, 1);
    });

    test('no league or ESPN videos: empty, never an error', () async {
      highlights.client =
          MockClient((request) async => http.Response('nope', 500));
      highlights.summaryOf = (_) async => null;
      expect(await highlights.forGame(flaTor), isEmpty);
      expect(await highlights.forGame(tbMil), isEmpty);
    });
  });
}
