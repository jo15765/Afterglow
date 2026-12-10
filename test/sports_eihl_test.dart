import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/sports_db_source.dart';

/// Elite Ice Hockey League, UK (a user via the owner, 2026-12-02). ESPN has
/// none; TheSportsDB 4381. The events below are the shape TheSportsDB gave
/// on 2026-12-02.
void main() {
  List<SportsGame> parse(Map<String, Object?> event) => parseSportsDbEvents((
        jsonEncode({
          'events': [event]
        }),
        sportsLeagueById('hockey.eihl')!
      ));

  test('the EIHL sits under Hockey, home side first', () {
    final league = sportsLeagueById('hockey.eihl')!;
    expect(league.sportsDbId, '4381');
    expect(league.region, 'Hockey');
    expect(league.sport, 'hockey');
    expect(league.hasStandings, false,
        reason: 'TheSportsDB\'s free key gives no EIHL table');
    expect(league.homeFirst, true,
        reason: 'British listings read "Home vs Away"');
    expect(sportsLeagueById('hockey.ahl')!.homeFirst, false,
        reason: 'North American hockey stays "Away at Home"');
  });

  test('a result: teams, score, final', () {
    final g = parse({
      'idEvent': '2300001',
      'strEvent': 'Fife Flyers vs Coventry Blaze',
      'strTimestamp': '2026-11-29T17:00:00',
      'strStatus': 'FT',
      'strSeason': '2026-2027',
      'strHomeTeam': 'Fife Flyers',
      'strAwayTeam': 'Coventry Blaze',
      'intHomeScore': '6',
      'intAwayScore': '4',
    }).single;
    expect(g.state, GameState.post);
    expect(g.home.name, 'Fife Flyers');
    expect(g.away.name, 'Coventry Blaze');
    expect(g.home.score, '6');
    expect(g.away.score, '4');
    expect(g.start, DateTime.utc(2026, 11, 29, 17));
  });

  test('a fixture keeps its face-off time', () {
    final g = parse({
      'idEvent': '2300002',
      'strEvent': 'Glasgow Clan vs Belfast Giants',
      'strTimestamp': '2026-12-04T19:30:00',
      'strStatus': 'NS',
      'strHomeTeam': 'Glasgow Clan',
      'strAwayTeam': 'Belfast Giants',
      'intHomeScore': null,
      'intAwayScore': null,
    }).single;
    expect(g.state, GameState.pre);
    expect(g.start, DateTime.utc(2026, 12, 4, 19, 30));
    expect(g.home.score, isNull);
  });
}
