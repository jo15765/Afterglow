library;

import 'game_highlight.dart';

enum SportsKind {
  team,

  golf,

  racing,

  fight,

  tennis,
}

enum CricketInternational { men, women }

class SportsLeague {
  const SportsLeague({
    required this.id,
    required this.espnPath,
    this.sportsDbId,
    required this.name,
    required this.shortName,
    required this.logoUrl,
    this.soccer = false,
    this.region,
    this.hasStandings = true,
    this.kind = SportsKind.team,
    this.seriesPhrases = const [],
    this.homeTags = const [],
    this.espnGroup,
    this.espnScoreboardGroup,
    this.cityNames = false,
    this.cricketInternational,
  });

  final CricketInternational? cricketInternational;

  final bool cityNames;

  final String? espnScoreboardGroup;

  final String? espnGroup;

  final List<String> homeTags;

  final SportsKind kind;

  final List<String> seriesPhrases;

  bool get isField => kind == SportsKind.golf || kind == SportsKind.racing;

  final String id;

  final String espnPath;

  final String? sportsDbId;
  final String name;
  final String shortName;
  final String logoUrl;

  final bool soccer;

  final String? region;

  final bool hasStandings;

  bool get isBase => region == null;

  bool get isCfl => id == 'cfl';

  String get sport => espnPath.split('/').first;

  bool get hasTeamSchedules => sport != 'cricket';

  bool get isDarts => sport == 'darts';

  bool get dateOnlyAtMidnight => isDarts || id == 'boxing.bkfc';

  bool get homeFirst =>
      soccer ||
      const {'rugby', 'rugby-league', 'cricket'}.contains(sport) ||
      id == 'hockey.eihl';
}

const List<SportsLeague> kSportsLeagues = [
  SportsLeague(
      id: 'nhl',
      espnPath: 'hockey/nhl',
      name: 'NHL',
      shortName: 'NHL',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/nhl.png'),
  SportsLeague(
      id: 'nfl',
      espnPath: 'football/nfl',
      name: 'NFL',
      shortName: 'NFL',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/nfl.png'),
  SportsLeague(
      id: 'cfl',
      espnPath: 'football/cfl',
      name: 'CFL',
      shortName: 'CFL',
      logoUrl: 'https://cflscoreboard.cfl.ca/favicon.png',
      homeTags: ['ca']),
  SportsLeague(
      id: 'nba',
      espnPath: 'basketball/nba',
      name: 'NBA',
      shortName: 'NBA',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/nba.png'),
  SportsLeague(
      id: 'mlb',
      espnPath: 'baseball/mlb',
      name: 'MLB',
      shortName: 'MLB',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/mlb.png'),
  SportsLeague(
      id: 'college-football',
      espnPath: 'football/college-football',
      name: 'College Football',
      shortName: 'NCAAF',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-football-college.png'),
  SportsLeague(
      id: 'wnba',
      espnPath: 'basketball/wnba',
      name: 'WNBA',
      shortName: 'WNBA',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/wnba.png'),
  SportsLeague(
      id: 'usa.1',
      espnPath: 'soccer/usa.1',
      name: 'MLS',
      shortName: 'MLS',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/19.png',
      soccer: true),
  SportsLeague(
      id: 'eng.1',
      espnPath: 'soccer/eng.1',
      name: 'Premier League',
      shortName: 'EPL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/23.png',
      soccer: true),
  SportsLeague(
      id: 'uefa.champions',
      espnPath: 'soccer/uefa.champions',
      name: 'Champions League',
      shortName: 'UCL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2.png',
      soccer: true),
  SportsLeague(
      id: 'esp.1',
      espnPath: 'soccer/esp.1',
      name: 'LaLiga',
      shortName: 'LaLiga',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/15.png',
      soccer: true),
  SportsLeague(
      id: 'ger.1',
      espnPath: 'soccer/ger.1',
      name: 'Bundesliga',
      shortName: 'BUN',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/10.png',
      soccer: true),
  SportsLeague(
      id: 'ita.1',
      espnPath: 'soccer/ita.1',
      name: 'Serie A',
      shortName: 'SA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/12.png',
      soccer: true),
  SportsLeague(
      id: 'fra.1',
      espnPath: 'soccer/fra.1',
      name: 'Ligue 1',
      shortName: 'L1',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/9.png',
      soccer: true),
];

const List<String> kDefaultSportsLeagueIds = [
  'nhl',
  'nfl',
  'cfl',
  'nba',
  'mlb',
  'eng.1',
  'uefa.champions',
];

const List<SportsLeague> kSportsLeagueBank = [
  SportsLeague(
      id: 'golf.pga',
      espnPath: 'golf/pga',
      name: 'PGA Tour',
      shortName: 'PGA',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/pgatour.png',
      region: 'Golf',
      hasStandings: false,
      kind: SportsKind.golf,
      seriesPhrases: ['pga tour', 'golf channel']),
  SportsLeague(
      id: 'golf.lpga',
      espnPath: 'golf/lpga',
      name: 'LPGA Tour',
      shortName: 'LPGA',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/lpga.png',
      region: 'Golf',
      hasStandings: false,
      kind: SportsKind.golf,
      seriesPhrases: ['lpga', 'golf channel']),
  SportsLeague(
      id: 'golf.eur',
      espnPath: 'golf/eur',
      name: 'DP World Tour',
      shortName: 'DPWT',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/espn/teamlogos/500/european_tour.png',
      region: 'Golf',
      hasStandings: false,
      kind: SportsKind.golf,
      seriesPhrases: ['dp world tour', 'golf channel']),
  SportsLeague(
      id: 'golf.liv',
      espnPath: 'golf/liv',
      name: 'LIV Golf',
      shortName: 'LIV',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/livgolf.png',
      region: 'Golf',
      hasStandings: false,
      kind: SportsKind.golf,
      seriesPhrases: ['liv golf', 'golf channel']),
  SportsLeague(
      id: 'mma.ufc',
      espnPath: 'mma/ufc',
      name: 'UFC',
      shortName: 'UFC',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/ufc.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['ufc']),
  SportsLeague(
      id: 'mma.pfl',
      espnPath: 'mma/pfl',
      name: 'PFL',
      shortName: 'PFL',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/pfl.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['pfl']),
  SportsLeague(
      id: 'boxing',
      espnPath: 'boxing/boxing',
      sportsDbId: '4445',
      name: 'Boxing',
      shortName: 'BOXING',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/j14hx41784791003.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['boxing']),

  SportsLeague(
      id: 'boxing.bkfc',
      espnPath: 'boxing/bkfc',
      sportsDbId: '4567',
      name: 'BKFC',
      shortName: 'BKFC',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/7pngwh1564344078.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['bkfc', 'bare knuckle']),
  SportsLeague(
      id: 'wrestling.wwe',
      espnPath: 'wrestling/wwe',
      sportsDbId: '4444',
      name: 'WWE',
      shortName: 'WWE',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ywtxyv1453504109.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['wwe']),
  SportsLeague(
      id: 'wrestling.aew',
      espnPath: 'wrestling/aew',
      sportsDbId: '4563',
      name: 'AEW',
      shortName: 'AEW',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/zb3zn01708517335.png',
      region: 'Fighting',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['aew']),
  SportsLeague(
      id: 'racing.f1',
      espnPath: 'racing/f1',
      name: 'Formula 1',
      shortName: 'F1',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/f1.png',
      region: 'Motorsport',
      hasStandings: true,
      kind: SportsKind.racing,
      seriesPhrases: ['formula 1', 'formula one', 'sky sports f1']),
  SportsLeague(
      id: 'racing.nascar-premier',
      espnPath: 'racing/nascar-premier',
      name: 'NASCAR Cup Series',
      shortName: 'NASCAR',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-NASCAR.png',
      region: 'Motorsport',
      hasStandings: true,
      kind: SportsKind.racing,
      seriesPhrases: ['nascar cup', 'nascar']),
  SportsLeague(
      id: 'racing.irl',
      espnPath: 'racing/irl',
      name: 'IndyCar',
      shortName: 'INDYCAR',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/espn/teamlogos/500/indycar_series.png',
      region: 'Motorsport',
      hasStandings: true,
      kind: SportsKind.racing,
      seriesPhrases: ['indycar']),
  SportsLeague(
      id: 'tennis.atp',
      espnPath: 'tennis/atp',
      name: 'ATP Tour',
      shortName: 'ATP',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-tennis.png',
      region: 'Tennis',
      hasStandings: false,
      kind: SportsKind.tennis,
      seriesPhrases: ['atp', 'tennis channel', 'tennis']),
  SportsLeague(
      id: 'tennis.wta',
      espnPath: 'tennis/wta',
      name: 'WTA Tour',
      shortName: 'WTA',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-tennis.png',
      region: 'Tennis',
      hasStandings: false,
      kind: SportsKind.tennis,
      seriesPhrases: ['wta', 'tennis channel', 'tennis']),
  SportsLeague(
      id: 'usa.ncaa.m.1',
      espnPath: 'soccer/usa.ncaa.m.1',
      name: "NCAA Men's Soccer",
      shortName: 'NCAAMS',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/sports-soccer-solid.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'usa.ncaa.w.1',
      espnPath: 'soccer/usa.ncaa.w.1',
      name: "NCAA Women's Soccer",
      shortName: 'NCAAWS',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/sports-soccer-solid.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'ger.2',
      espnPath: 'soccer/ger.2',
      name: '2. Bundesliga',
      shortName: 'BUN2',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/97.png',
      region: 'Germany',
      soccer: true),
  SportsLeague(
      id: 'eng.2',
      espnPath: 'soccer/eng.2',
      name: 'EFL Championship',
      shortName: 'EFL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/24.png',
      region: 'England',
      soccer: true),
  SportsLeague(
      id: 'eng.3',
      espnPath: 'soccer/eng.3',
      name: 'EFL League One',
      shortName: 'EFL1',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/25.png',
      region: 'England',
      soccer: true),
  SportsLeague(
      id: 'eng.4',
      espnPath: 'soccer/eng.4',
      name: 'EFL League Two',
      shortName: 'EFL2',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/26.png',
      region: 'England',
      soccer: true),
  SportsLeague(
      id: 'eng.5',
      espnPath: 'soccer/eng.5',
      name: 'National League',
      shortName: 'NAT LGE',
      logoUrl: '',
      region: 'England',
      soccer: true),
  SportsLeague(
      id: 'esp.2',
      espnPath: 'soccer/esp.2',
      name: 'LALIGA 2',
      shortName: 'LALIGA2',
      logoUrl: 'http://a.espncdn.com/i/leaguelogos/soccer/500/107.png',
      region: 'Spain',
      soccer: true),

  SportsLeague(
      id: 'esp.3.1',
      espnPath: 'soccer/esp.3.1',
      sportsDbId: '5086',
      homeTags: ['es'],
      name: 'Primera Federación (Group 1)',
      shortName: '1RFEF G1',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bnkh2y1689803190.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.3.2',
      espnPath: 'soccer/esp.3.2',
      sportsDbId: '5088',
      homeTags: ['es'],
      name: 'Primera Federación (Group 2)',
      shortName: '1RFEF G2',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/pseiy91689803230.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.4.1',
      espnPath: 'soccer/esp.4.1',
      sportsDbId: '5087',
      homeTags: ['es'],
      name: 'Segunda Federación (Group 1)',
      shortName: '2RFEF G1',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/7hgkcr1689804228.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.4.2',
      espnPath: 'soccer/esp.4.2',
      sportsDbId: '5089',
      homeTags: ['es'],
      name: 'Segunda Federación (Group 2)',
      shortName: '2RFEF G2',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/2d0pgi1689804233.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.4.3',
      espnPath: 'soccer/esp.4.3',
      sportsDbId: '5090',
      homeTags: ['es'],
      name: 'Segunda Federación (Group 3)',
      shortName: '2RFEF G3',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bhav7f1689804239.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.4.4',
      espnPath: 'soccer/esp.4.4',
      sportsDbId: '5091',
      homeTags: ['es'],
      name: 'Segunda Federación (Group 4)',
      shortName: '2RFEF G4',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/hzl3601689804245.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.4.5',
      espnPath: 'soccer/esp.4.5',
      sportsDbId: '5092',
      homeTags: ['es'],
      name: 'Segunda Federación (Group 5)',
      shortName: '2RFEF G5',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ushxxf1689804250.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.1',
      espnPath: 'soccer/esp.5.1',
      sportsDbId: '5538',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 1)',
      shortName: '3RFEF G1',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/wc70fv1735915594.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.2',
      espnPath: 'soccer/esp.5.2',
      sportsDbId: '5539',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 2)',
      shortName: '3RFEF G2',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/hfblqs1735916034.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.3',
      espnPath: 'soccer/esp.5.3',
      sportsDbId: '5540',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 3)',
      shortName: '3RFEF G3',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/v45ir61735917052.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.4',
      espnPath: 'soccer/esp.5.4',
      sportsDbId: '5541',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 4)',
      shortName: '3RFEF G4',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/r35jgo1735917693.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.5',
      espnPath: 'soccer/esp.5.5',
      sportsDbId: '5542',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 5)',
      shortName: '3RFEF G5',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ykql4g1735918078.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.6',
      espnPath: 'soccer/esp.5.6',
      sportsDbId: '5543',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 6)',
      shortName: '3RFEF G6',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/y52wn81735918718.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.7',
      espnPath: 'soccer/esp.5.7',
      sportsDbId: '5544',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 7)',
      shortName: '3RFEF G7',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bvvgps1735919293.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.8',
      espnPath: 'soccer/esp.5.8',
      sportsDbId: '5545',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 8)',
      shortName: '3RFEF G8',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ij9mb01735919692.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.9',
      espnPath: 'soccer/esp.5.9',
      sportsDbId: '5546',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 9)',
      shortName: '3RFEF G9',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/qbzkul1735920629.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.10',
      espnPath: 'soccer/esp.5.10',
      sportsDbId: '5547',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 10)',
      shortName: '3RFEF G10',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/3lvp0z1735922316.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.11',
      espnPath: 'soccer/esp.5.11',
      sportsDbId: '5548',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 11)',
      shortName: '3RFEF G11',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/59jb781735922834.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.12',
      espnPath: 'soccer/esp.5.12',
      sportsDbId: '5549',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 12)',
      shortName: '3RFEF G12',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/7dlq8p1735923150.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.13',
      espnPath: 'soccer/esp.5.13',
      sportsDbId: '5550',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 13)',
      shortName: '3RFEF G13',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/olsh461735923475.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.14',
      espnPath: 'soccer/esp.5.14',
      sportsDbId: '5551',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 14)',
      shortName: '3RFEF G14',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/k23gyr1735923988.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.15',
      espnPath: 'soccer/esp.5.15',
      sportsDbId: '5552',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 15)',
      shortName: '3RFEF G15',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/epkzlm1735924518.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.16',
      espnPath: 'soccer/esp.5.16',
      sportsDbId: '5553',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 16)',
      shortName: '3RFEF G16',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/xzvjrk1735925534.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.17',
      espnPath: 'soccer/esp.5.17',
      sportsDbId: '5554',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 17)',
      shortName: '3RFEF G17',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/zoenwp1735943116.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'esp.5.18',
      espnPath: 'soccer/esp.5.18',
      sportsDbId: '5555',
      homeTags: ['es'],
      name: 'Tercera Federación (Group 18)',
      shortName: '3RFEF G18',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/r4o5j81735943458.png',
      region: 'Spain',
      soccer: true),
  SportsLeague(
      id: 'ita.2',
      espnPath: 'soccer/ita.2',
      name: 'Serie B',
      shortName: 'SB',
      logoUrl: 'http://a.espncdn.com/i/leaguelogos/soccer/500/99.png',
      region: 'Italy',
      soccer: true),
  SportsLeague(
      id: 'fra.2',
      espnPath: 'soccer/fra.2',
      name: 'Ligue 2',
      shortName: 'L2',
      logoUrl: 'http://a.espncdn.com/i/leaguelogos/soccer/500/96.png',
      region: 'France',
      soccer: true),
  SportsLeague(
      id: 'ned.1',
      espnPath: 'soccer/ned.1',
      name: 'Eredivisie',
      shortName: 'ERE',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/11.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'por.1',
      espnPath: 'soccer/por.1',
      name: 'Primeira Liga',
      shortName: 'LIGA PT',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/14.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'tur.1',
      espnPath: 'soccer/tur.1',
      name: 'Turkish Super Lig',
      shortName: 'SÜPER LIG',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/18.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'sco.1',
      espnPath: 'soccer/sco.1',
      name: 'Scottish Premiership',
      shortName: 'SPFL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/45.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'bel.1',
      espnPath: 'soccer/bel.1',
      name: 'Belgian Pro League',
      shortName: 'JPL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/6.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'aut.1',
      espnPath: 'soccer/aut.1',
      name: 'Austrian Bundesliga',
      shortName: 'AUT',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/5.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'gre.1',
      espnPath: 'soccer/gre.1',
      homeTags: ['gr'],
      name: 'Greek Super League',
      shortName: 'GRE',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/98.png',
      region: 'Europe',
      soccer: true),

  SportsLeague(
      id: 'sui.1',
      espnPath: 'soccer/sui.1',
      homeTags: ['ch'],
      name: 'Swiss Super League',
      shortName: 'SUI',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/17.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'ned.2',
      espnPath: 'soccer/ned.2',
      homeTags: ['nl'],
      name: 'Eerste Divisie',
      shortName: 'NED 2',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/105.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'irl.1',
      espnPath: 'soccer/irl.1',
      homeTags: ['ie'],
      name: 'League of Ireland Premier Division',
      shortName: 'IRL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/116.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'rus.1',
      espnPath: 'soccer/rus.1',
      name: 'Russian Premier League',
      shortName: 'RPL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/106.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'den.1',
      espnPath: 'soccer/den.1',
      name: 'Danish Superliga',
      shortName: 'DEN',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/soccer/500/default-team-logo-500.png&w=100&h=100',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'nor.1',
      espnPath: 'soccer/nor.1',
      name: 'Norwegian Eliteserien',
      shortName: 'NOR',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/soccer/500/default-team-logo-500.png&w=100&h=100',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'swe.1',
      espnPath: 'soccer/swe.1',
      name: 'Swedish Allsvenskan',
      shortName: 'ALLSV',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/16.png',
      region: 'Europe',
      soccer: true),

  SportsLeague(
      id: 'pol.1',
      espnPath: 'soccer/pol.1',
      homeTags: ['pl'],
      sportsDbId: '4422',
      name: 'Ekstraklasa',
      shortName: 'EKS',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/l3jovw1516960585.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'pol.2',
      espnPath: 'soccer/pol.2',
      homeTags: ['pl'],
      sportsDbId: '4661',
      name: 'Polish I liga',
      shortName: 'I LIGA',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/kf2y521760289353.png',
      region: 'Europe',
      soccer: true),

  SportsLeague(
      id: 'rou.1',
      espnPath: 'soccer/rou.1',
      homeTags: ['ro'],
      sportsDbId: '4691',
      name: 'Romanian Liga I',
      shortName: 'LIGA 1',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/x9ordh1662657856.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'rou.2',
      espnPath: 'soccer/rou.2',
      homeTags: ['ro'],
      sportsDbId: '4665',
      name: 'Romanian Liga II',
      shortName: 'LIGA 2',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/m7b7xt1580764061.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'cro.1',
      espnPath: 'soccer/cro.1',
      homeTags: ['hr'],
      sportsDbId: '4629',
      name: 'Croatian HNL',
      shortName: 'HNL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bgo85e1781975278.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'srb.1',
      espnPath: 'soccer/srb.1',
      homeTags: ['rs'],
      sportsDbId: '4671',
      name: 'Serbian SuperLiga',
      shortName: 'SSL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/lu8cvs1578940052.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'bul.1',
      espnPath: 'soccer/bul.1',
      homeTags: ['bg'],
      sportsDbId: '4626',
      name: 'Bulgarian First League',
      shortName: 'EFBET',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/nujbma1730047938.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'gre.2',
      espnPath: 'soccer/gre.2',
      sportsDbId: '4640',
      homeTags: ['gr'],
      name: 'Greek Super League 2',
      shortName: 'SL2',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/kosnhq1698212674.png',
      region: 'Europe',
      soccer: true),
  SportsLeague(
      id: 'mex.1',
      espnPath: 'soccer/mex.1',
      name: 'Liga MX',
      shortName: 'LIGA MX',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/22.png',
      region: 'Americas',
      soccer: true),

  SportsLeague(
      id: 'hon.1',
      espnPath: 'soccer/hon.1',
      homeTags: ['hn'],
      name: 'Honduran Liga Nacional',
      shortName: 'HON',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2247.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'per.1',
      espnPath: 'soccer/per.1',
      homeTags: ['pe'],
      name: 'Peruvian Liga 1',
      shortName: 'PER L1',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/1813.png',
      region: 'Americas',
      soccer: true),

  SportsLeague(
      id: 'chi.1',
      espnPath: 'soccer/chi.1',
      homeTags: ['cl'],
      name: 'Chilean Primera División',
      shortName: 'CHI',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/86.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'chi.2',
      espnPath: 'soccer/chi.2',
      sportsDbId: '4899',
      homeTags: ['cl'],
      name: 'Chilean Primera B',
      shortName: 'CHI B',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/t1vndf1738858796.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'chi.copa_chi',
      espnPath: 'soccer/chi.copa_chi',
      homeTags: ['cl'],
      name: 'Copa Chile',
      shortName: 'COPA CHI',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2331.png',
      region: 'Americas',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'chi.super_cup',
      espnPath: 'soccer/chi.super_cup',
      homeTags: ['cl'],
      name: 'Chilean Supercopa',
      shortName: 'SUPERCOPA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/86.png',
      region: 'Americas',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'arg.1',
      espnPath: 'soccer/arg.1',
      name: 'Liga Profesional (ARG)',
      shortName: 'LPF',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/1.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'bra.1',
      espnPath: 'soccer/bra.1',
      name: 'Brasileirão Série A',
      shortName: 'BRA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/85.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'jpn.1',
      espnPath: 'soccer/jpn.1',
      name: 'J1 League',
      shortName: 'J1',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2199.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'chn.1',
      espnPath: 'soccer/chn.1',
      name: 'Chinese Super League',
      shortName: 'CSL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2350.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'aus.1',
      espnPath: 'soccer/aus.1',
      name: 'A-League Men',
      shortName: 'A-LEAGUE',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/1308.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'ind.1',
      espnPath: 'soccer/ind.1',
      name: 'Indian Super League',
      shortName: 'ISL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2334.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'rsa.1',
      espnPath: 'soccer/rsa.1',
      name: 'South African Premiership',
      shortName: 'RSA',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/soccer/500/default-team-logo-500.png&w=100&h=100',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'uefa.europa',
      espnPath: 'soccer/uefa.europa',
      name: 'UEFA Europa League',
      shortName: 'UEL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2310.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'uefa.europa.conf',
      espnPath: 'soccer/uefa.europa.conf',
      name: 'UEFA Conference League',
      shortName: 'UECL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/20296.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'uefa.champions_qual',
      espnPath: 'soccer/uefa.champions_qual',
      name: 'UEFA Champions League Qualifying',
      shortName: 'UCL Q',
      logoUrl: '',
      region: 'Cups',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'uefa.super_cup',
      espnPath: 'soccer/uefa.super_cup',
      name: 'UEFA Super Cup',
      shortName: 'SUPER CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/1272.png',
      region: 'Cups',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'uefa.euro',
      espnPath: 'soccer/uefa.euro',
      name: 'UEFA EURO',
      shortName: 'EURO',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/74.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'uefa.nations',
      espnPath: 'soccer/uefa.nations',
      name: 'UEFA Nations League',
      shortName: 'UNL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2395.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'uefa.youth',
      espnPath: 'soccer/uefa.youth',
      sportsDbId: '5417',
      name: 'UEFA Youth League',
      shortName: 'UYL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/fz8b671705073849.png',
      region: 'Cups',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'eng.fa',
      espnPath: 'soccer/eng.fa',
      name: 'English FA Cup',
      shortName: 'FA CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/40.png',
      region: 'England',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'eng.league_cup',
      espnPath: 'soccer/eng.league_cup',
      name: 'Carabao Cup',
      shortName: 'EFL CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/41.png',
      region: 'England',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'eng.charity',
      espnPath: 'soccer/eng.charity',
      name: 'FA Community Shield',
      shortName: 'COMM SHIELD',
      logoUrl: '',
      region: 'England',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'eng.trophy',
      espnPath: 'soccer/eng.trophy',
      name: 'EFL Trophy',
      shortName: 'EFL TROPHY',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/42.png',
      region: 'England',
      soccer: true),
  SportsLeague(
      id: 'ger.dfb_pokal',
      espnPath: 'soccer/ger.dfb_pokal',
      name: 'DFB-Pokal',
      shortName: 'POKAL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2061.png',
      region: 'Germany',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'esp.copa_del_rey',
      espnPath: 'soccer/esp.copa_del_rey',
      name: 'Spanish Copa del Rey',
      shortName: 'COPA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/80.png',
      region: 'Spain',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'ita.coppa_italia',
      espnPath: 'soccer/ita.coppa_italia',
      name: 'Coppa Italia',
      shortName: 'COPPA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2192.png',
      region: 'Italy',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'esp.super_cup',
      espnPath: 'soccer/esp.super_cup',
      name: 'Spanish Supercopa',
      shortName: 'SUPERCOPA',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/431.png',
      region: 'Spain',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'ita.super_cup',
      espnPath: 'soccer/ita.super_cup',
      name: 'Italian Supercoppa',
      shortName: 'SUPERCOPPA',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/soccer/500/default-team-logo-500.png&w=100&h=100',
      region: 'Italy',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'fra.coupe_de_france',
      espnPath: 'soccer/fra.coupe_de_france',
      name: 'Coupe de France',
      shortName: 'CDF',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/182.png',
      region: 'France',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'fifa.world',
      espnPath: 'soccer/fifa.world',
      name: 'FIFA World Cup',
      shortName: 'WORLD CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/4.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'fifa.wwc',
      espnPath: 'soccer/fifa.wwc',
      name: "FIFA Women's World Cup",
      shortName: 'WWC',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/60.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'fifa.worldq.concacaf',
      espnPath: 'soccer/fifa.worldq.concacaf',
      name: 'World Cup Qualifying (Concacaf)',
      shortName: 'WCQ',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/64.png',
      region: 'Cups',
      soccer: true),
  SportsLeague(
      id: 'afc.champions',
      espnPath: 'soccer/afc.champions',
      name: 'AFC Champions League Elite',
      shortName: 'ACL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2200.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'caf.champions',
      espnPath: 'soccer/caf.champions',
      name: 'CAF Champions League',
      shortName: 'CAF CL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2391.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'afc.asian.cup',
      espnPath: 'soccer/afc.asian.cup',
      name: 'AFC Asian Cup',
      shortName: 'ASIAN CUP',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/leaguelogos/soccer/500/2243.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'caf.nations',
      espnPath: 'soccer/caf.nations',
      name: 'Africa Cup of Nations',
      shortName: 'AFCON',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/76.png',
      region: 'World',
      soccer: true),
  SportsLeague(
      id: 'concacaf.champions',
      espnPath: 'soccer/concacaf.champions',
      name: 'Concacaf Champions Cup',
      shortName: 'CCC',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2298.png',
      region: 'Americas',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'concacaf.gold',
      espnPath: 'soccer/concacaf.gold',
      name: 'Concacaf Gold Cup',
      shortName: 'GOLD CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/59.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'conmebol.libertadores',
      espnPath: 'soccer/conmebol.libertadores',
      name: 'CONMEBOL Libertadores',
      shortName: 'LIBERTADORES',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/58.png',
      region: 'Americas',
      soccer: true),
  SportsLeague(
      id: 'usa.open',
      espnPath: 'soccer/usa.open',
      name: 'U.S. Open Cup',
      shortName: 'US OPEN CUP',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/69.png',
      region: 'Americas',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'eng.w.1',
      espnPath: 'soccer/eng.w.1',
      name: "Women's Super League",
      shortName: 'WSL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2314.png',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'eng.w.league_cup',
      espnPath: 'soccer/eng.w.league_cup',
      name: "Women's League Cup (England)",
      shortName: 'WSL CUP',
      logoUrl: '',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'ita.w.1',
      espnPath: 'soccer/ita.w.1',
      sportsDbId: '5205',
      homeTags: ['it'],
      name: 'Serie A Women',
      shortName: 'SA WOMEN',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/4jzsvd1755765302.png',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'esp.w.1',
      espnPath: 'soccer/esp.w.1',
      name: 'Liga F',
      shortName: 'LIGA F',
      logoUrl: '',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'fra.w.1',
      espnPath: 'soccer/fra.w.1',
      name: 'Première Ligue (women)',
      shortName: 'D1F',
      logoUrl: '',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'usa.nwsl',
      espnPath: 'soccer/usa.nwsl',
      name: 'NWSL',
      shortName: 'NWSL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2323.png',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'uefa.wchampions',
      espnPath: 'soccer/uefa.wchampions',
      name: "UEFA Women's Champions League",
      shortName: 'UWCL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2408.png',
      region: 'Women',
      soccer: true),
  SportsLeague(
      id: 'uefa.w.europa',
      espnPath: 'soccer/uefa.w.europa',
      name: "UEFA Women's Europa Cup",
      shortName: 'UWEC',
      logoUrl: '',
      region: 'Women',
      soccer: true,
      hasStandings: false),
  SportsLeague(
      id: 'uefa.weuro',
      espnPath: 'soccer/uefa.weuro',
      name: "UEFA Women's European Championship",
      shortName: 'W EURO',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500/2381.png',
      region: 'Women',
      soccer: true),

  SportsLeague(
      id: 'basketball.euroleague',
      espnPath: 'basketball/euroleague',
      sportsDbId: '4546',
      name: 'EuroLeague',
      shortName: 'EL',

      seriesPhrases: ['euroleague', 'Ευρωλίγκα', 'Ευρωλιγκα', 'ΕΥΡΩΛΙΓΚΑ'],
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/7xjtuy1554397263.png',
      region: 'Basketball',

      hasStandings: false),

  SportsLeague(
      id: 'basketball.eurocup',
      espnPath: 'basketball/eurocup',
      sportsDbId: '4547',
      name: 'EuroCup Basketball',
      shortName: 'EC',

      seriesPhrases: ['eurocup', 'Γιουρόκαπ', 'Γιουροκάπ', 'ΓΙΟΥΡΟΚΑΠ'],
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/w54nor1554757326.png',
      region: 'Basketball',

      hasStandings: false),
  SportsLeague(
      id: 'basketball.bcl',
      espnPath: 'basketball/bcl',
      sportsDbId: '4548',
      name: 'Basketball Champions League',
      shortName: 'BCL',
      seriesPhrases: [
        'basketball champions league',
        'champions league basketball'
      ],
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/6dfp5j1576751638.png',
      region: 'Basketball',

      hasStandings: false),
  SportsLeague(
      id: 'basketball.gre.1',
      espnPath: 'basketball/gre.1',
      sportsDbId: '4452',
      homeTags: ['gr'],
      name: 'Greek Basket League',
      shortName: 'GBL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/z39ouv1667032625.png',
      region: 'Basketball',

      hasStandings: false),
  SportsLeague(
      id: 'basketball.mex.lnbp',
      espnPath: 'basketball/mex.lnbp',
      sportsDbId: '5119',
      homeTags: ['mx'],
      name: 'Mexican LNBP',
      shortName: 'LNBP',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/4ik2mh1782888850.png',
      region: 'Basketball',

      hasStandings: false),
  SportsLeague(
      id: 'basketball.mens-college-basketball',
      espnPath: 'basketball/mens-college-basketball',
      name: "NCAA Men's Basketball",
      shortName: 'NCAAM',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-basketball.png',
      region: 'Basketball',
      espnScoreboardGroup: '50'),
  SportsLeague(
      id: 'basketball.womens-college-basketball',
      espnPath: 'basketball/womens-college-basketball',
      name: "NCAA Women's Basketball",
      shortName: 'NCAAW',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-basketball.png',
      region: 'Basketball',
      espnScoreboardGroup: '50'),
  SportsLeague(
      id: 'baseball.college-baseball',
      espnPath: 'baseball/college-baseball',
      name: 'NCAA Baseball',
      shortName: 'CBASE',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-baseball.png',
      region: 'Baseball'),

  SportsLeague(
      id: 'baseball.mex.lmb',
      espnPath: 'baseball/mex.lmb',
      sportsDbId: '5064',
      homeTags: ['mx'],
      name: 'Liga Mexicana de Béisbol',
      shortName: 'LMB',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ri85ae1778742910.png',
      region: 'Baseball',
      hasStandings: false),
  SportsLeague(
      id: 'baseball.mex.lmp',
      espnPath: 'baseball/mex.lmp',
      sportsDbId: '5109',
      homeTags: ['mx'],
      name: 'Liga Mexicana del Pacífico',
      shortName: 'LMP',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/vefg091641808224.png',
      region: 'Baseball',
      hasStandings: false),
  SportsLeague(
      id: 'hockey.mens-college-hockey',
      espnPath: 'hockey/mens-college-hockey',
      name: "NCAA Men's Ice Hockey",
      shortName: 'NCAAH',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-hockey.png',
      region: 'Hockey'),
  SportsLeague(
      id: 'hockey.womens-college-hockey',
      espnPath: 'hockey/womens-college-hockey',
      name: "NCAA Women's Hockey",
      shortName: 'CWHOC',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-hockey.png',
      region: 'Hockey'),

  SportsLeague(
      id: 'hockey.ahl',
      espnPath: 'hockey/ahl',
      sportsDbId: '4738',
      name: 'American Hockey League',
      shortName: 'AHL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bm25ej1582197507.png',
      region: 'Hockey',
      hasStandings: false),
  SportsLeague(
      id: 'hockey.echl',
      espnPath: 'hockey/echl',
      sportsDbId: '4916',
      name: 'ECHL',
      shortName: 'ECHL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/im9a7w1783325344.png',
      region: 'Hockey',
      hasStandings: false),

  SportsLeague(
      id: 'hockey.qmjhl',
      espnPath: 'hockey/qmjhl',
      sportsDbId: '5161',
      name: 'QMJHL / LHJMQ',
      shortName: 'QMJHL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/8jqk3a1786013896.png',
      region: 'Hockey',
      hasStandings: false,
      homeTags: ['ca'],
      cityNames: true),

  SportsLeague(
      id: 'hockey.eihl',
      espnPath: 'hockey/eihl',
      sportsDbId: '4381',
      name: 'Elite Ice Hockey League',
      shortName: 'EIHL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/b3ohv51743268423.png',
      region: 'Hockey',
      hasStandings: false,
      seriesPhrases: ['elite league', 'eihl']),
  SportsLeague(
      id: 'australian-football.afl',
      espnPath: 'australian-football/afl',
      name: 'AFL',
      shortName: 'AFL',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/afl.png',
      region: 'Other'),
  SportsLeague(
      id: 'rugby.270557',
      espnPath: 'rugby/270557',
      name: 'United Rugby Championship',
      shortName: 'URC',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Other'),
  SportsLeague(
      id: 'rugby.164205',
      espnPath: 'rugby/164205',
      name: 'Rugby World Cup',
      shortName: 'RWC',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Other'),
  SportsLeague(
      id: 'volleyball.womens-college-volleyball',
      espnPath: 'volleyball/womens-college-volleyball',
      name: "NCAA Women's Volleyball",
      shortName: 'NCAA WVB',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/sports-volleyball-solid.png',
      region: 'Other'),
  SportsLeague(
      id: 'college-football.big-sky',
      espnPath: 'football/college-football',
      espnGroup: '20',
      name: 'Big Sky Football',
      shortName: 'BSKY',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/ncaa_conf/500/20.png',
      region: 'College'),
  SportsLeague(
      id: 'mens-college-basketball.big-sky',
      espnPath: 'basketball/mens-college-basketball',
      espnGroup: '5',
      name: 'Big Sky Basketball',
      shortName: 'BSKY',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/ncaa_conf/500/20.png',
      region: 'College'),

  SportsLeague(
      id: 'rugby.six-nations',
      espnPath: 'rugby/180659',
      name: 'Six Nations',
      shortName: '6N',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby.championship',
      espnPath: 'rugby/244293',
      name: 'The Rugby Championship',
      shortName: 'TRC',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby',
      hasStandings: false),
  SportsLeague(
      id: 'rugby.world-cup',
      espnPath: 'rugby/164205',
      name: 'Rugby World Cup',
      shortName: 'RWC',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby.tests',
      espnPath: 'rugby/289234',
      name: 'Rugby Test Matches',
      shortName: 'TESTS',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby',
      hasStandings: false),
  SportsLeague(
      id: 'rugby.prem',
      espnPath: 'rugby/267979',
      name: 'Premiership Rugby',
      shortName: 'PREM',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby.urc',
      espnPath: 'rugby/270557',
      name: 'United Rugby Championship',
      shortName: 'URC',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby.top14',
      espnPath: 'rugby/270559',
      name: 'Top 14',
      shortName: 'TOP14',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby',
      homeTags: ['fr']),
  SportsLeague(
      id: 'rugby.champions-cup',
      espnPath: 'rugby/271937',
      name: 'Champions Cup',
      shortName: 'ECC',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby.super-rugby',
      espnPath: 'rugby/242041',
      name: 'Super Rugby Pacific',
      shortName: 'SRP',
      logoUrl:
          'https://a.espncdn.com/redesign/assets/img/icons/ESPN-icon-rugby.png',
      region: 'Rugby'),
  SportsLeague(
      id: 'rugby-league.nrl',
      espnPath: 'rugby-league/3',
      name: 'NRL',
      shortName: 'NRL',
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500/nrl.png',
      region: 'Rugby'),

  SportsLeague(
      id: 'rugby-league.superleague',
      espnPath: 'rugby-league/superleague',
      sportsDbId: '4415',
      name: 'Super League',
      shortName: 'SL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/gp2sfv1641835011.png',
      region: 'Rugby',
      hasStandings: false,
      seriesPhrases: ['rugby league']),
  SportsLeague(
      id: 'rugby-league.championship',
      espnPath: 'rugby-league/championship',
      sportsDbId: '4589',
      name: 'RFL Championship',
      shortName: 'RFL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/t5nqmu1765970321.png',
      region: 'Rugby',
      hasStandings: false,
      seriesPhrases: ['rugby league']),

  SportsLeague(
      id: 'cricket.international',
      espnPath: 'cricket/international',
      name: 'International Cricket',
      shortName: 'INTL',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-cricket.png',
      region: 'Cricket',
      hasStandings: false,
      cricketInternational: CricketInternational.men),
  SportsLeague(
      id: 'cricket.international-women',
      espnPath: 'cricket/international-women',
      name: "Women's International Cricket",
      shortName: 'INTL W',
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/redesign/assets/img/icons/ESPN-icon-cricket.png',
      region: 'Cricket',
      hasStandings: false,
      cricketInternational: CricketInternational.women),
  SportsLeague(
      id: 'cricket.ipl',
      espnPath: 'cricket/8048',
      name: 'Indian Premier League',
      shortName: 'IPL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/cricket/500/8048.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'cricket.bbl',
      espnPath: 'cricket/8044',
      name: 'Big Bash League',
      shortName: 'BBL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/cricket/500/8044.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'cricket.psl',
      espnPath: 'cricket/8679',
      name: 'Pakistan Super League',
      shortName: 'PSL',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/4xo0kt1709121687.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'cricket.sa20',
      espnPath: 'cricket/21275',
      name: 'SA20',
      shortName: 'SA20',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/aakvuk1734183412.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'cricket.cpl',
      espnPath: 'cricket/8623',
      name: 'Caribbean Premier League',
      shortName: 'CPL',
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/cricket/500/8623.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'cricket.t20-blast',
      espnPath: 'cricket/8053',
      name: 'T20 Blast',
      shortName: 'BLAST',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/m1lsns1649766933.png',
      region: 'Cricket'),
  SportsLeague(
      id: 'darts.pdc',
      espnPath: 'darts/pdc',
      sportsDbId: '4554',
      name: 'PDC Darts',
      shortName: 'PDC',
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/isf07m1555602216.png',
      region: 'Darts',
      hasStandings: false,
      kind: SportsKind.fight,
      seriesPhrases: ['pdc', 'darts']),
];

const List<String> kSportsLeagueRegions = [
  'England',
  'Spain',
  'Germany',
  'Italy',
  'France',
  'Europe',
  'Cups',
  'Americas',
  'World',
  'Women',
  'Basketball',
  'College',
  'Hockey',
  'Baseball',
  'Rugby',
  'Cricket',
  'Golf',
  'Tennis',
  'Fighting',
  'Darts',
  'Motorsport',
  'Other',
];

SportsLeague? sportsLeagueById(String id) {
  for (final l in kSportsLeagues) {
    if (l.id == id) return l;
  }
  for (final l in kSportsLeagueBank) {
    if (l.id == id) return l;
  }
  return null;
}

String? sportsLogoUrl(String? url, {int size = 96}) {
  if (url == null || url.isEmpty) return null;

  if (url.startsWith('https://r2.thesportsdb.com/') && url.endsWith('.png')) {
    return '$url/tiny';
  }
  const host = 'https://a.espncdn.com/';
  if (!url.startsWith(host) || url.contains('/combiner/')) return url;
  final path = url.substring(host.length - 1);
  return '${host}combiner/i?img=$path&w=$size&h=$size';
}

String? sportsDarkLogoUrl(String? url) {
  if (url == null) return null;
  for (final segment in const ['/500/scoreboard/', '/500/']) {
    if (url.contains(segment)) return url.replaceFirst(segment, '/500-dark/');
  }
  return null;
}

enum GameState { pre, live, post }

class SportsTeam {
  const SportsTeam({
    required this.id,
    required this.name,
    required this.shortName,
    required this.abbreviation,
    this.logoUrl,
    this.color,
    this.record,
    this.score,
    this.pollRank,
  });

  final String id;

  final int? pollRank;

  final String name;

  final String shortName;
  final String abbreviation;
  final String? logoUrl;

  final String? color;

  final String? record;
  final String? score;
}

class SportsGame {
  const SportsGame({
    required this.id,
    required this.league,
    required this.start,
    required this.state,
    required this.statusText,
    required this.home,
    required this.away,
    this.broadcasts = const [],
    this.event,
    this.end,
    this.leaders = const [],
    this.situation,
    this.odds,
    this.lastDay,
  });

  final DateTime? lastDay;

  final SportsOdds? odds;

  final List<SportsLeader> leaders;

  final SportsSituation? situation;

  final String id;
  final SportsLeague league;
  final DateTime start;

  final DateTime? end;

  final SportsEventInfo? event;
  final GameState state;

  final String statusText;
  final SportsTeam home;
  final SportsTeam away;

  final List<String> broadcasts;

  bool get _homeFirst => league.homeFirst || league.kind != SportsKind.team;
  SportsTeam get first => _homeFirst ? home : away;
  SportsTeam get second => _homeFirst ? away : home;
  String get joiner => _homeFirst ? 'vs' : 'at';

  bool get isEventOnly =>
      league.isField ||
      (league.kind == SportsKind.fight &&
          (home.name.isEmpty || away.name.isEmpty));

  String get title => isEventOnly
      ? (event?.title ?? first.name)
      : '${first.shortName} $joiner ${second.shortName}';
}

class SportsOdds {
  const SportsOdds({
    this.provider,
    this.details,
    this.total,
    this.homeMoneyline,
    this.awayMoneyline,
    this.drawMoneyline,
    this.homeSpread,
    this.awaySpread,
    this.homeSpreadOdds,
    this.awaySpreadOdds,
    this.overOdds,
    this.underOdds,
  });

  final String? provider;

  final String? details;

  final String? total;
  final String? homeMoneyline;
  final String? awayMoneyline;

  final String? drawMoneyline;
  final String? homeSpread;
  final String? awaySpread;
  final String? homeSpreadOdds;
  final String? awaySpreadOdds;
  final String? overOdds;
  final String? underOdds;

  String get line => [
        if (details != null) details!,
        if (total != null) 'O/U $total',
      ].join(' · ');

  bool get isEmpty =>
      line.isEmpty && homeMoneyline == null && awayMoneyline == null;
}

class SportsLeader {
  const SportsLeader({
    required this.stat,
    required this.name,
    required this.value,
    this.teamId,
    this.position,
  });

  final String stat;

  final String name;

  final String value;
  final String? teamId;

  final String? position;
}

class SportsSituation {
  const SportsSituation({
    this.text,
    this.possessionTeamId,
    this.redZone = false,
    this.lastPlay,
  });

  final String? text;
  final String? possessionTeamId;
  final bool redZone;
  final String? lastPlay;
}

class SportsGameSummary {
  const SportsGameSummary({
    this.teamStats = const [],
    this.players = const {},
    this.leaders = const {},
    this.injuries = const {},
    this.goals = const [],
    this.scoringPlays = const [],
    this.tables = const [],
    this.videos = const [],
  });

  final List<GameHighlight> videos;

  final List<(String, String, String)> teamStats;

  final Map<String, List<SportsPlayerGroup>> players;

  final Map<String, List<SportsLeader>> leaders;

  final Map<String, List<SportsInjury>> injuries;

  final List<SportsGoal> goals;

  final List<SportsGoal> scoringPlays;

  final List<SportsSummaryTable> tables;

  bool get isEmpty =>
      teamStats.isEmpty &&
      players.isEmpty &&
      leaders.isEmpty &&
      goals.isEmpty &&
      tables.isEmpty;
}

class SportsPlayerGroup {
  const SportsPlayerGroup(
      {required this.title, required this.labels, required this.rows});

  final String title;
  final List<String> labels;

  final List<(String, List<String>)> rows;
}

class SportsInjury {
  const SportsInjury(
      {required this.name, required this.status, this.position, this.detail});
  final String name;
  final String status;
  final String? position;
  final String? detail;
}

class SportsGoal {
  const SportsGoal(
      {required this.minute,
      required this.scorer,
      this.teamId,
      this.penalty = false,
      this.period,
      this.assists = const [],
      this.score});
  final String minute;
  final String scorer;
  final String? teamId;
  final bool penalty;

  final String? period;

  final List<String> assists;

  final String? score;
}

class SportsSummaryTable {
  const SportsSummaryTable(
      {required this.title, required this.labels, required this.rows});

  final String title;
  final List<String> labels;

  final List<(String, String, List<String>)> rows;
}

class SportsEventEntry {
  const SportsEventEntry({
    required this.position,
    required this.name,
    this.flagUrl,
    this.value,
  });

  final String position;

  final String name;
  final String? flagUrl;

  final String? value;
}

class SportsEventInfo {
  const SportsEventInfo({
    required this.title,
    this.session,
    this.venue,
    this.leaders = const [],
  });

  final String title;

  final String? session;

  final String? venue;

  final List<SportsEventEntry> leaders;
}

class SportsStandingRow {
  const SportsStandingRow({
    required this.team,
    required this.position,
    required this.stats,
    this.noteColor,
    this.note,
  });

  final SportsTeam team;

  final int position;
  final Map<String, String> stats;

  final String? noteColor;
  final String? note;

  String stat(String name) => stats[name] ?? '';
}

class SportsStandingGroup {
  const SportsStandingGroup({required this.name, required this.rows});
  final String name;
  final List<SportsStandingRow> rows;
}

class FollowedTeam {
  const FollowedTeam(this.leagueId, this.teamId);

  final String leagueId;
  final String teamId;

  static FollowedTeam? parse(String raw) {
    final i = raw.indexOf('|');
    if (i <= 0 || i == raw.length - 1) return null;
    return FollowedTeam(raw.substring(0, i), raw.substring(i + 1));
  }

  String get key => '$leagueId|$teamId';

  @override
  bool operator ==(Object other) =>
      other is FollowedTeam &&
      other.leagueId == leagueId &&
      other.teamId == teamId;

  @override
  int get hashCode => Object.hash(leagueId, teamId);
}

class SportsTeamSchedule {
  const SportsTeamSchedule({
    required this.league,
    required this.team,
    required this.games,
    this.standingSummary,
  });

  final SportsLeague league;

  final SportsTeam team;

  final String? standingSummary;

  final List<SportsGame> games;

  SportsGame? get nextGame =>
      games.where((g) => g.state == GameState.live).firstOrNull ??
      games.where((g) => g.state == GameState.pre).firstOrNull;

  SportsGame? get lastGame =>
      games.where((g) => g.state == GameState.post).lastOrNull;

  List<SportsGame> upcoming({int days = 14}) {
    final until = DateTime.now().toUtc().add(Duration(days: days));
    return [
      for (final g in games)
        if (g.state == GameState.live ||
            (g.state == GameState.pre && g.start.isBefore(until)))
          g,
    ];
  }
}

class SportsStandings {
  const SportsStandings({
    required this.league,
    required this.groups,
    this.season,
    this.preseason = false,
  });

  final SportsLeague league;
  final List<SportsStandingGroup> groups;

  final String? season;

  final bool preseason;
}
