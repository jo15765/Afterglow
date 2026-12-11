// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/game_highlight.dart';
import '../models/sports.dart';
import '../utils/app_store.dart';
import '../utils/title_search.dart';
import 'sports_service.dart';

class GameHighlights {
  GameHighlights._();
  static final instance = GameHighlights._();

  @visibleForTesting
  http.Client client = http.Client();
  @visibleForTesting
  Future<SportsGameSummary?> Function(SportsGame game)? summaryOf;

  static const nhlAccount = '6415718365001';
  static const _nhlPlayer = 'D3UCGynRWU_default';

  static const _timeout = Duration(seconds: 10);

  final Map<String, (List<GameHighlight>, DateTime)> _cache = {};
  final Map<String, Future<List<GameHighlight>>> _inFlight = {};
  String? _nhlKey;

  static bool offered(SportsGame game) =>
      game.state == GameState.post && leagueOffered(game.league);

  static bool leagueOffered(SportsLeague league) =>
      !kAppStoreBinary &&
      league.sportsDbId == null &&
      !league.isCfl &&
      league.kind != SportsKind.tennis &&
      league.sport != 'cricket';

  Future<List<GameHighlight>> forGame(SportsGame game) {
    if (!offered(game)) return Future.value(const []);
    final key = '${game.league.id}|${game.id}';
    final cached = _cache[key];
    if (cached != null &&
        DateTime.now().difference(cached.$2) < const Duration(minutes: 10)) {
      return Future.value(cached.$1);
    }
    return _inFlight[key] ??= _load(game).then((loaded) {
      final (list, complete) = loaded;

      if (complete) _cache[key] = (list, DateTime.now());
      return list;
    }).whenComplete(() {

      _inFlight.remove(key);
    });
  }

  Future<(List<GameHighlight>, bool)> _load(SportsGame game) async {
    var complete = true;
    Future<List<GameHighlight>> official() async {
      try {
        return switch (game.league.id) {
          'nhl' => await _nhl(game),
          'mlb' => await _mlb(game),
          _ => const <GameHighlight>[],
        };
      } catch (e) {
        complete = false;
        debugPrint('GameHighlights: ${game.league.id} ${game.id}: '
            '${e.runtimeType}');
        return const <GameHighlight>[];
      }
    }

    Future<List<GameHighlight>> espn() async {
      try {
        final summary =
            await (summaryOf ?? SportsService.instance.gameSummary)(game);
        if (summary == null) complete = false;
        return summary?.videos ?? const <GameHighlight>[];
      } catch (_) {
        complete = false;
        return const <GameHighlight>[];
      }
    }

    final results = await Future.wait([official(), espn()]);
    final list = mergeHighlights(results[0], results[1]);
    debugPrint('GameHighlights: ${game.league.id} ${game.id}: '
        '${results[0].length} official, ${results[1].length} ESPN'
        '${complete ? '' : ' (a source failed: not kept)'}');
    return (list, complete);
  }

  Future<List<GameHighlight>> _nhl(SportsGame game) async {
    for (final date in highlightDates(game.start)) {
      final res = await client
          .get(Uri.parse('https://api-web.nhle.com/v1/score/$date'))
          .timeout(_timeout);
      if (res.statusCode != 200) continue;
      final list = nhlHighlights(res.body, game, french: L10n.code == 'fr');
      if (list != null) return list;
    }
    return const [];
  }

  Future<List<GameHighlight>> _mlb(SportsGame game) async {
    for (final date in highlightDates(game.start)) {
      final res = await client
          .get(Uri.parse(
              'https://statsapi.mlb.com/api/v1/schedule?sportId=1&date=$date'))
          .timeout(_timeout);
      if (res.statusCode != 200) continue;
      final pk = mlbGamePk(res.body, game);
      if (pk == null) continue;
      final content = await client
          .get(Uri.parse('https://statsapi.mlb.com/api/v1/game/$pk/content'))
          .timeout(_timeout);
      if (content.statusCode != 200) return const [];
      return mlbHighlights(content.body);
    }
    return const [];
  }

  Future<String?> resolve(GameHighlight h) async {
    if (h.url != null) return h.url;
    final id = h.brightcoveId;
    if (id == null) return null;
    for (final fresh in const [false, true]) {
      final key = await _nhlPolicyKey(fresh: fresh);
      if (key == null) return null;
      final res = await client.get(
          Uri.parse('https://edge.api.brightcove.com/playback/v1/accounts/'
              '$nhlAccount/videos/$id'),
          headers: {'Accept': 'application/json;pk=$key'}).timeout(_timeout);
      if ((res.statusCode == 401 || res.statusCode == 403) && !fresh) {

        continue;
      }
      if (res.statusCode != 200) {
        debugPrint('GameHighlights: NHL video $id: HTTP ${res.statusCode}');
        return null;
      }
      return brightcoveSource(res.body);
    }
    return null;
  }

  Future<String?> _nhlPolicyKey({bool fresh = false}) async {
    if (!fresh && _nhlKey != null) return _nhlKey;

    return _nhlKeyLoading ??= () async {
      final res = await client
          .get(Uri.parse('https://players.brightcove.net/$nhlAccount/'
              '$_nhlPlayer/index.min.js'))
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      return _nhlKey = brightcovePolicyKey(res.body);
    }()
        .whenComplete(() {
      _nhlKeyLoading = null;
    });
  }

  Future<String?>? _nhlKeyLoading;

  @visibleForTesting
  void debugReset() {
    _cache.clear();
    _inFlight.clear();
    _nhlKey = null;
    _nhlKeyLoading = null;
    summaryOf = null;
  }
}

@visibleForTesting
List<String> highlightDates(DateTime start) {
  String day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final utc = start.toUtc();
  final east = day(utc.subtract(const Duration(hours: 5)));
  final utcDay = day(utc);
  return [east, if (utcDay != east) utcDay];
}

@visibleForTesting
List<GameHighlight> mergeHighlights(
    List<GameHighlight> official, List<GameHighlight> espn) {
  final seen = <String>{};
  bool fresh(GameHighlight h) => seen.add(h.url ?? h.brightcoveId ?? h.id);
  return [
    for (final kind in HighlightKind.values) ...[
      for (final h in official)
        if (h.kind == kind && fresh(h)) h,
      for (final h in espn)
        if (h.kind == kind && fresh(h)) h,
    ],
  ];
}

String _fold(String s) =>
    TitleSearch.fold(s).replaceAll(RegExp(r'[^a-z0-9]'), '');

const _nhlAbbrevs = {
  'LA': 'LAK',
  'NJ': 'NJD',
  'SJ': 'SJS',
  'TB': 'TBL',
  'UTAH': 'UTA',
  'UTH': 'UTA',
};

bool _sameNhlTeam(SportsTeam t, Object? nhl) {
  if (nhl is! Map) return false;
  final abbrev = nhl['abbrev']?.toString().toUpperCase();
  final espn = t.abbreviation.toUpperCase();
  if (abbrev != null && abbrev == (_nhlAbbrevs[espn] ?? espn)) return true;
  final name = nhl['name'];
  final n = _fold((name is Map ? name['default'] : name)?.toString() ?? '');
  return n.isNotEmpty && (_fold(t.shortName) == n || _fold(t.name).endsWith(n));
}

String? _brightcoveIdOf(Object? path) {
  if (path is num) return path.toInt().toString();
  final m = RegExp(r'(\d{9,})$').firstMatch(path?.toString() ?? '');
  return m?.group(1);
}

@visibleForTesting
List<GameHighlight>? nhlHighlights(String body, SportsGame game,
    {bool french = false}) {
  final json = jsonDecode(body);
  if (json is! Map) return null;
  for (final g in (json['games'] as List?) ?? const []) {
    if (g is! Map) continue;
    final at = DateTime.tryParse(g['startTimeUTC']?.toString() ?? '');
    if (at != null &&
        at.difference(game.start).abs() > const Duration(hours: 6)) {
      continue;
    }
    final straight = _sameNhlTeam(game.home, g['homeTeam']) &&
        _sameNhlTeam(game.away, g['awayTeam']);
    if (!straight) continue;
    String? pick(String key) =>
        _brightcoveIdOf((french ? g['${key}Fr'] : null) ?? g[key]);
    final away = (g['awayTeam'] as Map)['abbrev']?.toString() ?? '';
    final home = (g['homeTeam'] as Map)['abbrev']?.toString() ?? '';
    final matchup = '$away @ $home';
    return [
      if (pick('condensedGame') case final id?)
        GameHighlight(
            id: 'nhl:$id',
            title: '${tr('Condensed game')} · $matchup',
            kind: HighlightKind.condensed,
            source: 'NHL',
            brightcoveId: id),
      if (pick('threeMinRecap') case final id?)
        GameHighlight(
            id: 'nhl:$id',
            title: '${tr('Recap')} · $matchup',
            kind: HighlightKind.recap,
            source: 'NHL',
            brightcoveId: id),
      for (final goal in (g['goals'] as List?) ?? const [])
        if (goal is Map)
          if (_brightcoveIdOf((french ? goal['highlightClipFr'] : null) ??
                  goal['highlightClip'])
              case final id?)
            GameHighlight(
                id: 'nhl:$id',
                title: _nhlGoalTitle(goal),
                kind: HighlightKind.play,
                source: 'NHL',
                brightcoveId: id),
    ];
  }
  return null;
}

String _nhlGoalTitle(Map goal) {
  final name = goal['name'];
  final scorer =
      (name is Map ? name['default'] : name)?.toString() ?? tr('Goal');
  final team = goal['teamAbbrev'];
  final period = goal['periodDescriptor'];
  final type = period is Map ? period['periodType']?.toString() : null;
  final number = goal['period'] ?? (period is Map ? period['number'] : null);
  final when = switch (type) {
    'OT' => 'OT',
    'SO' => 'SO',
    _ => number == null ? '' : 'P$number',
  };
  final time = goal['timeInPeriod']?.toString() ?? '';
  final score = goal['awayScore'] != null && goal['homeScore'] != null
      ? '${goal['awayScore']}-${goal['homeScore']}'
      : '';
  return [
    team == null ? scorer : '$scorer ($team)',
    [when, if (type != 'SO') time].where((s) => s.isNotEmpty).join(' '),
    score,
  ].where((s) => s.isNotEmpty).join(' · ');
}

@visibleForTesting
int? mlbGamePk(String body, SportsGame game) {
  final json = jsonDecode(body);
  if (json is! Map) return null;
  bool same(SportsTeam t, Object? side) {
    final team = side is Map ? side['team'] : null;
    final n = _fold(team is Map ? team['name']?.toString() ?? '' : '');
    final short = _fold(t.shortName);

    return n.isNotEmpty &&
        (_fold(t.name) == n || (short.isNotEmpty && n.endsWith(short)));
  }

  int? best;
  Duration? bestGap;
  for (final day in (json['dates'] as List?) ?? const []) {
    if (day is! Map) continue;
    for (final g in (day['games'] as List?) ?? const []) {
      if (g is! Map) continue;
      final teams = g['teams'];
      if (teams is! Map ||
          !same(game.home, teams['home']) ||
          !same(game.away, teams['away'])) {
        continue;
      }
      final at = DateTime.tryParse(g['gameDate']?.toString() ?? '');
      final gap = at == null
          ? const Duration(hours: 5)
          : at.difference(game.start).abs();
      if (gap > const Duration(hours: 6)) continue;
      if (bestGap == null || gap < bestGap) {
        bestGap = gap;
        best = (g['gamePk'] as num?)?.toInt();
      }
    }
  }
  return best;
}

@visibleForTesting
List<GameHighlight> mlbHighlights(String body) {
  final json = jsonDecode(body);
  if (json is! Map) return const [];
  final kinds = <String, HighlightKind>{};
  final media = json['media'];
  for (final e
      in (media is Map ? media['epgAlternate'] as List? : null) ?? const []) {
    if (e is! Map) continue;
    final title = e['title']?.toString().toLowerCase() ?? '';
    final kind = title.contains('extended')
        ? HighlightKind.condensed
        : title.contains('recap')
            ? HighlightKind.recap
            : null;
    if (kind == null) continue;
    for (final item in (e['items'] as List?) ?? const []) {
      if (item is! Map) continue;
      final id = _mlbId(item);
      if (id != null) kinds[id] = kind;
    }
  }
  final highlights = json['highlights'];
  final inner = highlights is Map ? highlights['highlights'] : null;
  final items = inner is Map ? inner['items'] as List? : null;
  final out = <GameHighlight>[];
  for (final item in items ?? const []) {
    if (item is! Map) continue;
    final id = _mlbId(item);
    final url = _mlbPlayback(item);
    if (id == null || url == null) continue;
    final keywords = [
      for (final k in (item['keywordsAll'] as List?) ?? const [])
        if (k is Map) k['value']?.toString() ?? ''
    ];
    final kind = kinds[id] ??
        (keywords.contains('condensed-game')
            ? HighlightKind.condensed
            : HighlightKind.play);
    out.add(GameHighlight(
      id: 'mlb:$id',
      title: (item['headline'] ?? item['title'] ?? '').toString().trim(),
      kind: kind,
      source: 'MLB',
      url: url,
      duration: _clock(item['duration']?.toString()),
      thumbnail: _mlbImage(item['image']),
    ));
  }
  return out;
}

String? _mlbId(Map item) =>
    (item['mediaPlaybackId'] ?? item['id'] ?? item['guid'])?.toString();

String? _mlbPlayback(Map item) {
  final playbacks = [
    for (final p in (item['playbacks'] as List?) ?? const [])
      if (p is Map && (p['url']?.toString() ?? '').startsWith('http')) p
  ];
  for (final name in const ['hlsCloud', 'mp4Avc', 'highBit']) {
    for (final p in playbacks) {
      if (p['name'] == name) return p['url'].toString();
    }
  }
  return playbacks.isEmpty ? null : playbacks.first['url'].toString();
}

String? _mlbImage(Object? image) {
  final cuts = image is Map ? image['cuts'] : null;
  final list = cuts is List
      ? cuts
      : cuts is Map
          ? cuts.values.toList()
          : const [];
  Map? best;
  for (final c in list) {
    if (c is! Map || c['src'] == null) continue;
    final w = (c['width'] as num?)?.toInt() ?? 0;
    final bw = (best?['width'] as num?)?.toInt() ?? 0;
    if (best == null || (w - 640).abs() < (bw - 640).abs()) best = c;
  }
  return best?['src']?.toString();
}

Duration? _clock(String? text) {
  if (text == null || text.isEmpty) return null;
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.any((p) => p == null)) return null;
  var seconds = 0;
  for (final p in parts) {
    seconds = seconds * 60 + p!;
  }
  return seconds > 0 ? Duration(seconds: seconds) : null;
}

@visibleForTesting
String? brightcovePolicyKey(String script) =>
    RegExp(r'policyKey\s*:\s*"([^"]+)"').firstMatch(script)?.group(1);

@visibleForTesting
String? brightcoveSource(String body) {
  final json = jsonDecode(body);
  if (json is! Map) return null;
  final sources = [
    for (final s in (json['sources'] as List?) ?? const [])
      if (s is Map && (s['src']?.toString() ?? '').startsWith('https://')) s
  ];
  for (final s in sources) {
    if ((s['type']?.toString() ?? '').contains('mpegURL')) {
      return s['src'].toString();
    }
  }
  Map? best;
  for (final s in sources) {
    if ((s['container']?.toString() ?? '').toUpperCase() != 'MP4') continue;
    final h = (s['height'] as num?)?.toInt() ?? 0;
    final bh = (best?['height'] as num?)?.toInt() ?? 0;
    if (h <= 1080 && (best == null || h > bh)) best = s;
  }
  return best?['src']?.toString();
}
