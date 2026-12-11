import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sports.dart';
import 'greek_sports_names.dart';
import 'perf_diagnostics.dart';
import '../utils/channel_name_matching.dart';
import 'epg_service.dart';
import 'storage_service.dart';
import 'real_4k_channels.dart';
import 'sports_channel_countries.dart';
import '../l10n/l10n.dart';

enum MatchReason { pick, name, guide, teamChannel, network }

extension MatchReasonLabel on MatchReason {
  String get label => switch (this) {
        MatchReason.pick => tr('Your pick'),
        MatchReason.name => tr('Found by its name'),
        MatchReason.guide => tr('Found in the guide'),
        MatchReason.teamChannel => tr("Team's channel, no guide listing"),
        MatchReason.network => tr('Broadcaster, no guide listing'),
      };
}

enum NoMatchCause { hiddenChannel, guideNotReaching, notFound }

class NoMatch {
  const NoMatch(this.cause, [this.channelName]);
  final NoMatchCause cause;

  final String? channelName;

  String get short => switch (cause) {
        NoMatchCause.hiddenChannel =>
          tr('On a hidden channel — OK to pick one'),
        NoMatchCause.guideNotReaching =>
          tr('Not in your guide yet — OK to pick one'),
        NoMatchCause.notFound => tr('No channel found — OK to pick one'),
      };

  String? get card => switch (cause) {
        NoMatchCause.hiddenChannel => tr('Only on a hidden channel'),
        NoMatchCause.guideNotReaching => tr('Not in your guide yet'),
        NoMatchCause.notFound => null,
      };

  String get reason => switch (cause) {
        NoMatchCause.hiddenChannel => tr(
            'Only found on {channel}, which is hidden in your lists.',
            {'channel': channelName ?? ''}),
        NoMatchCause.guideNotReaching => tr(
            "Your guide doesn't cover this game's time yet. Update the guide closer to the game."),
        NoMatchCause.notFound =>
          tr('No channel name or guide listing names this game.'),
      };
}

List<ChannelMatch> distinctCopiesFirst(List<ChannelMatch> sorted, int limit) {
  final leaders = <ChannelMatch>[];
  final copies = <String, List<ChannelMatch>>{};
  for (final m in sorted) {
    final key = channelCopyKey(m.channel.sourceName);
    final group = key.isEmpty ? null : copies[key];
    if (group != null) {
      group.add(m);
    } else if (leaders.length < limit) {
      leaders.add(m);
      if (key.isNotEmpty) copies[key] = [];
    }
  }
  return [
    ...leaders,
    for (final m in leaders) ...?copies[channelCopyKey(m.channel.sourceName)],
  ];
}

({SportsGame game, List<ChannelMatch> sources})? gameOnChannel(Channel channel,
    Iterable<SportsGame> games, Map<String, List<ChannelMatch>> matches) {
  final copyKey = channelCopyKey(channel.sourceName);
  ({SportsGame game, List<ChannelMatch> sources})? best;
  var bestRank = -1;
  for (final g in games) {
    final sources = matches[SportsChannelPicks.eventKey(g)];
    if (sources == null || sources.isEmpty) continue;
    var at = sources.indexWhere((m) => m.channel.id == channel.id);
    final exact = at >= 0;
    if (!exact && copyKey.isNotEmpty) {
      at = sources
          .indexWhere((m) => channelCopyKey(m.channel.sourceName) == copyKey);
    }
    if (at < 0) continue;
    final m = sources[at];
    final flags = (exact ? 8 : 0) +
        (m.reason == MatchReason.pick ? 4 : 0) +
        (m.gameEvidence ? 2 : 0) +
        (g.state == GameState.live ? 1 : 0);

    final total = flags * 100000 + m.score.clamp(0, 99999);
    if (total <= bestRank) continue;
    bestRank = total;
    best = (
      game: g,
      sources: exact
          ? sources
          : [
              ...sources.take(at + 1),
              ChannelMatch(channel, m.reason, m.score,
                  detail: m.detail, gameEvidence: m.gameEvidence),
              ...sources.skip(at + 1),
            ],
    );
  }
  return best;
}

class ChannelMatch {
  const ChannelMatch(this.channel, this.reason, this.score,
      {this.detail, this.gameEvidence = false});
  final Channel channel;
  final MatchReason reason;
  final int score;

  final bool gameEvidence;

  final String? detail;
}

class SportsChannelPicks {
  SportsChannelPicks._(this._storage, this._events, this.teams);

  factory SportsChannelPicks.load(StorageService storage) {
    final events = <String, _EventPick>{};
    final teams = <String, String>{};
    final raw = storage.getSportsChannelPicks();
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final cutoff = DateTime.now()
            .subtract(const Duration(days: 7))
            .millisecondsSinceEpoch;
        (m['events'] as Map<String, dynamic>? ?? {}).forEach((k, v) {
          final p =
              _EventPick((v as Map)['c'] as String, (v['t'] as num).toInt());
          if (p.savedAtMs > cutoff) events[k] = p;
        });
        (m['teams'] as Map<String, dynamic>? ?? {})
            .forEach((k, v) => teams[k] = v as String);
      } catch (_) {

      }
    }
    return SportsChannelPicks._(storage, events, teams);
  }

  final StorageService _storage;
  final Map<String, _EventPick> _events;
  final Map<String, String> teams;

  static String eventKey(SportsGame g) => '${g.league.id}:${g.id}';
  static String teamKey(SportsGame g, SportsTeam t) => '${g.league.id}:${t.id}';

  static String seriesKey(SportsGame g) => '${g.league.id}:*';

  String? channelIdFor(SportsGame g) =>
      _events[eventKey(g)]?.channelId ??
      (g.league.kind != SportsKind.team
          ? teams[seriesKey(g)]
          : teams[teamKey(g, g.first)] ?? teams[teamKey(g, g.second)]);

  Future<void> pickForSeries(SportsGame g, String channelId) {
    _reload();
    teams[seriesKey(g)] = channelId;
    _events.remove(eventKey(g));
    return _save();
  }

  Future<void> pickForGame(SportsGame g, String channelId) {
    _reload();
    _events[eventKey(g)] =
        _EventPick(channelId, DateTime.now().millisecondsSinceEpoch);
    return _save();
  }

  Future<void> pickForTeam(SportsGame g, SportsTeam t, String channelId) {
    _reload();
    teams[teamKey(g, t)] = channelId;

    _events.remove(eventKey(g));
    return _save();
  }

  String? preferredChannel(String leagueId, String teamId) =>
      teams['$leagueId:$teamId'];

  Future<void> setPreferredChannel(
      String leagueId, String teamId, String? channelId) {
    _reload();
    final key = '$leagueId:$teamId';
    if (channelId == null) {
      teams.remove(key);
    } else {
      teams[key] = channelId;
    }
    return _save();
  }

  static const _redZoneKey = 'redzone';
  String? get redZoneChannelId => teams[_redZoneKey];

  Future<void> setRedZone(String? channelId) {
    _reload();
    if (channelId == null) {
      teams.remove(_redZoneKey);
    } else {
      teams[_redZoneKey] = channelId;
    }
    return _save();
  }

  Future<void> clearFor(SportsGame g) {
    _reload();
    _events.remove(eventKey(g));
    final c = teams[teamKey(g, g.first)];
    final d = teams[teamKey(g, g.second)];
    if (c != null) teams.remove(teamKey(g, g.first));
    if (d != null) teams.remove(teamKey(g, g.second));
    teams.remove(seriesKey(g));
    return _save();
  }

  bool get preferQuality => _storage.getSportsPreferQuality();

  SportsCountryPreferences get countryPreferences =>
      SportsCountryPreferences.load(_storage);

  String? get preferredPlaylist => _storage.getSportsPreferredPlaylist();

  List<ChannelMatch> orderMatches(List<ChannelMatch> matches,
      {SportsCountryPreferences? countries}) {
    final ordered = preferQuality ? preferSportsSources(matches) : matches;
    final preferences = countries ?? countryPreferences;
    final playlist = preferredPlaylist;
    if (preferences.selected.isEmpty && playlist == null) return ordered;
    final indices = {for (final (i, match) in ordered.indexed) match: i};
    final preferred = {
      for (final match in ordered)
        match: preferences.selected.isNotEmpty &&
            preferences.prefers(match.channel)
    };
    if (!preferred.values.any((value) => value) &&
        !ordered.any((match) => match.channel.playlistId == playlist)) {
      return ordered;
    }
    int tier(ChannelMatch match) => match.reason == MatchReason.pick
        ? (match.score >= 1000 ? 0 : 1)
        : match.gameEvidence
            ? 2
            : 3;
    return [...ordered]..sort((a, b) {
        final evidence = tier(a).compareTo(tier(b));
        if (evidence != 0) return evidence;
        if (tier(a) != 0 && playlist != null) {
          final aPlaylist = a.channel.playlistId == playlist;
          final bPlaylist = b.channel.playlistId == playlist;
          if (aPlaylist != bPlaylist) return aPlaylist ? -1 : 1;
        }
        if (tier(a) != 0 && preferred[a] != preferred[b]) {
          return preferred[a]! ? -1 : 1;
        }

        return indices[a]!.compareTo(indices[b]!);
      });
  }

  void _reload() {
    final latest = SportsChannelPicks.load(_storage);
    _events
      ..clear()
      ..addAll(latest._events);
    teams
      ..clear()
      ..addAll(latest.teams);
  }

  Future<void> _save() => _storage.setSportsChannelPicks(jsonEncode({
        'events': _events
            .map((k, v) => MapEntry(k, {'c': v.channelId, 't': v.savedAtMs})),
        'teams': teams,
      }));
}

class _EventPick {
  const _EventPick(this.channelId, this.savedAtMs);
  final String channelId;
  final int savedAtMs;
}

String sportsNormalize(String s) {

  if (hasGreek(s)) s = greekToLatin(s);
  final buffer = StringBuffer(' ');
  var lastSpace = true;

  for (final rune in s.toLowerCase().runes) {
    final isAscii = (rune >= 0x61 && rune <= 0x7a) ||
        (rune >= 0x30 && rune <= 0x39) ||
        rune == 0x2b;
    String? ch = isAscii ? String.fromCharCode(rune) : null;
    if (ch == null && rune > 0x7f) ch = _foldAccents[String.fromCharCode(rune)];
    if (ch != null) {
      buffer.write(ch);
      lastSpace = false;
    } else if (!lastSpace) {
      buffer.write(' ');
      lastSpace = true;
    }
  }
  if (!lastSpace) buffer.write(' ');
  return buffer.toString();
}

const Map<String, String> _foldAccents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ø': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ß': 'ss',

  'č': 'c',
  'ć': 'c',
  'š': 's',
  'ž': 'z',
  'đ': 'd',
  'ş': 's',
  'ğ': 'g',
  'ı': 'i',
  'ł': 'l',
  'ą': 'a',
  'ę': 'e',
  'ń': 'n',
  'ś': 's',
  'ź': 'z',
  'ż': 'z',
  'ő': 'o',
  'ű': 'u',
  'ř': 'r',
  'ě': 'e',
  'ů': 'u',
  'ț': 't',
  'ș': 's',
  'ă': 'a',
};

const Set<String> _streamingOnly = {
  'ESPN+',
  'PEACOCK',
  'PRIME VIDEO',
  'APPLE TV',
  'APPLE TV+',
  'PARAMOUNT+',
  'NETFLIX',
  'DAZN',
  'NFL+',
  'NBA LEAGUE PASS',
  'NHL.TV',
  'MLB.TV',
  'MAX',
  'YOUTUBE',
  'FUBO',
  'ESPN UNLMTD',
};

const Map<String, List<String>> _networkAliases = {
  'MNMT': ['monumental'],
  'MONUMENTAL': ['monumental'],
  'NBC SPORTS CA': ['nbc sports california', 'nbcs california'],
  'NBCS-CA': ['nbc sports california', 'nbcs california'],
  'NBC SPORTS BA': ['nbc sports bay area', 'nbcs bay area'],
  'NBCS-BA': ['nbc sports bay area', 'nbcs bay area'],
  'NBC SPORTS PH': ['nbc sports philadelphia', 'nbcs philadelphia'],
  'NBCS-PH': ['nbc sports philadelphia', 'nbcs philadelphia'],
  'NBC SPORTS BOS': ['nbc sports boston', 'nbcs boston'],
  'NBCS-BOS': ['nbc sports boston', 'nbcs boston'],
  'CHSN': ['chicago sports network', 'chsn'],
  'GCSEN': ['gulf coast sports', 'gcsen'],
  'YES': ['yes network'],
  'MSG': ['msg'],
  'MSGSN': ['msg sportsnet', 'msg 2', 'msg'],
  'SNY': ['sny'],
  'NESN': ['nesn'],
  'MASN': ['masn'],
  'MARQUEE': ['marquee'],
  'SPECTRUM SN': ['spectrum sportsnet'],
  'SPECTRUM SPORTSNET': ['spectrum sportsnet'],
  'SPECTRUM SPORTSNET LA': ['spectrum sportsnet la', 'sportsnet la'],
  'SNLA': ['spectrum sportsnet la', 'sportsnet la'],
  'ALT': ['altitude'],
  'ALTITUDE': ['altitude'],
  'ROOT SPORTS': ['root sports'],
  'ROOT': ['root sports'],
  'SCHN': ['space city'],
  'SPACE CITY HOME NETWORK': ['space city'],
  'FDSDET': [
    'fanduel sports network detroit',
    'fanduel sports detroit',
    'bally sports detroit'
  ],
  'FDSFL': [
    'fanduel sports network florida',
    'fanduel sports florida',
    'bally sports florida'
  ],
  'FDSSUN': [
    'fanduel sports network sun',
    'fanduel sports sun',
    'bally sports sun'
  ],
  'FDSSE': [
    'fanduel sports network southeast',
    'fanduel sports southeast',
    'bally sports southeast'
  ],
  'FDSSO': [
    'fanduel sports network south',
    'fanduel sports south',
    'bally sports south'
  ],
  'FDSIN': [
    'fanduel sports network indiana',
    'fanduel sports indiana',
    'bally sports indiana'
  ],
  'FDSOH': [
    'fanduel sports network ohio',
    'fanduel sports ohio',
    'bally sports ohio'
  ],
  'FDSWI': [
    'fanduel sports network wisconsin',
    'fanduel sports wisconsin',
    'bally sports wisconsin'
  ],
  'FDSN': [
    'fanduel sports network north',
    'fanduel sports north',
    'bally sports north'
  ],
  'FDSNO': [
    'fanduel sports network new orleans',
    'fanduel sports new orleans',
    'bally sports new orleans'
  ],
  'FDSSW': [
    'fanduel sports network southwest',
    'fanduel sports southwest',
    'bally sports southwest'
  ],
  'FDSMW': [
    'fanduel sports network midwest',
    'fanduel sports midwest',
    'bally sports midwest'
  ],
  'FDSOK': [
    'fanduel sports network oklahoma',
    'fanduel sports oklahoma',
    'bally sports oklahoma'
  ],
  'FDSSD': [
    'fanduel sports network san diego',
    'fanduel sports san diego',
    'bally sports san diego'
  ],
  'FDSWC': [
    'fanduel sports network socal',
    'fanduel sports socal',
    'bally sports socal'
  ],
  'FDSKC': [
    'fanduel sports network kansas city',
    'fanduel sports kansas city',
    'bally sports kansas city'
  ],
  'FDSCIN': [
    'fanduel sports network cincinnati',
    'fanduel sports cincinnati',
    'bally sports ohio'
  ],
};

const Map<String, List<String>> _usNetworkNames = {
  'CBSSN': ['cbs sports network'],
  'NFL NET': ['nfl network'],
  'NHL NET': ['nhl network'],
  'NBC SPORTS PHIL': ['nbc sports philadelphia'],
  'USA NET': ['usa network', 'usa network east'],
};

final RegExp _callSign =
    RegExp(r'^([KW][A-Z]{2,3})(?:-(?:TV|DT|CD|LD))?(?: \d+)?$');

const Set<String> _englishTags = {'us', 'usa', 'ca', 'uk', 'en', 'english'};

const Set<String> _foreignTags = {
  'es',
  'se',
  'fi',
  'de',
  'fr',
  'nl',
  'it',
  'pt',
  'pl',
  'ru',
  'ar',
  'tr',
  'br',
  'mx',
  'dk',
  'no',
  'gr',
  'ro',
  'hu',
  'cz',
  'al',
  'rs',
  'hr',
  'bg',
  'espanol',
  'beisbol',
  'latino',
  'latam',
  'arabic',
  'francais',
};

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'sept': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

const List<List<String>> _abbrGroups = [
  ['WSH', 'WAS'],
  ['GS', 'GSW'],
  ['NO', 'NOP', 'NOR', 'NOS'],
  ['NY', 'NYK'],
  ['SA', 'SAS'],
  ['UTAH', 'UTA'],
  ['PHX', 'PHO'],
  ['BKN', 'BRK'],
  ['JAX', 'JAC'],
  ['LV', 'LVR'],
  ['VGK', 'VEG'],
  ['NE', 'NWE'],
  ['GB', 'GNB'],
  ['SF', 'SFO', 'SFG'],
  ['TB', 'TAM', 'TBL', 'TBR'],
  ['KC', 'KCC', 'KCR'],
  ['LA', 'LAK'],
  ['NJ', 'NJD'],
  ['SJ', 'SJS'],
  ['MTL', 'MON'],
  ['CGY', 'CAL'],
  ['NSH', 'NAS'],
  ['CBJ', 'CLB'],
  ['CHW', 'CWS'],
  ['SD', 'SDP'],
  ['ARI', 'AZ'],
];

final Map<String, String> _abbrCanonical = {
  for (final group in _abbrGroups)
    for (final code in group) code: group.first,
};

String _canonicalAbbr(String code) => _abbrCanonical[code] ?? code;

List<String> _codePairTerms(SportsGame g) {
  if (g.league.kind != SportsKind.team) return const [];
  final a = g.away.abbreviation.trim();
  final h = g.home.abbreviation.trim();
  if (a.length < 2 || h.length < 2 || a == h) return const [];
  return [
    for (final sep in [' @ ', '@', ' at ']) '$a$sep$h',
    for (final (x, y) in [(a, h), (h, a)])
      for (final sep in [' vs ', ' vs. ', ' v ', ' - ', '-']) '$x$sep$y',
  ];
}

typedef _AbbrEvent = ({
  int index,
  String first,
  String second,
  bool at,
  int minutes,
  String? zone,
  Set<String> sports,
});

const Map<String, List<String>> _groupSports = {
  'basketball': ['basketball'],
  'nba': ['basketball'],
  'wnba': ['basketball'],
  'ncaab': ['basketball'],
  'hockey': ['hockey'],
  'nhl': ['hockey'],
  'ahl': ['hockey'],
  'echl': ['hockey'],
  'qmjhl': ['hockey'],
  'lhjmq': ['hockey'],
  'baseball': ['baseball'],
  'mlb': ['baseball'],
  'nfl': ['football'],
  'ncaaf': ['football'],
  'cfl': ['football'],
  'football': ['football', 'soccer'],
  'soccer': ['soccer'],
  'mls': ['soccer'],
  'futbol': ['soccer'],
};

Set<String> _sportsOfGroup(String group) => {
      for (final w in sportsNormalize(group).trim().split(' '))
        ...?_groupSports[w],
    };

final _abbrPair = RegExp(
    r'(?<![A-Za-z])([A-Z]{2,4})\s*(@|vs\.?|VS\.?|v|V|at|AT)\s*([A-Z]{2,4})(?![A-Za-z])');
final _clock = RegExp(
    r'(?<![\d:])(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?(?![\w:])',
    caseSensitive: false);
final _zoneTag = RegExp(r'\b(E|C|M|P)(?:S|D)?T\b');

_AbbrEvent? _parseAbbrEvent(int index, String name, String group) {
  if (!name.contains('@') && !name.contains(RegExp(r'\b(vs|VS|v|V|at|AT)\b'))) {
    return null;
  }
  final pair = _abbrPair.firstMatch(name);
  if (pair == null) return null;
  int? minutes;
  for (final m in _clock.allMatches(name)) {
    if (m.group(2) == null && m.group(3) == null) continue;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2) ?? '0');
    if (h > 23 || min > 59) continue;
    minutes = (h % 12) * 60 + min;
    break;
  }
  if (minutes == null) return null;
  final sep = pair.group(2)!.toLowerCase();
  return (
    index: index,
    first: _canonicalAbbr(pair.group(1)!),
    second: _canonicalAbbr(pair.group(3)!),
    at: sep == '@' || sep == 'at',
    minutes: minutes,
    zone: _zoneTag.firstMatch(name)?.group(1)?.toLowerCase(),
    sports: _sportsOfGroup(group),
  );
}

Duration _easternOffset(DateTime utc) {
  DateTime nthSunday(int month, int n) {
    final first = DateTime.utc(utc.year, month, 1);
    final toSunday = (DateTime.sunday - first.weekday) % 7;
    return first.add(Duration(days: toSunday + 7 * (n - 1)));
  }

  final start = nthSunday(3, 2).add(const Duration(hours: 7));
  final end = nthSunday(11, 1).add(const Duration(hours: 6));
  final dst = !utc.isBefore(start) && utc.isBefore(end);
  return Duration(hours: dst ? -4 : -5);
}

const Map<String, String> _languageTags = {'el': 'gr'};

class SportsChannelMatcher {
  SportsChannelMatcher(this._epg);

  static SportsChannelMatcher? _shared;

  static SportsChannelMatcher shared(EpgService epg) {
    final m = _shared;
    if (m != null && identical(m._epg, epg)) return m;
    return _shared = SportsChannelMatcher(epg);
  }

  final EpgService _epg;

  List<Channel> _channels = const [];
  List<String> _names = const [];
  Map<String, List<int>> _tokenIndex = {};
  Map<String, List<int>> _byCanonical = {};
  Map<String, List<int>> _byEpgId = {};
  Map<String, int> _byId = {};
  List<_AbbrEvent> _abbrEvents = const [];
  int? _preparedFor;

  List<Channel> _hidden = const [];
  List<String>? _hiddenNames;
  Map<String, String> _hiddenByEpgId = {};

  Map<String, String> _hiddenHits = {};

  Future<List<String>> _hiddenNormalized() async {
    final done = _hiddenNames;
    if (done != null) return done;
    final hidden = _hidden;
    final names = List<String>.filled(hidden.length, '');
    for (var i = 0; i < hidden.length; i++) {
      if (i % 400 == 399) await Future<void>.delayed(Duration.zero);
      names[i] = sportsNormalize(hidden[i].sourceName);
    }
    if (identical(hidden, _hidden)) _hiddenNames = names;
    return names;
  }

  final Map<String, NoMatch> _noMatch = {};

  NoMatch? whyNoMatch(SportsGame g) => _noMatch[SportsChannelPicks.eventKey(g)];

  static NoMatch? sharedWhyNoMatch(SportsGame g) => _shared?.whyNoMatch(g);

  Channel? channelById(String id) {
    final i = _byId[id];
    return i == null ? null : _channels[i];
  }

  List<Channel> get channels => _channels;

  Future<void> prepare(List<Channel> channels,
      {List<Channel> hidden = const []}) async {
    while (_preparing != null) {
      await _preparing;
    }
    final done = Completer<void>();
    _preparing = done.future;
    try {
      await PerfDiagnostics.task(
          'matcherPrepare', () => _prepare(channels, hidden: hidden));
    } finally {
      _preparing = null;
      done.complete();
    }
  }

  Future<void>? _preparing;

  Future<void> _prepare(List<Channel> channels,
      {List<Channel> hidden = const []}) async {

    var signature = Object.hash(channels.length, hidden.length);
    var n = 0;
    for (final list in [channels, hidden]) {
      for (final c in list) {
        if (++n % 4000 == 0) await Future<void>.delayed(Duration.zero);
        signature = Object.hash(signature, c.id, c.sourceName, c.epgId);
      }
    }
    if (_preparedFor == signature) return;
    final tokenIndex = <String, List<int>>{};
    final byCanonical = <String, List<int>>{};
    final byEpgId = <String, List<int>>{};
    final byId = <String, int>{};
    final abbrEvents = <_AbbrEvent>[];
    channels = List.of(channels);
    hidden = List.of(hidden);
    final names = List<String>.filled(channels.length, '');
    for (var i = 0; i < channels.length; i++) {
      if (i % 400 == 399) await Future<void>.delayed(Duration.zero);
      final c = channels[i];
      final norm = sportsNormalize(c.sourceName);
      names[i] = norm;
      byId[c.id] = i;
      for (final t in norm.trim().split(' ')) {
        if (t.length < 3) continue;
        final list = tokenIndex[t] ??= <int>[];
        if (list.isEmpty || list.last != i) list.add(i);
      }
      final canon = canonicalChannelKey(c.sourceName);
      if (canon.isNotEmpty) (byCanonical[canon] ??= <int>[]).add(i);
      (byEpgId[normalizeEpgId(c.epgId)] ??= <int>[]).add(i);
      if (_parseAbbrEvent(i, c.sourceName, c.group) case final e?) {
        abbrEvents.add(e);
      }
    }
    _channels = channels;
    _abbrEvents = abbrEvents;
    _names = names;
    _tokenIndex = tokenIndex;
    _byCanonical = byCanonical;
    _byEpgId = byEpgId;
    _byId = byId;
    _hidden = hidden;
    _hiddenNames = null;
    _hiddenHits = {};
    _hiddenByEpgId = {
      for (final c in hidden.reversed) normalizeEpgId(c.epgId): c.sourceName,
    };
    _preparedFor = signature;
  }

  static List<String> _teamPhrases(SportsTeam t, [SportsLeague? league]) {
    final out = <String>{};
    for (final s in [t.shortName, t.name]) {
      final n = sportsNormalize(s);
      if (n.trim().length >= 4) out.add(n);

      if (greekTeamFor(n) case final greek?) out.addAll(greek.phrases);
    }

    if (league != null && league.cityNames) {
      final name = sportsNormalize(t.name);
      final nick = sportsNormalize(t.shortName);
      if (nick.trim().isNotEmpty && name != nick && name.endsWith(nick)) {
        final city = '${name.substring(0, name.length - nick.length)} ';
        if (city.trim().length >= 4) out.add(city);
      }
    }
    return out.toList();
  }

  static List<List<String>> _nameGroups(SportsGame g) {
    if (g.isEventOnly && g.league.kind == SportsKind.fight) {
      var title = (g.event?.title ?? '').replaceAll(RegExp(r'#\d+'), '').trim();

      if (g.league.isDarts) {
        title = title
            .replaceAll(RegExp(r'\bday\s*\d+\b', caseSensitive: false), '')
            .replaceAll(RegExp(r'\b\d+\b'), '')
            .trim();
      }
      final normalized = sportsNormalize(title);

      final sides = _fightTitleSides(normalized);
      if (sides != null) return sides;
      final names = <String>{if (title.isNotEmpty) normalized};
      final lower = title.toLowerCase();
      final shows = g.league.id == 'wrestling.wwe'
          ? ['raw', 'smackdown', 'nxt']
          : g.league.id == 'wrestling.aew'
              ? ['dynamite', 'collision']
              : <String>[];
      for (final show in shows) {
        if (RegExp('\\b$show\\b').hasMatch(lower)) {
          names.add(sportsNormalize('${g.league.shortName} $show'));
          names.add(sportsNormalize(show));
        }
      }
      return names.isEmpty ? const [] : [names.toList()];
    }
    switch (g.league.kind) {
      case SportsKind.team:
        return [_teamPhrases(g.home, g.league), _teamPhrases(g.away, g.league)];
      case SportsKind.fight:
      case SportsKind.tennis:
        return [_fighterPhrases(g.home), _fighterPhrases(g.away)];
      case SportsKind.golf:
      case SportsKind.racing:
        final title = sportsNormalize(g.event?.title ?? g.home.name);
        final out = <String>{if (title.trim().length >= 6) title};

        final words = title.trim().split(' ');
        final gp = title.indexOf(' grand prix ');
        if (gp > 0) {
          final before = title.substring(0, gp).trim().split(' ').last;
          out.add(' $before grand prix ');
        } else if (g.league.kind == SportsKind.golf && words.length > 2) {
          out.add(' ${words.sublist(words.length - 2).join(' ')} ');
        }
        return [out.toList()];
    }
  }

  static const _nameSuffixes = {'jr', 'sr', 'ii', 'iii', 'iv'};

  static const _fighterAliases = {
    ' saul alvarez ': ' canelo ',
    ' santos saul alvarez ': ' canelo ',
  };

  static List<String> _fighterPhrases(SportsTeam t) {
    final full = sportsNormalize(t.name);
    final words =
        full.trim().split(' ').where((w) => !_nameSuffixes.contains(w));
    final last = words.isEmpty ? null : words.last;
    return {
      if (full.trim().length >= 4) full,
      if (last != null && last.length >= 4) ' $last ',
      for (final e in _fighterAliases.entries)
        if (full.contains(e.key)) e.value,

      if (full.contains(' canelo ')) ' canelo ',
    }.toList();
  }

  static List<List<String>>? _fightTitleSides(String normalized) {
    final parts = normalized.split(RegExp(r' (?:vs|v|x) '));
    if (parts.length != 2) return null;
    List<String> side(String text, {required bool left}) {
      final words = text
          .trim()
          .split(' ')
          .where((w) => w.isNotEmpty && !_nameSuffixes.contains(w))
          .toList();
      if (words.isEmpty) return const [];

      final near = (left ? words.reversed : words)
          .where((w) => !_fightFiller.contains(w))
          .take(2);
      final whole = ' ${words.join(' ')} ';
      return {
        for (final w in near)
          if (w.length >= 4) ' $w ',
        if (whole.trim().length >= 4) whole,
        for (final e in _fighterAliases.entries)
          if (whole.contains(e.key)) e.value,
        if (whole.contains(' canelo ')) ' canelo ',
      }.toList();
    }

    final a = side(parts[0], left: true);
    final b = side(parts[1], left: false);
    if (a.isEmpty || b.isEmpty) return null;
    return [a, b];
  }

  static const _fightFiller = {
    'main',
    'card',
    'event',
    'fight',
    'night',
    'boxing',
    'title',
    'ufc',
    'bkfc',
    'bare',
    'knuckle',
    'ppv',
    'live',
    'undisputed',
    'championship',
    'world',
    'prelims',
  };

  static final _fightChannelCue = RegExp(
      r' (?:ppv|boxing|box|fight|fights|fight night|dazn|vs|v|ufc|bkfc|bare knuckle|mma|pbc|main event|undercard|ring) ');

  static const _coverBefore = Duration(hours: 3);

  static (DateTime, DateTime) _guideWindow(SportsGame g) {
    if (g.end != null) {
      final now = DateTime.now().toUtc();
      final from = now.isAfter(g.start) &&
              now.isBefore(g.end!.add(const Duration(days: 1)))
          ? now.subtract(const Duration(hours: 2))
          : g.start;
      return (from, from.add(const Duration(hours: 24)));
    }

    final after = g.league.isDarts
        ? const Duration(hours: 12)
        : switch (g.league.kind) {
            SportsKind.fight => const Duration(hours: 5),
            SportsKind.tennis => const Duration(hours: 4),
            _ => const Duration(minutes: 30),
          };
    return (g.start.subtract(const Duration(minutes: 60)), g.start.add(after));
  }

  Set<int> _channelsNaming(List<String> phrases) {
    final hits = <int>{};
    for (final phrase in phrases) {
      final words = phrase.trim().split(' ').where((w) => w.length >= 3);
      if (words.isEmpty) continue;

      List<int>? best;
      for (final w in words) {
        final list = _tokenIndex[w];
        if (list == null) {
          best = null;
          break;
        }
        if (best == null || list.length < best.length) best = list;
      }
      if (best == null) continue;
      for (final i in best) {
        if (_names[i].contains(phrase)) hits.add(i);
      }
    }
    return hits;
  }

  static ({int? month, int day})? _dateInName(String norm) {

    final ordinal = RegExp(
            r' (\d{1,2})(?:st|nd|rd|th) (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* ')
        .firstMatch(norm);
    if (ordinal != null) {
      return (
        month: _months[ordinal.group(2)]!,
        day: int.parse(ordinal.group(1)!)
      );
    }
    final m1 = RegExp(
            r' (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* (\d{1,2})(?:st|nd|rd|th)? ')
        .firstMatch(norm);
    if (m1 != null) {
      return (month: _months[m1.group(1)]!, day: int.parse(m1.group(2)!));
    }
    final m2 = RegExp(
            r' (\d{1,2})(?:st|nd|rd|th)? (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* ')
        .firstMatch(norm);
    if (m2 != null) {
      return (month: _months[m2.group(2)]!, day: int.parse(m2.group(1)!));
    }

    final m3 = RegExp(r' 20\d\d (\d{1,2}) (\d{1,2}) ').firstMatch(norm);
    if (m3 != null) {
      final month = int.parse(m3.group(1)!);
      final day = int.parse(m3.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return (month: month, day: day);
      }
    }

    final m4 = RegExp(
            r' (?:mon|tue|wed|thu|fri|sat|sun)[a-z]* (\d{1,2})(?:st|nd|rd|th) ')
        .firstMatch(norm);
    if (m4 != null) {
      final day = int.parse(m4.group(1)!);
      if (day >= 1 && day <= 31) return (month: null, day: day);
    }
    return null;
  }

  static bool _dateFits(({int? month, int day}) d, DateTime startUtc) {

    for (final offset in const [-1, 0, 1]) {
      final day = startUtc.add(Duration(days: offset));
      if ((d.month == null || day.month == d.month) && day.day == d.day) {
        return true;
      }
    }
    return false;
  }

  int _regionBias(int index, [SportsLeague? league]) {
    final tokens = _names[index].trim().split(' ');
    final home = league?.homeTags ?? const <String>[];
    final own = _languageTags[L10n.code];
    var bias = 0;
    for (final t in tokens) {
      if (home.contains(t) || t == own) return 20;
    }
    for (final t in tokens) {
      if (_englishTags.contains(t)) bias = math.max(bias, 10);
      if (_foreignTags.contains(t)) return -30;
    }
    return bias;
  }

  static (String, Set<String>)? _lastTerms;

  static FutureOr<Set<String>> _fewestTerms(
      Set<String> raw, _Breather breather) {
    final byLength = raw.toList()
      ..sort((a, b) {
        final c = a.length.compareTo(b.length);
        return c != 0 ? c : a.compareTo(b);
      });
    final key = byLength.join('');
    final last = _lastTerms;
    if (last != null && last.$1 == key) return last.$2;
    final terms = <String>{};
    Set<String> done() {
      _lastTerms = (key, terms);
      return terms;
    }

    Future<Set<String>> rest(int from) async {
      for (var i = from; i < byLength.length; i++) {
        if (i % 32 == 31 && breather.due) await breather.pause();
        final t = byLength[i];
        if (!terms.any(t.contains)) terms.add(t);
      }
      return done();
    }

    for (var i = 0; i < byLength.length; i++) {
      if (i % 32 == 31 && breather.due) return rest(i);
      final t = byLength[i];
      if (!terms.any(t.contains)) terms.add(t);
    }
    return done();
  }

  static int _firstAtOrAfter(List<DateTime> sorted, DateTime t) {
    var lo = 0, hi = sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid].isBefore(t)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  Map<String, (Future<List<EpgProgram>>, DateTime)> _guideCache = {};

  Future<List<EpgProgram>> _guideHits(
      DateTime from, DateTime to, Set<String> terms) {

    const hour = Duration.millisecondsPerHour;
    from = DateTime.fromMillisecondsSinceEpoch(
        from.millisecondsSinceEpoch ~/ hour * hour,
        isUtc: true);
    to = DateTime.fromMillisecondsSinceEpoch(
        (to.millisecondsSinceEpoch + hour - 1) ~/ hour * hour,
        isUtc: true);

    final key = '${_epg.lastUpdated?.millisecondsSinceEpoch}|'
        '${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}|'
        '${(terms.toList()..sort()).join('\u0001')}';
    final now = DateTime.now();
    _guideCache.removeWhere(
        (_, v) => now.difference(v.$2) > const Duration(minutes: 15));
    final hit = _guideCache[key];
    if (hit != null) return hit.$1;
    if (_guideCache.length >= 128) _guideCache.remove(_guideCache.keys.first);
    final future = _epg.findProgrammesByTitle(from, to, terms.toList());
    _guideCache[key] = (future, now);
    return future;
  }

  Future<Map<String, List<ChannelMatch>>> matchDay(
      List<SportsGame> games, SportsChannelPicks picks,
      {int limit = 8}) async {

    final snapshot = SportsChannelMatcher(_epg)
      .._channels = _channels
      .._names = _names
      .._tokenIndex = _tokenIndex
      .._byCanonical = _byCanonical
      .._byEpgId = _byEpgId
      .._byId = _byId
      .._abbrEvents = _abbrEvents
      .._hidden = _hidden
      .._hiddenNames = _hiddenNames
      .._hiddenByEpgId = _hiddenByEpgId
      .._hiddenHits = _hiddenHits
      .._guideCache = _guideCache;
    final result =
        await snapshot._matchDay(List.of(games), picks, limit: limit);

    if (identical(_hidden, snapshot._hidden) && _hiddenNames == null) {
      _hiddenNames = snapshot._hiddenNames;
    }
    if (identical(_channels, snapshot._channels)) {
      for (final g in games) {
        final key = SportsChannelPicks.eventKey(g);
        final reason = snapshot._noMatch[key];
        if (reason == null) {
          _noMatch.remove(key);
        } else {
          _noMatch[key] = reason;
        }
      }
    }
    return result;
  }

  Future<Map<String, List<ChannelMatch>>> _matchDay(
      List<SportsGame> games, SportsChannelPicks picks,
      {int limit = 8}) async {
    final out = <String, List<ChannelMatch>>{};
    if (games.isEmpty) return out;

    final breather = _Breather();
    final countries = picks.countryPreferences;
    final preferredPlaylist = picks.preferredPlaylist;

    Iterable<int> playlistFirst(Iterable<int> hits) {
      if (preferredPlaylist == null) return hits;
      final list = hits.toList();
      return [
        ...list.where((i) => _channels[i].playlistId == preferredPlaylist),
        ...list.where((i) => _channels[i].playlistId != preferredPlaylist),
      ];
    }

    final now = DateTime.now().toUtc();

    final ordered = [...games]..sort((a, b) => a.start.compareTo(b.start));

    bool current(SportsGame g) =>
        _guideWindow(g).$2.isAfter(now) || g.state == GameState.live;
    final anchor = ordered.where(current).firstOrNull ?? ordered.last;
    final lower = _guideWindow(anchor).$1;
    final upper = lower.add(const Duration(hours: 36));
    final scanGames = games.where((g) {
      final (from, to) = _guideWindow(g);
      return from.isBefore(upper) && to.isAfter(lower);
    }).toList();
    final raw = <String>{};
    for (final g in scanGames) {
      if (breather.due) await breather.pause();
      final groups = _nameGroups(g);
      if (groups.isNotEmpty) {
        for (final p in groups.first) {
          if (p.trim().isNotEmpty) raw.add(p.trim());
        }
      }
      for (final p in g.league.seriesPhrases) {
        if (p.trim().isNotEmpty) raw.add(p.trim());
      }

      raw.addAll(_codePairTerms(g));

      for (final t in [g.home, g.away]) {
        final greek = greekTeamFor(sportsNormalize(t.name)) ??
            greekTeamFor(sportsNormalize(t.shortName));
        if (greek != null) raw.addAll(greek.stems);
      }
    }
    final fewest = _fewestTerms(raw, breather);
    final terms = fewest is Set<String> ? fewest : await fewest;

    final earliest = lower.subtract(_coverBefore - const Duration(hours: 1));
    var latest = _guideWindow(anchor).$2;
    for (final g in scanGames) {
      final (_, to) = _guideWindow(g);
      if (to.isAfter(latest)) latest = to;
    }
    if (latest.isAfter(upper)) latest = upper;
    final List<EpgProgram> programmes =
        _byEpgId.isEmpty ? const [] : await _guideHits(earliest, latest, terms);

    final groupsByGame = <SportsGame, List<List<String>>>{};
    final gamesByLeague = <String, List<SportsGame>>{};
    for (final g in games) {
      if (breather.due) await breather.pause();
      groupsByGame[g] = _nameGroups(g);
      (gamesByLeague[g.league.id] ??= []).add(g);
    }
    bool namesOtherGame(SportsGame g, String title) =>
        gamesByLeague[g.league.id]!.any((o) =>
            o != g &&
            groupsByGame[o]!.every((group) => group.any(title.contains)));

    final byStart = List<int>.generate(programmes.length, (i) => i)
      ..sort((a, b) {
        final c = programmes[a].start.compareTo(programmes[b].start);
        return c != 0 ? c : a.compareTo(b);
      });
    final starts = [for (final i in byStart) programmes[i].start];
    final titles = List<String?>.filled(programmes.length, null);

    for (final g in games) {
      if (breather.due) await breather.pause();

      String? hiddenInGuide;
      final found = <String, ChannelMatch>{};
      void add(int index, MatchReason reason, int score,
          [String? detail, bool gameEvidence = false]) {
        final c = _channels[index];
        final existing = found[c.id];
        if (existing == null || existing.score < score) {
          found[c.id] = ChannelMatch(c, reason, score,
              detail: detail,
              gameEvidence: gameEvidence || (existing?.gameEvidence ?? false));
        } else if (gameEvidence && !existing.gameEvidence) {
          found[c.id] = ChannelMatch(c, existing.reason, existing.score,
              detail: existing.detail, gameEvidence: true);
        }
      }

      final picked = picks.channelIdFor(g);
      if (picked != null) {
        final i = _byId[picked];
        if (i != null) add(i, MatchReason.pick, 1000);
      }

      final groups = groupsByGame[g]!;
      Set<int>? named;
      for (final group in groups) {
        final hits = _channelsNaming(group);
        named = named == null ? hits : named.intersection(hits);
        if (named.isEmpty) break;
      }
      for (final i in named ?? const <int>{}) {
        final d = _dateInName(_names[i]);
        if (d != null && !_dateFits(d, g.start)) continue;
        add(i, MatchReason.name,
            (d != null ? 120 : 100) + _regionBias(i, g.league), null, true);
      }

      if (g.league.kind == SportsKind.fight && groups.length == 2) {
        for (final group in groups) {
          final distinctive = [
            for (final p in group)
              if (p.trim().length >= 5) p,
          ];
          if (distinctive.isEmpty) continue;
          for (final i in _channelsNaming(distinctive)) {
            if (!_fightChannelCue.hasMatch(_names[i])) continue;
            final d = _dateInName(_names[i]);
            if (d != null && !_dateFits(d, g.start)) continue;
            add(i, MatchReason.name, 75 + _regionBias(i, g.league), null, true);
          }
        }
      }

      if (g.league.kind == SportsKind.team) {
        final league = sportsNormalize(g.league.shortName).trim();
        if (league.length >= 2) {
          for (final t in [g.home, g.away]) {
            final full = sportsNormalize(t.name).trim();
            if (full.split(' ').length < 2) continue;
            for (final i in _channelsNaming([full])) {
              if (!_names[i].trim().split(' ').contains(league)) continue;

              final date = _dateInName(_names[i]);
              if (date != null && !_dateFits(date, g.start)) continue;
              final bias = _regionBias(i, g.league);
              if (bias < 0) continue;
              add(i, MatchReason.teamChannel, 65 + bias, t.shortName);
            }
          }
        }
      }

      if (g.league.kind == SportsKind.team &&
          _abbrEvents.isNotEmpty &&
          g.home.abbreviation.isNotEmpty &&
          g.away.abbreviation.isNotEmpty) {
        final home = _canonicalAbbr(g.home.abbreviation.toUpperCase());
        final away = _canonicalAbbr(g.away.abbreviation.toUpperCase());
        int clock(DateTime t) => (t.hour % 12) * 60 + t.minute;
        final eastern = g.start.add(_easternOffset(g.start));
        final local = clock(g.start.toLocal());
        final sport = g.league.espnPath.split('/').first;
        for (var n = 0; n < _abbrEvents.length; n++) {
          if (n % 256 == 255 && breather.due) await breather.pause();
          final e = _abbrEvents[n];
          if (e.sports.isNotEmpty && !e.sports.contains(sport)) continue;
          final fits = e.at
              ? e.first == away && e.second == home
              : (e.first == away && e.second == home) ||
                  (e.first == home && e.second == away);
          if (!fits) continue;
          final zoneShift = switch (e.zone) {
            'c' => 1,
            'm' => 2,
            'p' => 3,
            _ => 0,
          };
          final written = clock(eastern.subtract(Duration(hours: zoneShift)));
          bool near(int a) {
            final d = (a - e.minutes).abs() % 720;
            return math.min(d, 720 - d) <= 10;
          }

          if (!near(written) && !near(local)) continue;
          final date = _dateInName(_names[e.index]);
          if (date != null && !_dateFits(date, g.start)) continue;
          add(e.index, MatchReason.name, 95 + _regionBias(e.index, g.league),
              null, true);
        }
      }

      final (from, to) = _guideWindow(g);
      final awayCode = g.away.abbreviation.trim().toLowerCase();
      final homeCode = g.home.abbreviation.trim().toLowerCase();
      final codes = g.league.kind == SportsKind.team &&
              awayCode.length >= 2 &&
              homeCode.length >= 2 &&
              awayCode != homeCode
          ? (' $awayCode ', ' $homeCode ')
          : null;
      final series = [
        for (final p in g.league.seriesPhrases) sportsNormalize(p)
      ];

      final cover = g.start.subtract(_coverBefore);
      final window = <int>[
        for (var k =
                _firstAtOrAfter(starts, from.isBefore(cover) ? from : cover);
            k < byStart.length && starts[k].isBefore(to);
            k++)
          byStart[k],
      ]..sort();
      for (var n = 0; n < window.length; n++) {
        if (n % 64 == 63 && breather.due) await breather.pause();
        final p = programmes[window[n]];
        final start = p.start.toUtc();

        final covers = g.end == null &&
            start.isBefore(from) &&
            !start.isBefore(g.start.subtract(_coverBefore)) &&
            p.stop.toUtc().isAfter(g.start.add(const Duration(minutes: 15)));
        if ((start.isBefore(from) && !covers) || !start.isBefore(to)) {
          continue;
        }
        final title = titles[window[n]] ??= sportsNormalize(p.title);
        final byName = groups.every((group) => group.any(title.contains));

        final byCode = !byName &&
            codes != null &&
            title.contains(codes.$1) &&
            title.contains(codes.$2);
        if (!byName && !byCode && !series.any(title.contains)) continue;

        if (covers && !byName && !byCode) continue;
        if (!byName &&
            g.league.kind == SportsKind.team &&
            namesOtherGame(g, title)) {
          continue;
        }
        final diff = g.end != null || covers
            ? 0
            : start.difference(g.start).inMinutes;
        if ((byName || byCode) && !_byEpgId.containsKey(p.channelId)) {
          hiddenInGuide ??= _hiddenByEpgId[p.channelId];
        }
        for (final i in _byEpgId[p.channelId] ?? const <int>[]) {
          add(
              i,
              MatchReason.guide,
              (byName ? 80 : (byCode ? 75 : 70)) -
                  math.min(diff.abs(), 60) ~/ 6 +
                  _regionBias(i, g.league),
              p.title,
              true);
        }
      }

      if (series.isNotEmpty && g.league.kind != SportsKind.team) {
        var taken = 0;
        for (final i in playlistFirst(_channelsNaming(series))) {
          if (taken >= 3) break;
          if (_regionBias(i, g.league) < 0) continue;
          add(i, MatchReason.name, 60 + _regionBias(i, g.league));
          taken++;
        }
      }

      for (final network in g.broadcasts) {
        final upper = network.toUpperCase().trim();
        if (_streamingOnly.contains(upper)) continue;
        final key = canonicalChannelKey(network);
        var hits = _byCanonical[key] ?? const <int>[];
        final usNames = _usNetworkNames[upper];
        if (hits.isEmpty && usNames != null) {
          final identities = usNames.map(canonicalChannelKey).toSet();
          hits = (_channelsNaming(usNames).where((i) {
            final n = _names[i];
            if (!n.contains(' us ') ||
                n.contains(' plus ') ||
                n.contains(' alternate ')) {
              return false;
            }

            final name = _channels[i]
                .name
                .replaceAll(RegExp(r'\s*\(D\)\s*', caseSensitive: false), ' ');
            return identities.contains(canonicalChannelKey(name));
          }).toList()
                ..sort((a, b) => _names[a].length.compareTo(_names[b].length)))
              .toList();
        } else if (hits.isEmpty) {
          final call = _callSign.firstMatch(upper)?.group(1);
          final phrases = _networkAliases[upper] ??
              (call != null ? [call.toLowerCase()] : const <String>[]);
          if (phrases.isNotEmpty) {
            hits = (_channelsNaming(phrases).toList()
                  ..sort(
                      (a, b) => _names[a].length.compareTo(_names[b].length)))
                .toList();
          }
        }
        if (picks.preferQuality) {
          hits = preferSportsSources([
            for (final index in hits)
              ChannelMatch(_channels[index], MatchReason.network, 0)
          ]).map((m) => _byId[m.channel.id]!).toList();
        }
        var taken = 0;
        for (final i in playlistFirst(hits)) {
          if (taken >= 3) break;

          final bias = _regionBias(i, g.league);
          if (bias < 0) continue;
          add(i, MatchReason.network, 50 + bias, network);
          taken++;
        }
      }

      final list = found.values.toList()
        ..sort((x, y) {
          final s = y.score.compareTo(x.score);
          return s != 0
              ? s
              : x.channel.sourceName.length
                  .compareTo(y.channel.sourceName.length);
        });
      final key = SportsChannelPicks.eventKey(g);
      out[key] = distinctCopiesFirst(
          picks.orderMatches(list, countries: countries), limit);
      if (list.isNotEmpty) {
        _noMatch.remove(key);
        continue;
      }
      var hiddenChannel = hiddenInGuide;
      if (hiddenChannel == null && _hidden.isNotEmpty && groups.isNotEmpty) {
        final known = _hiddenHits[key];
        if (known != null) {
          hiddenChannel = known.isEmpty ? null : known;
        } else {
          final hits = _hiddenHits;
          final names = await _hiddenNormalized();
          final hidden = _hidden;
          for (var i = 0; i < names.length && i < hidden.length; i++) {
            if (i % 5000 == 4999) await Future<void>.delayed(Duration.zero);
            if (groups.every((group) => group.any(names[i].contains))) {
              hiddenChannel = hidden[i].sourceName;
              break;
            }
          }
          hits[key] = hiddenChannel ?? '';
        }
      }
      if (hiddenChannel != null) {
        _noMatch[key] = NoMatch(NoMatchCause.hiddenChannel, hiddenChannel);
        continue;
      }

      final coverage = g.start.isAfter(DateTime.now())
          ? await _epg.guideCoverageAt(g.start)
          : null;
      _noMatch[key] = NoMatch(coverage != null && coverage < 0.5
          ? NoMatchCause.guideNotReaching
          : NoMatchCause.notFound);
    }
    _dropStationsShowingOtherGames(games, out);
    return out;
  }

  void _dropStationsShowingOtherGames(
      List<SportsGame> games, Map<String, List<ChannelMatch>> out) {
    String station(Channel c) {
      final key = channelCopyKey(c.sourceName);
      return key.isEmpty ? c.id : key;
    }

    final confirmed = <SportsGame, Set<String>>{};
    for (final g in games) {
      final list = out[SportsChannelPicks.eventKey(g)];
      if (list == null) continue;
      final stations = {
        for (final m in list)
          if (isConfirmedMatch(m)) station(m.channel)
      };
      if (stations.isNotEmpty) confirmed[g] = stations;
    }
    if (confirmed.isEmpty) return;
    for (final g in games) {
      final key = SportsChannelPicks.eventKey(g);
      final list = out[key];
      if (list == null || list.isEmpty) continue;
      final taken = <String>{
        for (final e in confirmed.entries)
          if (e.key != g && gamesOverlap(e.key, g)) ...e.value
      };
      if (taken.isEmpty) continue;
      final own = confirmed[g] ?? const <String>{};
      final kept = [
        for (final m in list)
          if (m.reason == MatchReason.pick ||
              isConfirmedMatch(m) ||
              own.contains(station(m.channel)) ||
              !taken.contains(station(m.channel)))
            m
      ];
      if (kept.length == list.length) continue;
      out[key] = kept;
      if (kept.isEmpty) _noMatch[key] = const NoMatch(NoMatchCause.notFound);
    }
  }

  List<Channel> search(String query, {int limit = 200}) {
    final words = sportsNormalize(query)
        .trim()
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    final out = <Channel>[];
    for (var i = 0; i < _names.length && out.length < limit; i++) {
      final n = _names[i];
      if (words.every((w) => n.contains(w))) out.add(_channels[i]);
    }
    return out;
  }
}

bool isConfirmedMatch(ChannelMatch m) =>
    m.gameEvidence ||
    m.reason == MatchReason.guide ||
    m.reason == MatchReason.pick;

bool gamesOverlap(SportsGame a, SportsGame b) {
  DateTime end(SportsGame g) => g.end ?? g.start.add(const Duration(hours: 3));
  return a.start.isBefore(end(b)) && b.start.isBefore(end(a));
}

int _sportsQuality(Channel c) {
  if (Real4kChannels.contains(c.id)) return 5;
  final name = c.sourceName.toUpperCase();
  if (RegExp(r'\b(4K|UHD|2160P?)\b').hasMatch(name)) return 4;
  if (RegExp(r'\b(FHD|1080P?)\b').hasMatch(name)) return 3;
  if (RegExp(r'\bHD\b').hasMatch(name)) return 2;
  if (RegExp(r'\bSD\b').hasMatch(name)) return 0;
  return 1;
}

List<ChannelMatch> preferSportsSources(List<ChannelMatch> matches) {
  final groups = <String, List<ChannelMatch>>{};
  for (final m in matches) {
    final key = channelCopyKey(m.channel.sourceName);
    (groups[key.isEmpty ? m.channel.id : key] ??= []).add(m);
  }
  for (final group in groups.values) {
    group.sort((a, b) {
      if (a.reason == MatchReason.pick || b.reason == MatchReason.pick) {
        return b.score.compareTo(a.score);
      }
      final quality =
          _sportsQuality(b.channel).compareTo(_sportsQuality(a.channel));
      return quality != 0 ? quality : b.score.compareTo(a.score);
    });
  }
  final ordered = [for (final group in groups.values) ...group];
  final previousOrder = {for (final (i, m) in ordered.indexed) m: i};
  int priority(ChannelMatch m) =>
      m.reason == MatchReason.pick && m.score >= 1000
          ? 3
          : _sportsQuality(m.channel) >= 4 && isConfirmedMatch(m)
              ? 2
              : m.reason == MatchReason.pick
                  ? 1
                  : 0;
  ordered.sort((a, b) {
    final rank = priority(b).compareTo(priority(a));
    if (rank != 0) return rank;
    if (priority(a) == 3 || priority(a) == 1) {
      final pick = b.score.compareTo(a.score);
      if (pick != 0) return pick;
    } else if (priority(a) == 2) {
      final quality =
          _sportsQuality(b.channel).compareTo(_sportsQuality(a.channel));
      if (quality != 0) return quality;
      final evidence = b.score.compareTo(a.score);
      if (evidence != 0) return evidence;
    }
    return previousOrder[a]!.compareTo(previousOrder[b]!);
  });

  final slots = [
    for (final (i, m) in ordered.indexed)
      if (priority(m) == 0 && isConfirmedMatch(m)) i
  ];
  final byQuality = [...slots]..sort((x, y) {
      final quality = _sportsQuality(ordered[y].channel)
          .compareTo(_sportsQuality(ordered[x].channel));
      return quality != 0 ? quality : x.compareTo(y);
    });
  final moved = [for (final i in byQuality) ordered[i]];
  for (final (n, i) in slots.indexed) {
    ordered[i] = moved[n];
  }
  return ordered;
}

class _Breather {
  _Breather();

  static const slice = Duration(milliseconds: 8);
  final _watch = Stopwatch()..start();

  bool get due => _watch.elapsed >= slice;

  Future<void> pause() async {
    await Future<void>.delayed(Duration.zero);
    _watch.reset();
  }
}
