import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_highlights_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/game_highlights.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_follows.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';

/// Sports Trak > Highlights (owner, 2026-12-05): a league's finished games
/// by day and team, OK = the game's videos.
class _Feed extends SportsService {
  _Feed(this.byDay, {this.schedule})
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));

  /// Local calendar day -> that day's scoreboard.
  final Map<DateTime, List<SportsGame>> byDay;
  final SportsTeamSchedule? schedule;
  final List<DateTime> asked = [];
  int scheduleCalls = 0;

  @override
  Future<List<SportsGame>> gamesForDay(
      List<SportsLeague> leagues, DateTime day) async {
    final d = DateTime(day.year, day.month, day.day);
    asked.add(d);
    return byDay[d] ?? const [];
  }

  @override
  Future<SportsTeamSchedule?> teamSchedule(
      SportsLeague league, String teamId) async {
    scheduleCalls++;
    return schedule;
  }

  @override
  Future<SportsStandings?> standings(SportsLeague league) async => null;

  @override
  void prefetchSummary(SportsGame game) {}
}

final _nhl = sportsLeagueById('nhl')!;

SportsTeam _team(String id, String name, String short) => SportsTeam(
    id: id,
    name: name,
    shortName: short,
    abbreviation: id.toUpperCase(),
    score: '2');

final _tor = _team('tor', 'Toronto Maple Leafs', 'Maple Leafs');
final _fla = _team('fla', 'Florida Panthers', 'Panthers');
final _bos = _team('bos', 'Boston Bruins', 'Bruins');
final _mtl = _team('mtl', 'Montreal Canadiens', 'Canadiens');

DateTime _day(DateTime now, int back) =>
    DateTime(now.year, now.month, now.day - back);

SportsGame _game(
        String id, DateTime now, int back, SportsTeam home, SportsTeam away,
        {GameState state = GameState.post}) =>
    SportsGame(
        id: id,
        league: _nhl,
        start: DateTime(now.year, now.month, now.day - back, 12).toUtc(),
        state: state,
        statusText: state == GameState.post ? 'Final' : '7:00 PM',
        home: home,
        away: away);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final today = _game('g0', now, 0, _tor, _fla);
  final later = _game('g0b', now, 0, _bos, _mtl, state: GameState.pre);
  final yesterday = _game('g1', now, 1, _bos, _tor);
  final twoBack = _game('g2', now, 2, _mtl, _fla);
  final threeBack = _game('g3', now, 3, _fla, _bos);
  final tenBack = _game('g10', now, 10, _bos, _mtl);

  _Feed feed() => _Feed({
        _day(now, 0): [today, later],
        _day(now, 1): [yesterday],
        _day(now, 2): [twoBack],
        _day(now, 3): [threeBack],
      },
          schedule: SportsTeamSchedule(
              league: _nhl,
              team: _bos,
              games: [tenBack, threeBack, yesterday, later]));

  group('HighlightDays', () {
    test('a range is today and the days before it', () {
      const days = HighlightDays.last3;
      expect(days.days(now), [_day(now, 0), _day(now, 1), _day(now, 2)]);
      expect(days.includes(today.start, now), isTrue);
      expect(days.includes(twoBack.start, now), isTrue);
      expect(days.includes(threeBack.start, now), isFalse);
      expect(HighlightDays.yesterday.includes(yesterday.start, now), isTrue);
      expect(HighlightDays.yesterday.includes(today.start, now), isFalse);
      expect(HighlightDays.day(2).includes(twoBack.start, now), isTrue);
      expect(HighlightDays.day(0), HighlightDays.today);
      expect(HighlightDays.season.includes(tenBack.start, now), isTrue);
    });

    test('a month and the season need a team', () {
      expect(HighlightDays.last7.teamOnly, isFalse);
      expect(HighlightDays.last30.teamOnly, isTrue);
      expect(HighlightDays.season.teamOnly, isTrue);
    });
  });

  group('findHighlightGames', () {
    test('a league: every finished game of the days, newest first', () async {
      final sports = feed();
      final games = await findHighlightGames(_nhl, HighlightDays.last3,
          service: sports, now: now);
      expect(games!.map((g) => g.id), ['g0', 'g1', 'g2']);
      expect(sports.asked, [_day(now, 0), _day(now, 1), _day(now, 2)]);
      expect(sports.scheduleCalls, 0);
    });

    test('a team: its season schedule, not each day', () async {
      final sports = feed();
      final week = await findHighlightGames(_nhl, HighlightDays.last7,
          teamId: 'bos', service: sports, now: now);
      expect(week!.map((g) => g.id), ['g1', 'g3']);
      final season = await findHighlightGames(_nhl, HighlightDays.season,
          teamId: 'bos', service: sports, now: now);
      expect(season!.map((g) => g.id), ['g1', 'g3', 'g10']);
      expect(sports.asked, isEmpty);
    });

    test('a month without a team is not read day by day', () async {
      final sports = feed();
      expect(
          await findHighlightGames(_nhl, HighlightDays.last30,
              service: sports, now: now),
          isNull);
      expect(sports.asked, isEmpty);
    });

    test('leagues without highlights are left out of the page', () {
      final ids = SportsHighlightsScreen.leaguesFrom([
        _nhl,
        sportsLeagueById('cfl')!,
      ]).map((l) => l.id);
      expect(ids, ['nhl']);
    });
  });

  group('page', () {
    late StorageService storage;
    late AppPreferences prefs;
    late SportsFollows follows;
    GameHighlights highlights() => GameHighlights.instance;
    final menus = <String>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      follows = SportsFollows.load(storage);
      menus.clear();
      highlights().debugReset();
      // No league or ESPN videos: the list says so.
      highlights().client = MockClient((_) async => http.Response('', 404));
      highlights().summaryOf = (_) async => const SportsGameSummary();
    });
    tearDown(() => highlights().debugReset());

    Future<_Feed> pump(WidgetTester tester,
        {Size size = const Size(1280, 720)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sports = feed();
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: SportsHighlightsScreen(
            leagues: [_nhl],
            follows: follows,
            service: sports,
            onMenu: (SportsGame g, List<ChannelMatch> m) async {
              menus.add(g.id);
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return sports;
    }

    FocusNode focused() => FocusManager.instance.primaryFocus!;

    testWidgets('the remote lands on the newest game and walks the zones',
        (tester) async {
      await pump(tester);
      expect(find.text('Last 3 days'), findsOneWidget);
      expect(find.text('All teams'), findsOneWidget);
      expect(find.text('3 games'), findsOneWidget);
      expect(focused().debugLabel, 'highlights-row-0');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focused().debugLabel, 'highlights-row-1');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focused().debugLabel, 'highlights-chip-days');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focused().debugLabel, 'highlights-chip-league:nhl');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focused().debugLabel, 'highlights-row-0');
    });

    testWidgets('resting on a game counts its videos; OK opens them',
        (tester) async {
      await pump(tester);
      // The count waits until the remote stops on the game.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('No videos yet'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.textContaining('No highlights yet.'), findsOneWidget);
      expect(menus, isEmpty);
    });

    testWidgets('Team: one team\'s games from its schedule', (tester) async {
      final sports = await pump(tester);
      await tester.tap(find.text('All teams'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boston Bruins').last);
      await tester.pumpAndSettle();
      expect(sports.scheduleCalls, 1);
      // Last 3 days of Boston's season: yesterday's game only.
      expect(find.text('1 game'), findsOneWidget);
      expect(find.text('Bruins'), findsWidgets);
      expect(find.text('Panthers'), findsNothing);
    });

    testWidgets('a phone: two-line rows, chips scroll, nothing overflows',
        (tester) async {
      await pump(tester, size: const Size(390, 844));
      expect(tester.takeException(), isNull);
      expect(find.text('Maple Leafs'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
