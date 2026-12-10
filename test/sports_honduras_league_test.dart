import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';

void main() {
  test('the Honduran Liga Nacional is in the league bank', () {
    final league = sportsLeagueById('hon.1')!;
    expect(kSportsLeagueBank, contains(league), reason: 'offered, not default');
    expect(league.espnPath, 'soccer/hon.1');
    expect(league.sportsDbId, isNull);
    expect(league.region, 'Americas');
    expect(league.soccer, isTrue);
    expect(league.hasStandings, isTrue);
    expect(league.homeTags, ['hn']);
  });
}
