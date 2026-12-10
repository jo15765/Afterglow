import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/game_highlight.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/game_highlights.dart';
import 'package:nox_iptv/widgets/game_highlights_sheet.dart';

/// Sports Trak > a finished game > Highlights: the list, and OK handing the
/// player every video's link with the picked one first.
void main() {
  String fixture(String name) =>
      File('test/fixtures/highlights/$name').readAsStringSync();

  final game = SportsGame(
      id: '401892843',
      league: kSportsLeagues.firstWhere((l) => l.id == 'nhl'),
      start: DateTime.utc(2026, 12, 4),
      state: GameState.post,
      statusText: 'Final',
      home: const SportsTeam(
          id: '21',
          name: 'Toronto Maple Leafs',
          shortName: 'Maple Leafs',
          abbreviation: 'TOR'),
      away: const SportsTeam(
          id: '26',
          name: 'Florida Panthers',
          shortName: 'Panthers',
          abbreviation: 'FLA'));

  final highlights = GameHighlights.instance;
  (List<Channel>, int)? played;

  setUp(() {
    highlights.debugReset();
    played = null;
    debugPlayHighlights = (context, channels, start) async {
      played = (channels, start);
    };
    highlights.client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('api-web.nhle.com/v1/score/2026-12-03')) {
        return http.Response.bytes(utf8.encode(fixture('nhl_score.json')), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      if (url.contains('players.brightcove.net')) {
        return http.Response('x={policyKey:"KEY"}', 200);
      }
      if (url.contains('edge.api.brightcove.com')) {
        return http.Response(fixture('brightcove.json'), 200);
      }
      return http.Response('', 404);
    });
  });
  tearDown(() {
    highlights.debugReset();
    debugPlayHighlights = null;
  });

  Future<BuildContext> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: Builder(builder: (context) {
          page = context;
          return const SizedBox();
        }))));
    return page;
  }

  testWidgets('the list; OK plays the picked video, the others follow',
      (tester) async {
    final espn = (jsonDecode(fixture('espn_videos.json'))['videos'] as List)
        .cast<Map>()
        .map(espnHighlight)
        .whereType<GameHighlight>()
        .toList();
    highlights.summaryOf = (_) async => SportsGameSummary(videos: espn);
    final page = await pump(tester);
    await tester.runAsync(() async {
      // Fill the cache off the fake clock (real HTTP-shaped futures).
      await highlights.forGame(game);
    });
    showGameHighlights(page, game);
    await tester.pumpAndSettle();
    expect(find.text('Highlights · Panthers at Maple Leafs'), findsOneWidget);
    expect(find.text('Condensed game · FLA @ TOR'), findsOneWidget);
    expect(find.text('B. Marchand (FLA) · P1 01:37 · 1-0'), findsOneWidget);
    expect(find.textContaining('Marchand tallies goal'), findsOneWidget);

    // OK on the focused first row: the condensed game.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(played, isNotNull);
    final (channels, start) = played!;
    expect(start, 0);
    expect(channels, hasLength(7));
    expect(channels.first.name, 'Condensed game · FLA @ TOR');
    expect(channels.first.url, contains('/hls/'));
    expect(channels.every(isHighlightChannel), isTrue);
    expect(channels.every((c) => c.transientPlayback && !c.isLive), isTrue);
    expect(channels.last.url, contains('playlist.m3u8'), reason: 'ESPN');
    expect(find.text('Condensed game · FLA @ TOR'), findsNothing,
        reason: 'the list closed for the player');
  });

  testWidgets('nothing yet: says so, Close has the remote', (tester) async {
    highlights.client =
        MockClient((request) async => http.Response('nope', 500));
    highlights.summaryOf = (_) async => null;
    final page = await pump(tester);
    await tester.runAsync(() => highlights.forGame(game));
    showGameHighlights(page, game);
    await tester.pumpAndSettle();
    expect(find.textContaining('No highlights yet'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('No highlights yet'), findsNothing);
    expect(played, isNull);
  });
}
