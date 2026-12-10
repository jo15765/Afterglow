import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_highlights_screen.dart';
import 'package:nox_iptv/services/sports_service.dart';

/// ESPN's team schedule gives a finished game's competitor ONE leader
/// category as an object (`leaders: {name: rating, leaders: [...]}`) where
/// the scoreboard has a list. Reading it as a list threw, and every
/// finished game fell out of team schedules (owner, 2026-12-06: Highlights
/// with a team picked said "No finished games" for yesterday while All teams
/// listed the game). The fixture is Montreal's real schedule, trimmed to the
/// 2026-12-05 game (FLA at MTL, final) and the next one.
class _Schedule extends SportsService {
  _Schedule(this.schedule)
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));
  final SportsTeamSchedule? schedule;
  int dayCalls = 0;

  @override
  Future<SportsTeamSchedule?> teamSchedule(
          SportsLeague league, String teamId) async =>
      schedule;

  @override
  Future<List<SportsGame>> gamesForDay(
      List<SportsLeague> leagues, DateTime day) async {
    dayCalls++;
    return const [];
  }
}

void main() {
  final nhl = sportsLeagueById('nhl')!;
  SportsTeamSchedule? parse() => parseEspnTeamSchedule((
        [
          File('test/fixtures/espn/nhl_team_schedule_finished.json')
              .readAsStringSync()
        ],
        nhl
      ));

  test('a team schedule keeps its finished games, with the score', () {
    final schedule = parse()!;
    expect(schedule.team.id, '10');
    expect(schedule.games.map((g) => g.id), ['401892860', '401892873']);
    final done = schedule.games.first;
    expect(done.state, GameState.post);
    expect(done.home.id, '10');
    expect(done.away.id, '26');
    expect(done.home.score, isNotNull);
    expect(schedule.games.last.state, GameState.pre);
  });

  test('Highlights with a team: yesterday\'s finished game is listed',
      () async {
    final sports = _Schedule(parse());
    // The game started 2026-12-05 18:00 UTC: yesterday on the 6th in any
    // time zone from UTC-12 to UTC+5.
    final games = await findHighlightGames(nhl, HighlightDays.yesterday,
        teamId: '10', service: sports, now: DateTime(2026, 12, 6, 9));
    expect(games!.map((g) => g.id), ['401892860']);
    expect(sports.dayCalls, 0, reason: 'from the team schedule, not each day');
  });
}
