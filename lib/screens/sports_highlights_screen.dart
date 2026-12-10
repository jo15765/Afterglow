// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../models/sports.dart';
import '../services/game_highlights.dart';
import '../services/sports_follows.dart';
import '../services/sports_service.dart';
import '../utils/refined_finish.dart';
import '../utils/time_format.dart';
import '../utils/tv_theme.dart';
import '../widgets/game_highlights_sheet.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/roll_down_menu.dart';
import '../widgets/settings_scaffold.dart';
import '../widgets/sports_widgets.dart';
import 'sports_my_teams_screen.dart' show SportsGameAction;

/// The Highlights page's day choice: the days it lists finished games of,
/// [back] days before today the newest one, [length] days in all (0 = the
/// team's whole season).
class HighlightDays {
  const HighlightDays._(this.id, this.back, this.length);

  final String id;
  final int back;
  final int length;

  static const today = HighlightDays._('today', 0, 1);
  static const yesterday = HighlightDays._('yesterday', 1, 1);
  static const last3 = HighlightDays._('last3', 0, 3);
  static const last7 = HighlightDays._('last7', 0, 7);

  /// A team's games only: its season schedule is one request, every day of
  /// a whole league for a month would be thirty.
  static const last30 = HighlightDays._('last30', 0, 30);
  static const season = HighlightDays._('season', 0, 0);

  /// One day, [back] days ago (2 and more: Today and Yesterday have theirs).
  static HighlightDays day(int back) => back == 0
      ? today
      : back == 1
          ? yesterday
          : HighlightDays._('day$back', back, 1);

  /// The days a whole league is read for (one scoreboard call per day).
  static const maxLeagueDays = 7;

  bool get teamOnly => length == 0 || length > maxLeagueDays;

  /// The local calendar days, newest first ([season]: none).
  List<DateTime> days(DateTime now) => [
        for (var i = 0; i < length; i++)
          DateTime(now.year, now.month, now.day - back - i),
      ];

  /// Whether [start] (a game's start) falls on one of the days.
  bool includes(DateTime start, DateTime now) {
    if (length == 0) return true;
    final local = start.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final newest = DateTime(now.year, now.month, now.day - back);
    final oldest = DateTime(now.year, now.month, now.day - back - length + 1);
    return !day.isAfter(newest) && !day.isBefore(oldest);
  }

  String get label => switch (id) {
        'today' => tr('Today'),
        'yesterday' => tr('Yesterday'),
        'last3' => tr('Last 3 days'),
        'last7' => tr('Last 7 days'),
        'last30' => tr('Last 30 days'),
        'season' => tr('This season'),
        _ => DateFormat('EEE d MMM').format(days(DateTime.now()).first),
      };

  @override
  bool operator ==(Object other) => other is HighlightDays && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Finished games of [league] on [days], newest first, the ones that can
/// have highlights ([GameHighlights.offered]); [teamId]'s only when given.
/// A team's come from its season schedule (one request, any length); a
/// whole league's from each day's scoreboard. Null when nothing could be
/// read.
Future<List<SportsGame>?> findHighlightGames(
  SportsLeague league,
  HighlightDays days, {
  String? teamId,
  SportsService? service,
  DateTime? now,
}) async {
  final sports = service ?? SportsService.instance;
  final at = now ?? DateTime.now();
  bool wanted(SportsGame g) =>
      GameHighlights.offered(g) &&
      days.includes(g.start, at) &&
      (teamId == null || g.home.id == teamId || g.away.id == teamId);
  List<SportsGame> newestFirst(Iterable<SportsGame> games) {
    final seen = <String>{};
    return [
      for (final g in games)
        if (wanted(g) && seen.add(g.id)) g
    ]..sort((a, b) => b.start.compareTo(a.start));
  }

  if (teamId != null && league.hasTeamSchedules) {
    final schedule = await sports.teamSchedule(league, teamId);
    if (schedule != null) return newestFirst(schedule.games);
    if (days.teamOnly) return null;
  }
  if (days.teamOnly) return null;
  final lists = await Future.wait([
    for (final d in days.days(at)) sports.gamesForDay([league], d),
  ]);
  final games = newestFirst([for (final l in lists) ...l]);
  // Every day came back empty while ESPN refused: say so, not "no games".
  if (games.isEmpty && sports.lastError != null) return null;
  return games;
}

/// Sports Trak > Highlights (owner, 2026-12-05: "Rather than having to hold
/// on a past game and select highlights ... go in highlights. Select a
/// league and see the highlights, filter by times, day or teams or team and
/// time/date"): a league's finished games of the picked days, all teams or
/// one. OK on a game = its videos ([showGameHighlights]); hold OK = the
/// game's Sports Trak menu.
///
/// D-pad: league chips, then Day / Team, then the games. Up/Down are
/// dispatched explicitly (NOTES.md §10), Left/Right stay in a row.
/// Not in App Store builds ([GameHighlights.leagueOffered]).
class SportsHighlightsScreen extends StatefulWidget {
  const SportsHighlightsScreen({
    super.key,
    required this.leagues,
    this.initialLeague,
    required this.follows,
    this.hideScores = false,
    this.onMenu,
    this.service,
  });

  /// The viewer's Sports Trak leagues; the ones without highlights are
  /// left out (none = every league that has them).
  final List<SportsLeague> leagues;
  final SportsLeague? initialLeague;
  final SportsFollows follows;
  final bool hideScores;
  final SportsGameAction? onMenu;

  /// Tests: the scores without the network.
  final SportsService? service;

  /// The leagues the page offers: [leagues]' with highlights, else every
  /// one that has them.
  static List<SportsLeague> leaguesFrom(List<SportsLeague> leagues) {
    final mine = [
      for (final l in leagues)
        if (GameHighlights.leagueOffered(l)) l
    ];
    if (mine.isNotEmpty) return mine;
    return [
      for (final l in kSportsLeagues)
        if (GameHighlights.leagueOffered(l)) l
    ];
  }

  @override
  State<SportsHighlightsScreen> createState() => _SportsHighlightsScreenState();
}

class _SportsHighlightsScreenState extends State<SportsHighlightsScreen> {
  static const double _rowHeight = 68;

  late final List<SportsLeague> _leagues =
      SportsHighlightsScreen.leaguesFrom(widget.leagues);
  late SportsLeague _league = _leagues.firstWhere(
      (l) => l.id == widget.initialLeague?.id,
      orElse: () => _leagues.first);
  HighlightDays _days = HighlightDays.last3;
  SportsTeam? _team;

  List<SportsGame>? _games;
  bool _loading = true;
  int _loadToken = 0;

  /// The league's teams for the Team menu (its table, else the games').
  List<SportsTeam>? _teams;
  int _teamsToken = 0;

  /// Videos found per game (`league|id`); looked up for the game the
  /// remote rests on, not the whole list (an MLB game is two requests).
  final Map<String, int> _counts = {};
  final Set<String> _countLoading = {};
  Timer? _countTimer;

  int _zone = 0;
  int _row = 0;

  /// The remote moved before the first list came: it stays where it is.
  bool _moved = false;
  final Map<String, FocusNode> _chipNodes = {};
  final List<FocusNode> _rowNodes = [];
  final ScrollController _scroll = ScrollController();

  bool get _teamsFilter => _league.kind == SportsKind.team;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadTeams());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusZone(0);
    });
  }

  @override
  void dispose() {
    _countTimer?.cancel();
    for (final n in _chipNodes.values) {
      n.dispose();
    }
    for (final n in _rowNodes) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  FocusNode _chipNode(String id) =>
      _chipNodes[id] ??= FocusNode(debugLabel: 'highlights-chip-$id');

  FocusNode _rowNode(int i) {
    while (_rowNodes.length <= i) {
      _rowNodes
          .add(FocusNode(debugLabel: 'highlights-row-${_rowNodes.length}'));
    }
    return _rowNodes[i];
  }

  static String _key(SportsGame g) => '${g.league.id}|${g.id}';

  // ----------------------------------------------------------------- data

  Future<void> _load() async {
    final token = ++_loadToken;
    setState(() {
      _loading = true;
      _games = null;
    });
    final games = await findHighlightGames(_league, _days,
        teamId: _team?.id, service: widget.service);
    if (!mounted || token != _loadToken) return;
    final first = !_moved && _zone == 0;
    setState(() {
      _games = games;
      _loading = false;
      _row = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    debugPrint('SportsHighlights: ${_league.id} ${_days.id}'
        '${_team == null ? '' : ' team ${_team!.id}'}: '
        '${games == null ? 'not loaded' : '${games.length} games'}');
    // Opened on the page: the remote goes to the games once they're here.
    if (first && (games?.isNotEmpty ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_moved) _focusZone(2);
      });
    }
  }

  Future<void> _loadTeams() async {
    final token = ++_teamsToken;
    final league = _league;
    if (league.kind != SportsKind.team) return;
    final sports = widget.service ?? SportsService.instance;
    final table = await sports.standings(league);
    if (!mounted || token != _teamsToken) return;
    final seen = <String>{};
    final teams = [
      for (final g in table?.groups ?? const <SportsStandingGroup>[])
        for (final r in g.rows)
          if (seen.add(r.team.id)) r.team
    ];
    setState(() => _teams = teams.isEmpty ? null : teams);
  }

  /// The Team menu's teams: the table's, else the ones in the list.
  List<SportsTeam> get _teamChoices {
    final teams = _teams ??
        () {
          final seen = <String>{};
          return [
            for (final g in _games ?? const <SportsGame>[])
              for (final t in [g.home, g.away])
                if (t.id.isNotEmpty && seen.add(t.id)) t
          ];
        }();
    final sorted = [...teams]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // My Teams first, then A to Z.
    final mine = [
      for (final t in sorted)
        if (widget.follows.isFollowed(_league.id, t.id)) t
    ];
    return [
      ...mine,
      for (final t in sorted)
        if (!mine.contains(t)) t
    ];
  }

  void _countSoon(SportsGame g) {
    _countTimer?.cancel();
    final key = _key(g);
    if (_counts.containsKey(key) || _countLoading.contains(key)) return;
    // A remote running down the list asks only where it stops.
    _countTimer = Timer(const Duration(milliseconds: 350), () async {
      _countLoading.add(key);
      final list = await GameHighlights.instance.forGame(g);
      _countLoading.remove(key);
      if (!mounted) return;
      setState(() => _counts[key] = list.length);
    });
  }

  // ---------------------------------------------------------------- focus

  void _focusZone(int zone) {
    final rows = _games?.length ?? 0;
    if (zone == 2 && rows == 0) zone = 1;
    if (zone == 0) {
      _chipNode('league:${_league.id}').requestFocus();
    } else if (zone == 1) {
      _chipNode('days').requestFocus();
    } else {
      _focusRow(_row);
    }
    _zone = zone;
  }

  void _focusRow(int i) {
    final rows = _games?.length ?? 0;
    if (rows == 0) return;
    _row = i.clamp(0, rows - 1);
    _keepRowVisible(_row);
    // The row may only be built after the jump.
    final node = _rowNode(_row);
    if (node.context?.mounted ?? false) {
      node.requestFocus();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rowNode(_row).requestFocus();
      });
    }
  }

  /// Offset maths with jumpTo, never animateTo on a list (§10).
  void _keepRowVisible(int i) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final top = i * _rowHeight;
    final bottom = top + _rowHeight;
    if (top < pos.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > pos.pixels + pos.viewportDimension) {
      _scroll.jumpTo(
          (bottom - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent));
    }
  }

  void _moveVertical(int delta) {
    _moved = true;
    if (_zone == 2) {
      final next = _row + delta;
      if (next < 0) {
        _focusZone(1);
      } else if (next < (_games?.length ?? 0)) {
        _focusRow(next);
      }
      return;
    }
    final target = _zone + delta;
    if (target >= 0 && target <= 2) _focusZone(target);
  }

  // -------------------------------------------------------------- actions

  void _setLeague(SportsLeague league) {
    if (league.id == _league.id) return;
    setState(() {
      _league = league;
      _team = null;
      _teams = null;
      if (_days.teamOnly) _days = HighlightDays.last3;
    });
    unawaited(_load());
    unawaited(_loadTeams());
  }

  Future<void> _openDaysMenu() async {
    _moved = true;
    final node = _chipNode('days');
    final choices = [
      HighlightDays.last3,
      HighlightDays.last7,
      if (_team != null && _league.hasTeamSchedules) ...[
        HighlightDays.last30,
        HighlightDays.season,
      ],
      for (var back = 0; back < 14; back++) HighlightDays.day(back),
    ];
    final picked = await showRollDownMenu<HighlightDays>(
      context,
      anchor: rollDownAnchorOf(node.context),
      centered: false,
      width: 260,
      title: tr('Day'),
      items: [
        for (final d in choices)
          RollDownMenuItem(
            value: d,
            icon: d.length == 1 ? Icons.event : Icons.date_range,
            label: d.label,
            selected: d == _days,
          ),
      ],
    );
    if (!mounted) return;
    if (picked != null && picked != _days) {
      setState(() => _days = picked);
      unawaited(_load());
    }
    node.requestFocus();
  }

  Future<void> _openTeamMenu() async {
    _moved = true;
    final node = _chipNode('team');
    const all = '';
    final teams = _teamChoices;
    final picked = await showRollDownMenu<String>(
      context,
      anchor: rollDownAnchorOf(node.context),
      centered: false,
      width: 300,
      title: tr('Team'),
      items: [
        RollDownMenuItem(
          value: all,
          icon: Icons.groups,
          label: tr('All teams'),
          selected: _team == null,
        ),
        for (final t in teams)
          RollDownMenuItem(
            value: t.id,
            icon: widget.follows.isFollowed(_league.id, t.id)
                ? Icons.star
                : Icons.shield_outlined,
            label: t.name,
            selected: t.id == _team?.id,
          ),
      ],
    );
    if (!mounted) return;
    if (picked != null && picked != (_team?.id ?? all)) {
      setState(() {
        _team = picked == all ? null : teams.firstWhere((t) => t.id == picked);
        // A month or the season needs the team's schedule.
        if (_team == null && _days.teamOnly) _days = HighlightDays.last7;
      });
      unawaited(_load());
    }
    node.requestFocus();
  }

  Future<void> _openGame(int i) async {
    final games = _games;
    if (games == null || i >= games.length) return;
    await showGameHighlights(context, games[i]);
    if (!mounted) return;
    // Back from the player or the list: the same game.
    _focusRow(i);
  }

  Future<void> _gameMenu(int i) async {
    final games = _games;
    final menu = widget.onMenu;
    if (games == null || i >= games.length || menu == null) return;
    await menu(games[i], const []);
    if (mounted) _focusRow(i);
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return SportsScreenFrame(
        child: withTvThemeIfNeeded(
      context,
      (context) => Stack(
        children: [
          const Positioned.fill(child: SettingsGradientBackground()),
          Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _moveVertical(-1),
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _moveVertical(1),
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildLeagueBar(),
                      const SizedBox(height: 8),
                      _buildFilterBar(),
                      const SizedBox(height: 8),
                      Expanded(child: _buildList()),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ));
  }

  Widget _buildLeagueBar() {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SportsBackButton(),
          Text(tr('Highlights'),
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(width: 16),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final l in _leagues)
                  SportsChip(
                    focusNode: _chipNode('league:${l.id}'),
                    label: l.name,
                    logoUrl: l.logoUrl,
                    selected: l.id == _league.id,
                    onFocus: () => _zone = 0,
                    onTap: () => _setLeague(l),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    final count = _games?.length;
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          // A phone's narrow screen scrolls the chips sideways.
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SportsChip(
                      focusNode: _chipNode('days'),
                      label: _days.label,
                      icon: Icons.calendar_month,
                      dropdown: true,
                      selected: false,
                      compact: true,
                      onFocus: () => _zone = 1,
                      onTap: _openDaysMenu,
                    ),
                    if (_teamsFilter)
                      SportsChip(
                        focusNode: _chipNode('team'),
                        label: _team?.name ?? tr('All teams'),
                        logoUrl: _team?.logoUrl,
                        icon: _team == null ? Icons.groups : null,
                        dropdown: true,
                        selected: _team != null,
                        compact: true,
                        onFocus: () => _zone = 1,
                        onTap: _openTeamMenu,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (count != null && count > 0)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                  count == 1
                      ? tr('1 game')
                      : tr('{n} games', {'n': count.toString()}),
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _buildList() {
    final games = _games;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (games == null || games.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(games == null ? Icons.cloud_off : Icons.smart_display_outlined,
                size: 44, color: Colors.white38),
            const SizedBox(height: 10),
            Text(
                games == null
                    ? tr(
                        'Some scores could not be loaded. Check the connection.')
                    : tr('No finished games on these days.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 16)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          // Left / Right stay on the game (no jump into the chips).
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () {},
              const SingleActivator(LogicalKeyboardKey.arrowRight): () {},
            },
            child: ListView.builder(
              controller: _scroll,
              itemExtent: _rowHeight,
              padding: EdgeInsets.zero,
              itemCount: games.length,
              itemBuilder: (context, i) {
                final g = games[i];
                return HoldToActivate(
                  key: ValueKey(_key(g)),
                  onTap: () => _openGame(i),
                  onHold: () => _gameMenu(i),
                  child: _HighlightGameRow(
                    focusNode: _rowNode(i),
                    game: g,
                    hideScores: widget.hideScores,
                    videos: _counts[_key(g)],
                    looking: _countLoading.contains(_key(g)),
                    onFocus: () {
                      _zone = 2;
                      _row = i;
                      _countSoon(g);
                    },
                    onTap: () => _openGame(i),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
              widget.onMenu == null
                  ? tr('OK: the videos')
                  : tr('OK: the videos · Hold OK: the game menu'),
              style: const TextStyle(color: Colors.white38, fontSize: 12)),
        ),
      ],
    );
  }
}

/// A finished game: when, both teams, the final score (unless Sports
/// Trak hides scores), and how many videos once looked up.
class _HighlightGameRow extends StatefulWidget {
  const _HighlightGameRow({
    required this.focusNode,
    required this.game,
    required this.hideScores,
    required this.videos,
    required this.looking,
    required this.onFocus,
    required this.onTap,
  });

  final FocusNode focusNode;
  final SportsGame game;
  final bool hideScores;
  final int? videos;
  final bool looking;
  final VoidCallback onFocus;
  final VoidCallback onTap;

  @override
  State<_HighlightGameRow> createState() => _HighlightGameRowState();
}

class _HighlightGameRowState extends State<_HighlightGameRow> {
  late bool _focused = widget.focusNode.hasFocus;

  @override
  void didUpdateWidget(_HighlightGameRow old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      _focused = widget.focusNode.hasFocus;
    }
  }

  static String _when(DateTime utc) {
    final local = utc.toLocal();
    final now = DateTime.now();
    final day = DateTime(local.year, local.month, local.day);
    final diff = DateTime(now.year, now.month, now.day).difference(day).inDays;
    final time = TimeFormat.hm.format(local);
    if (diff == 0) return tr('Today {time}', {'time': time});
    if (diff == 1) return '${tr('Yesterday')} · $time';
    return '${DateFormat.MMMEd().format(local)} · $time';
  }

  Widget _team(SportsTeam t, {required bool end, double logo = 34}) {
    final mark = SportsLogo(
        url: t.logoUrl, size: logo, fallback: t.abbreviation, color: t.color);
    final name = Flexible(
      child: Text(t.shortName.isEmpty ? t.name : t.shortName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: end ? TextAlign.right : TextAlign.left,
          style: const TextStyle(
              fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
    );
    return Expanded(
      child: Row(
        mainAxisAlignment:
            end ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: end
            ? [name, const SizedBox(width: 8), mark]
            : [mark, const SizedBox(width: 8), name],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final g = widget.game;
    final first = g.first;
    final second = g.second;
    final score = widget.hideScores || g.isEventOnly
        ? null
        : '${first.score ?? '-'} - ${second.score ?? '-'}';
    final videos = widget.videos;
    final status = widget.hideScores ? '' : trSports(g.statusText);

    Widget videoTag() {
      if (widget.looking) {
        return const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2));
      }
      if (videos == null) return const SizedBox.shrink();
      final color = videos > 0 ? scheme.primary : Colors.white38;
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.smart_display_outlined, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
              videos == 0
                  ? tr('No videos yet')
                  : videos == 1
                      ? tr('1 video')
                      : tr('{n} videos', {'n': videos.toString()}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: color)),
        ),
      ]);
    }

    List<Widget> matchup({required double logo, required double scoreWidth}) =>
        g.isEventOnly
            ? [
                Expanded(
                  child: Text(g.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                )
              ]
            : [
                _team(first, end: true, logo: logo),
                SizedBox(
                  width: scoreWidth,
                  // One line, smaller when a long score doesn't fit.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(score ?? tr(g.joiner),
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: score == null ? 14 : 18,
                            fontWeight: FontWeight.w800,
                            color:
                                score == null ? Colors.white54 : Colors.white)),
                  ),
                ),
                _team(second, end: false, logo: logo),
              ];

    const whenStyle = TextStyle(
        fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white70);
    final when = [_when(g.start), if (status.isNotEmpty) status].join(' · ');
    return InkWell(
      focusNode: widget.focusNode,
      borderRadius: BorderRadius.circular(12),
      onTap: widget.onTap,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) widget.onFocus();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: _focused ? null : Colors.white.withValues(alpha: 0.06),
          gradient: _focused ? sportsFocusSheen(scheme) : null,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: _focused ? scheme.primary : Colors.transparent,
              width: _focused ? 2.5 : 1),
          boxShadow: GlassBlur.shadows(_focused
              ? [
                  BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.3),
                      blurRadius: 10)
                ]
              : const []),
        ),
        child: LayoutBuilder(builder: (context, box) {
          // A phone: when (and the videos) above the matchup.
          if (box.maxWidth < 560) {
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(when,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: whenStyle),
                  ),
                  videoTag(),
                ]),
                const SizedBox(height: 4),
                Row(children: matchup(logo: 24, scoreWidth: 64)),
              ],
            );
          }
          return Row(
            children: [
              SizedBox(
                width: 150,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_when(g.start),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: whenStyle),
                    if (status.isNotEmpty)
                      Text(status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white38)),
                  ],
                ),
              ),
              ...matchup(logo: 34, scoreWidth: 84),
              SizedBox(
                width: 120,
                child:
                    Align(alignment: Alignment.centerRight, child: videoTag()),
              ),
            ],
          );
        }),
      ),
    );
  }
}
