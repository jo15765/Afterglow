import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/sports_db_source.dart';

/// A user via the owner (2026-12-01): "English RFL (Rugby Football League)
/// ... Super League and Championship leagues, games and teams". ESPN's rugby
/// league is the NRL only; TheSportsDB has both (4415 / 4589). The events
/// below are the shape TheSportsDB gave for the 2026 Grand Finals.
void main() {
  List<SportsGame> parse(String league, Map<String, Object?> event) =>
      parseSportsDbEvents((
        jsonEncode({
          'events': [event]
        }),
        sportsLeagueById(league)!
      ));

  test('Super League and the RFL Championship sit under Rugby', () {
    for (final (id, db) in [
      ('rugby-league.superleague', '4415'),
      ('rugby-league.championship', '4589'),
    ]) {
      final league = sportsLeagueById(id)!;
      expect(league.sportsDbId, db);
      expect(league.region, 'Rugby');
      expect(league.kind, SportsKind.team);
      expect(league.hasStandings, false,
          reason: 'TheSportsDB\'s free key gives no rugby league table');
      expect(league.sport, 'rugby-league');
      expect(league.seriesPhrases, isNot(contains('super league')),
          reason: 'Greek / Swiss / Chinese football leagues share the name');
    }
  });

  test('a Super League result: teams, score, final, home first', () {
    final g = parse('rugby-league.superleague', {
      'idEvent': '2269171',
      'strEvent': 'Warrington Wolves vs Wakefield Trinity Wildcats',
      'strTimestamp': '2026-10-03T17:00:00',
      'strStatus': 'FT',
      'intRound': '200',
      'strSeason': '2026',
      'strHomeTeam': 'Warrington Wolves',
      'strAwayTeam': 'Wakefield Trinity Wildcats',
      'idHomeTeam': '135228',
      'idAwayTeam': '135231',
      'intHomeScore': '10',
      'intAwayScore': '23',
    }).single;
    expect(g.state, GameState.post);
    expect(g.home.name, 'Warrington Wolves');
    expect(g.away.name, 'Wakefield Trinity Wildcats');
    expect(g.home.score, '10');
    expect(g.away.score, '23');
    expect(g.start, DateTime.utc(2026, 10, 3, 17));
  });

  test('a Championship fixture: "RLFC" left off the short name', () {
    final g = parse('rugby-league.championship', {
      'idEvent': '2269172',
      'strEvent': 'London Broncos vs Doncaster RLFC',
      'strTimestamp': '2027-02-07T15:00:00',
      'strStatus': 'Not Started',
      'strHomeTeam': 'London Broncos',
      'strAwayTeam': 'Doncaster RLFC',
      'intHomeScore': null,
      'intAwayScore': null,
    }).single;
    expect(g.state, GameState.pre);
    expect(g.away.shortName, 'Doncaster');
    expect(g.home.score, isNull);
  });
}
