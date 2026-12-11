import '../models/sports.dart';
import 'sports_service.dart';

class SportsRanks {
  SportsRanks._();

  static final Map<String, int> _ranks = {};
  static final Map<String, DateTime> _loaded = {};

  static int? of(SportsLeague league, SportsTeam team) =>
      _college(league) ? team.pollRank : _ranks['${league.id}|${team.id}'];

  static bool _college(SportsLeague league) =>
      league.espnPath.contains('college') || league.id.contains('ncaa');

  static String name(SportsLeague league, SportsTeam team) {
    final rank = of(league, team);
    return rank == null ? team.shortName : '${team.shortName} ($rank)';
  }

  static Future<bool> ensure(Iterable<SportsLeague> leagues) async {
    final now = DateTime.now();
    final todo = {
      for (final l in leagues)
        if (l.kind == SportsKind.team &&
            l.hasStandings &&
            !_college(l) &&
            now.difference(_loaded[l.id] ?? DateTime(2000)) >
                const Duration(minutes: 15))
          l.id: l,
    }.values.toList();
    if (todo.isEmpty) return false;
    for (final l in todo) {
      _loaded[l.id] = now;
    }
    var changed = false;
    await Future.wait([
      for (final l in todo)
        SportsService.instance.standings(l).then((table) {
          for (final group in table?.groups ?? const <SportsStandingGroup>[]) {
            for (final row in group.rows) {
              final key = '${l.id}|${row.team.id}';
              if (_ranks[key] != row.position) {
                _ranks[key] = row.position;
                changed = true;
              }
            }
          }
        }).catchError((_) {}),
    ]);
    return changed;
  }
}
