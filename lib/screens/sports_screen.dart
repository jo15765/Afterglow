import '../widgets/glass_menu.dart';
import '../widgets/baked_backdrop.dart';
import '../widgets/gold_tag.dart';
import '../widgets/hidden_channel_tag.dart';
import '../utils/refined_finish.dart';
import '../widgets/sports_league_rail.dart';
import '../widgets/sports_mode_live_panel.dart';
import '../widgets/sports_mode_shell.dart';
import '../widgets/sports_mode_toggle.dart';
import '../services/app_exit.dart';
import '../services/viewer_profile_service.dart';
import 'archive_screen.dart';
import 'tv_home_screen.dart';
import 'search_screen.dart';
import 'home_screen.dart';
import 'multiview_screen.dart';
import 'desktop_multiview_screen.dart';
import 'recordings_screen.dart';
import 'settings/settings_menu_screen.dart';
import 'settings/profiles_screen.dart';
import '../services/game_reminders.dart';
import '../widgets/game_reminder_menu_tile.dart';
import '../widgets/game_score_alert_menu_tile.dart';
import '../widgets/game_reminder_timing_menu.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:media_kit_video/media_kit_video.dart'
    show NoVideoControls, Video, VideoController;
import 'package:provider/provider.dart';

import '../utils/constants.dart';
import '../models/channel.dart';
import '../models/sports.dart';
import '../services/app_preferences.dart';
import '../services/desktop_mini_player.dart';
import '../services/epg_service.dart';
import '../services/playback_service.dart';
import '../services/guide_key.dart';
import '../services/profile_gate.dart';
import '../services/playlist_manager.dart';
import '../services/recording_service.dart';
import '../services/sports_channel_matcher.dart';
import '../services/sports_channel_library.dart';
import '../services/sports_follows.dart';
import '../services/sports_ranks.dart';
import '../services/sports_service.dart';
import '../services/storage_service.dart';
import '../services/apple_tv_render_size.dart';
import '../services/external_player.dart';
import '../utils/time_format.dart';
import '../utils/route_observer.dart';
import '../utils/tv_theme.dart';
import '../widgets/video_tap_layer.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/roll_down_menu.dart';
import '../widgets/live_resume_hint.dart';
import '../widgets/player_controls.dart';
import '../widgets/rec_cue.dart';
import '../widgets/sports_matchup_stats.dart';
import '../widgets/settings_scaffold.dart';
import '../widgets/sports_trak_name.dart';
import '../widgets/sports_widgets.dart';
import '../widgets/tv_menu_tile.dart';
import '../widgets/tv_text_field_gate.dart';
import 'desktop_player_screen.dart';
import 'player_screen.dart';
import 'sports_channels_screen.dart';
import 'sports_live_list_screen.dart';
import 'sports_my_teams_screen.dart';
import 'sports_league_manager_screen.dart';
import 'sports_standings_screen.dart';
import 'sports_highlights_screen.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import '../widgets/desktop_video_status.dart';
import '../widgets/plane_video.dart';
import '../services/game_highlights.dart';
import '../utils/app_store.dart';
import '../widgets/game_highlights_sheet.dart';

bool get _desktopSports => usesMediaKitTarget;

bool get _mouseHints => _desktopSports && !isAppleTv;

@visibleForTesting
List<SportsGame> sportsGamesByLeague(
    Iterable<SportsGame> games, List<SportsLeague> leagues,
    {bool soonestFirst = false}) {
  final order = {for (final (i, l) in leagues.indexed) l.id: i};
  final first = <String, DateTime>{};
  if (soonestFirst) {
    for (final g in games) {
      final at = first[g.league.id];
      if (at == null || g.start.isBefore(at)) first[g.league.id] = g.start;
    }
  }
  final list = games.indexed.toList()
    ..sort((a, b) {
      final la = a.$2.league.id, lb = b.$2.league.id;
      if (la != lb) {
        if (soonestFirst) {
          final t = first[la]!.compareTo(first[lb]!);
          if (t != 0) return t;
        }
        final c =
            (order[la] ?? order.length).compareTo(order[lb] ?? order.length);
        return c != 0 ? c : la.compareTo(lb);
      }
      return a.$1.compareTo(b.$1);
    });
  return [for (final e in list) e.$2];
}

class SportsScreen extends StatefulWidget {
  const SportsScreen(
      {super.key,
      this.home = false,
      this.service,
      this.initialGameKey,
      this.initialDay});
  final String? initialGameKey;
  final DateTime? initialDay;
  final bool home;

  final SportsService? service;

  @override
  State<SportsScreen> createState() => _SportsScreenState();
}

class _Section {
  _Section(this.id, this.label, this.games);
  final String id;
  final String label;
  final List<SportsGame> games;
}

class _SportsScreenState extends State<SportsScreen> with RouteAware {
  bool _channelsMode = false;
  final _modeShell = GlobalKey<SportsModeShellState>();
  final Map<int, String> _lastModeControls = {};
  bool _modeRailFocused = false;

  bool _railExpanded = false;
  int _railReturnZone = 1;

  List<String>? _mvPicks;

  final _livePanel = GlobalKey<SportsModeLivePanelState>();
  bool _liveOpen = false;

  bool _livePanelLayout = false;

  final _feedNode = FocusNode(debugLabel: 'sports-mode-feed');
  final _feedScroll = ScrollController();
  int _feedIndex = 0;
  bool _modeBrowsing = false;
  bool _feedVisible = false;
  bool _feedFocused = false;
  bool _feedSelectDown = false;
  bool _feedHoldFired = false;
  final Stopwatch _feedHeld = Stopwatch();
  static const double _feedRowHeight = 58;

  final _guideNode = FocusNode(debugLabel: 'sports-guide');
  final _guideScroll = ScrollController();
  final Map<String, GlobalKey> _guideRowKeys = {};
  String? _guideKey;
  bool _guideSelectDown = false;
  bool _guideHoldFired = false;
  bool _guideRepeatSeen = false;
  bool _guideTimerElapsed = false;
  Timer? _guideHoldTimer;
  Timer? _guideLeagueTimer;
  bool? _guideWas;
  bool _guideIsCompact = false;
  bool _exitPromptOpen = false;
  SportsService get _service => widget.service ?? SportsService.instance;
  bool get _modeActive => context.read<AppPreferences>().sportsMode;

  late final StorageService _storage;
  late final SportsChannelMatcher _matcher;
  late SportsChannelPicks _picks;
  late SportsFollows _follows;

  late List<SportsLeague> _leagues;
  bool _hideEmptyLeagues = false;
  Set<String> _emptyLeagues = {};
  Set<String>? _movingVisibleLeagues;

  List<SportsLeague> get _navigationLeagues {
    final moving = _movingVisibleLeagues;
    if (moving != null) {
      return _leagues.where((league) => moving.contains(league.id)).toList();
    }
    if (!_hideEmptyLeagues) {
      return _leagues;
    }
    return _leagues
        .where((league) => !_emptyLeagues.contains(league.id))
        .toList();
  }

  void _updateLeagueNavigation(VoidCallback update) {
    final focused = _chipNodes.entries
        .where(
            (entry) => entry.key.startsWith('league:') && entry.value.hasFocus)
        .firstOrNull;
    final before = _navigationLeagues.map((league) => league.id).join('|');
    final wasRail = _modeRailFocused;
    setState(update);
    if (focused == null ||
        before == _navigationLeagues.map((league) => league.id).join('|')) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_navigationLeagues
          .any((league) => 'league:${league.id}' == focused.key)) {
        focused.value.requestFocus();
      } else if (_modeActive && wasRail) {
        _modeShell.currentState?.focusRail();
      } else {
        _focusModeNode('league:all');
      }
    });
  }

  String? _leagueFilter;
  int _dayOffset = 0;
  bool _notificationFocused = false;

  DateTime? _nextGame;
  bool _nextGameLooked = false;
  bool _hideScores = false;

  List<SportsGame> _games = const [];

  static const _upcomingDays = 3;
  List<(int, List<SportsGame>)> _upcoming = const [];
  String? _upcomingFor;

  bool get _showsUpcoming => _dayOffset == 0;

  String get _upcomingKey => '${_leagueFilter ?? ''}|$_dayOffset';

  List<SportsGame> get _allGames => _upcoming.isEmpty
      ? _games
      : [
          ..._games,
          for (final (_, games) in _upcoming) ...games,
        ];

  final _heroTick = ValueNotifier<int>(0);
  late final _guideRepaint = Listenable.merge([_guideNode, _heroTick]);
  late final _feedRepaint = Listenable.merge([_feedNode, _heroTick]);

  static Map<String, List<ChannelMatch>> _lastMatches = const {};
  Map<String, List<ChannelMatch>> _matches = _lastMatches;
  bool _loading = true;
  bool _matching = false;
  String? _error;
  int _loadToken = 0;

  SportsGame? _heroGame;
  Timer? _pollTimer;
  bool _covered = false;

  SportsGame? _previewGame;
  Channel? _previewChannel;

  SportsGame? _heroPick;

  SportsGame? _gameBeforeNetworks;
  Channel? _channelBeforeNetworks;

  void _openNetworks() {
    final live = _livePreview(context.read<PlaybackService>()) != null;
    _gameBeforeNetworks = live ? _previewGame : null;
    _channelBeforeNetworks = live ? _previewChannel : null;
    setState(() => _channelsMode = true);
  }

  void _closeNetworks() {
    final game = _gameBeforeNetworks;
    final channel = _channelBeforeNetworks;
    _gameBeforeNetworks = null;
    _channelBeforeNetworks = null;
    setState(() => _channelsMode = false);
    if (_modeActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusModeNode('networks');
      });
    }
    final playing = _previewChannel;
    if (game != null && channel != null) {
      if (playing?.id == channel.id) {
        if (_previewGame == null) setState(() => _previewGame = game);
      } else {
        unawaited(_setPreview(game, channel));
      }
    } else if (playing != null && _previewGame == null) {
      unawaited(_setPreview(null, null));
    }
  }

  Future<void> _previewChain = Future.value();
  Completer<void>? _previewOpened;
  bool _fullScreenPending = false;
  int _previewSeq = 0;
  int? _previewFeedFocusSeq;

  late final VoidCallback _showResumeHint;

  static const _firstRowZone = 3;
  int _zone = _firstRowZone;
  final Map<String, FocusNode> _chipNodes = {};
  final Map<String, FocusNode> _cardNodes = {};
  final Map<String, String> _lastCardInRow = {};
  final Map<String, GlobalKey> _rowKeys = {};

  final Map<String, ScrollController> _rowScrolls = {};
  bool _initialFocusDone = false;

  @override
  void initState() {
    super.initState();
    _showResumeHint = LiveResumeHint.hideWhileMounted();
    FocusManager.instance.addListener(_rememberModeControlFocus);
    FocusManager.instance.addListener(_followGuideLeague);

    if (widget.home) GuideKey.registerOpener(this, _openGuide);

    if (_desktopSports) {
      DesktopMiniPlayer.instance.channel.addListener(_onMiniPlayerChanged);
    }

    _service.retryIfRefused();
    _storage = context.read<StorageService>();
    _matcher = SportsChannelMatcher.shared(context.read<EpgService>());
    _picks = SportsChannelPicks.load(_storage);
    _follows = SportsFollows.load(_storage);
    _leagues = _savedLeagues();
    _hideEmptyLeagues = _storage.getSportsHideEmptyLeagues();

    _leagueFilter = favoriteSportsLeague(_storage)?.id;
    if (widget.initialGameKey case final target?) {
      final split = target.indexOf(':');
      final league =
          split <= 0 ? null : sportsLeagueById(target.substring(0, split));
      if (league != null) {
        if (!_leagues.any((l) => l.id == league.id)) {
          _leagues = [..._leagues, league];
        }
        _leagueFilter = league.id;
      }
      final day = widget.initialDay?.toLocal();
      final now = DateTime.now();
      if (day != null) {
        _dayOffset = DateTime.utc(day.year, day.month, day.day)
            .difference(DateTime.utc(now.year, now.month, now.day))
            .inDays;
      }
    }
    _hideScores = _storage.getSportsHideScores();
    _railExpanded = _storage.getSportsRailExpanded();
    if (_modeActive) _ensureInitialFocus();
    unawaited(_load());

    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_covered && mounted) unawaited(_load(silent: true));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    AppleTvRenderSize.markVideoRoute(ModalRoute.of(context));
    if (context.watch<AppPreferences>().hideLiveTv && _liveOpen) {
      _liveOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _modeShell.currentState?.focusRail();
        }
      });
    }
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) appRouteObserver.subscribe(this, route);
  }

  @override
  void didPushNext() => _covered = true;

  void _onMiniPlayerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didPopNext() {
    _covered = false;
    if (context.read<AppPreferences>().hideLiveTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _modeShell.currentState?.focusRail();
        }
      });
    }
    unawaited(_load(silent: true));
  }

  @override
  void dispose() {
    GuideKey.unregisterOpener(this);
    _previewSeq++;
    appRouteObserver.unsubscribe(this);
    FocusManager.instance.removeListener(_rememberModeControlFocus);
    FocusManager.instance.removeListener(_followGuideLeague);
    _guideLeagueTimer?.cancel();
    _guideHoldTimer?.cancel();
    if (_desktopSports) {
      DesktopMiniPlayer.instance.channel.removeListener(_onMiniPlayerChanged);
    }
    _showResumeHint();
    _pollTimer?.cancel();
    for (final n in _chipNodes.values) {
      n.dispose();
    }
    for (final n in _cardNodes.values) {
      n.dispose();
    }
    for (final c in _rowScrolls.values) {
      c.dispose();
    }
    _feedNode.dispose();
    _feedScroll.dispose();
    _guideNode.dispose();
    _guideScroll.dispose();
    _heroTick.dispose();
    super.dispose();
  }

  DateTime get _day {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day + _dayOffset);
  }

  List<SportsLeague> get _shownLeagues => _leagueFilter == null
      ? _leagues
      : _leagues.where((l) => l.id == _leagueFilter).toList();

  Future<void> _load({bool silent = false}) async {
    final token = ++_loadToken;
    final viewer = _storage.viewerGeneration;
    final day = _day;
    final hideEmpty = _storage.getSportsHideEmptyLeagues();
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final dayGames =
        await _service.gamesForDay(hideEmpty ? _leagues : _shownLeagues, day);
    if (!mounted ||
        token != _loadToken ||
        viewer != _storage.viewerGeneration) {
      return;
    }
    if (day != _day) return _load(silent: silent);
    final active = dayGames.map((game) => game.league.id).toSet();
    final empty = <String>{
      if (hideEmpty)
        for (final league in _leagues)
          if (!active.contains(league.id) &&
              _service.hasReliableSchedule(league, day))
            league.id,
    };
    final filter = empty.contains(_leagueFilter) ? null : _leagueFilter;
    final games = hideEmpty && filter != null
        ? dayGames.where((game) => game.league.id == filter).toList()
        : dayGames;
    final filtered = sportsLeagueById(filter ?? '');
    DateTime? next;
    if (games.isEmpty && filtered != null) {
      next = await _service.nextGameStart(filtered, day);
      if (!mounted ||
          token != _loadToken ||
          viewer != _storage.viewerGeneration) {
        return;
      }
    }
    final error = games.isEmpty ? _service.lastError : null;
    final gamesSig = _gamesSig(games);

    final unchanged = silent &&
        !_loading &&
        gamesSig == _shownGamesSig &&
        hideEmpty == _hideEmptyLeagues &&
        setEquals(empty, _emptyLeagues) &&
        filter == _leagueFilter &&
        next == _nextGame &&
        error == _error;
    if (!unchanged) {
      _updateLeagueNavigation(() {
        _hideEmptyLeagues = hideEmpty;
        _emptyLeagues = empty;
        _leagueFilter = filter;
        _nextGame = next;
        _nextGameLooked = games.isEmpty && filtered != null;
        _games = games;
        _shownGamesSig = gamesSig;
        if (!_showsUpcoming || _upcomingFor != _upcomingKey) {
          _upcoming = const [];
          _upcomingFor = null;
        }
        _loading = false;
        _error = error;
        final heroKey = _heroGame == null ? null : _gameKey(_heroGame!);
        _heroGame =
            _allGames.where((g) => _gameKey(g) == heroKey).firstOrNull ??
                _defaultHero(games);
      });
    }
    _ensureInitialFocus();
    if (!_notificationFocused && widget.initialGameKey != null) {
      final game = games
          .where((g) => '${g.league.id}:${g.id}' == widget.initialGameKey)
          .firstOrNull;
      if (game != null) {
        _notificationFocused = true;
        _focusGame(game);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final sections = _sections;
          final r = sections.indexWhere((s) => s.games
              .any((g) => g.id == game.id && g.league.id == game.league.id));
          if (r < 0) return;
          _lastCardInRow[sections[r].id] = _gameKey(game);
          _focusZone(_firstRowZone + r, sections);
        });
      }
    }

    unawaited(SportsRanks.ensure(games.map((g) => g.league)).then((changed) {
      if (changed && mounted) setState(() {});
    }));
    await _rematch(token: token, quiet: silent);
    await _loadUpcoming(token);
  }

  String? _shownGamesSig;
  String? _shownUpcomingSig;
  DateTime? _daysMatchedAt;

  static String _gamesSig(List<SportsGame> games) => [
        for (final g in games)
          '${_gameKey(g)}|${g.state.name}|${g.statusText}|'
              '${g.start.millisecondsSinceEpoch}|${g.first.score}|'
              '${g.second.score}|${g.first.record}|${g.second.record}|'
              '${g.odds?.line}|'
              '${g.event?.leaders.map((e) => '${e.position}${e.name}${e.value}').join(',')}',
      ].join(';');

  Future<void> _loadUpcoming(int token) async {
    if (!_showsUpcoming) return;
    final viewer = _storage.viewerGeneration;
    final key = _upcomingKey;
    final leagues = _shownLeagues;
    final today = _day;
    final days = await Future.wait([
      for (var i = 1; i <= _upcomingDays; i++)
        _service.gamesForDay(
            leagues, DateTime(today.year, today.month, today.day + i)),
    ]);
    if (!mounted ||
        token != _loadToken ||
        viewer != _storage.viewerGeneration ||
        !_showsUpcoming ||
        key != _upcomingKey) {
      return;
    }

    final seen = {for (final g in _games) _gameKey(g)};
    final upcoming = [
      for (final (i, games) in days.indexed)
        (
          i + 1,
          [
            for (final g in games)
              if (seen.add(_gameKey(g))) g
          ]
        ),
    ];
    final sig = _gamesSig([for (final (_, games) in upcoming) ...games]);
    if (_upcomingFor == key && sig == _shownUpcomingSig) return;
    setState(() {
      _upcoming = upcoming;
      _upcomingFor = key;
      _shownUpcomingSig = sig;
      final heroKey = _heroGame == null ? null : _gameKey(_heroGame!);
      _heroGame = _allGames.where((g) => _gameKey(g) == heroKey).firstOrNull ??
          _heroGame ??
          _defaultHero(_allGames);

      _matching = true;
      _daysMatchedAt = null;
    });
    await _rematch(token: token, quiet: true);
  }

  Future<void> _rematch({int? token, bool quiet = false}) async {
    final myToken = token ?? _loadToken;
    if (!quiet) setState(() => _matching = true);
    final playlist = context.read<PlaylistManager>();
    await playlist.ensureLiveChannelsLoaded();
    if (!mounted) return;
    final live = playlist.sportsChannels();
    await _matcher.prepare(live, hidden: playlist.sportsHiddenChannels());
    _picks = SportsChannelPicks.load(_storage);
    final games = _games;

    final daysDue = !quiet ||
        _daysMatchedAt == null ||
        DateTime.now().difference(_daysMatchedAt!) > const Duration(minutes: 5);
    final upcoming = daysDue ? _upcoming : const <(int, List<SportsGame>)>[];
    final matches = await _matcher.matchDay(games, _picks);

    for (final (_, day) in upcoming) {
      if (!mounted || myToken != _loadToken) return;
      if (day.isNotEmpty) matches.addAll(await _matcher.matchDay(day, _picks));
    }
    if (!mounted || myToken != _loadToken) return;
    SportsChannelLists(context.read<StorageService>()).mergeAddedSources(
        [...games, for (final (_, day) in upcoming) ...day],
        matches,
        live,
        _picks);
    if (daysDue) {
      _daysMatchedAt = DateTime.now();
    } else {
      for (final (_, day) in _upcoming) {
        for (final g in day) {
          final key = _gameKey(g);
          if (_matches[key] case final kept?) matches[key] = kept;
        }
      }
    }
    final redZones = _findRedZones(live);
    final redZone =
        redZones.where((c) => c.id == _picks.redZoneChannelId).firstOrNull ??
            redZones.firstOrNull;
    _lastMatches = {..._lastMatches, ...matches};
    if (!_matching &&
        redZone?.id == _redZone?.id &&
        _matchesSig(matches) == _matchesSig(_matches)) {
      _matches = matches;
      _redZoneChoices = redZones;
      return;
    }
    setState(() {
      _redZoneChoices = redZones;
      _redZone = redZone;
      _matches = matches;
      _matching = false;
    });
  }

  static String _matchesSig(Map<String, List<ChannelMatch>> matches) => [
        for (final e in matches.entries)
          '${e.key}=${e.value.map((m) => '${m.channel.id}/${m.reason.name}').join(',')}',
      ].join(';');

  static String _gameKey(SportsGame g) => SportsChannelPicks.eventKey(g);

  static List<Channel> _findRedZones(Iterable<Channel> channels) {
    final re = RegExp(r'red\s*zone', caseSensitive: false);
    int score(Channel c) =>
        (c.name.toLowerCase().contains('nfl') ? 1000 : 0) - c.name.length;
    return channels.where((c) => re.hasMatch(c.name)).toList()
      ..sort((a, b) => score(b).compareTo(score(a)));
  }

  List<Channel> _redZoneChoices = const [];

  Channel? _redZone;

  Future<void> _chooseRedZone() async {
    final choices = _redZoneChoices;
    if (choices.isEmpty) return;
    final savedId = _picks.redZoneChannelId;
    final auto = choices.first;
    final picked = await showGlassMenu<Object>(
      context: context,

      builder: (context) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(tr('NFL RedZone channel')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TvMenuTile(
                    autofocus: savedId == null,
                    icon: Icons.auto_awesome,
                    title: tr('Automatic'),
                    subtitle: auto.name,
                    trailing: savedId == null
                        ? const Icon(Icons.check, color: Colors.white)
                        : const SizedBox.shrink(),
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                  for (final c in choices)
                    TvMenuTile(
                      autofocus: c.id == savedId,
                      icon: Icons.sports_football,
                      title: c.name,
                      subtitle: c.group,
                      trailing: c.id == savedId
                          ? const Icon(Icons.check, color: Colors.white)
                          : const SizedBox.shrink(),
                      onTap: () => Navigator.of(context).pop(c),
                    ),
                  TvMenuTile(
                    icon: Icons.visibility_off_outlined,
                    title: tr('Hide this button'),
                    subtitle: tr('Settings > {tab} brings it back.',
                        {'tab': AppConstants.sportsTabName}),
                    onTap: () => Navigator.of(context).pop('hide'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == 'hide') {
      await _storage.setSportsHideRedZone(true);
      if (!mounted) return;
      setState(() {});

      _chipNode('networks').requestFocus();
      return;
    }
    await _picks.setRedZone(picked is Channel ? picked.id : null);
    if (!mounted) return;
    setState(() => _redZone = picked is Channel ? picked : auto);
  }

  bool get _showRedZone =>
      _redZone != null &&
      (_leagueFilter == null || _leagueFilter == 'nfl') &&
      !_storage.getSportsHideRedZone();

  SportsGame? _defaultHero(List<SportsGame> games) {
    if (games.isEmpty) return null;
    return games.where((g) => g.state == GameState.live).firstOrNull ??
        games.where((g) => g.state == GameState.pre).firstOrNull ??
        games.first;
  }

  List<SportsGame> _byLeague(Iterable<SportsGame> games,
          {bool soonestFirst = false}) =>
      sportsGamesByLeague(games, _leagues, soonestFirst: soonestFirst);

  List<_Section> get _sections {
    final mode = _modeActive;
    final followed =
        mode ? _games.where(_follows.involves).toList() : <SportsGame>[];
    final remaining = _games.where((game) => !mode || !_follows.involves(game));

    List<SportsGame> followedFirst(Iterable<SportsGame> games,
            {bool soonestFirst = false}) =>
        [
          ...games.where(_follows.involves),
          ..._byLeague(games.where((g) => !_follows.involves(g)),
              soonestFirst: soonestFirst),
        ];
    final live =
        followedFirst(remaining.where((g) => g.state == GameState.live));
    final pre = followedFirst(remaining.where((g) => g.state == GameState.pre),
        soonestFirst: true);
    final post = _byLeague(remaining.where((g) => g.state == GameState.post));
    final laterLabel = switch (_dayOffset) {
      0 => tr('Later today'),
      1 => tr('Tomorrow'),
      _ when _dayOffset < 0 => tr('Not played'),
      _ => tr('Scheduled'),
    };
    return [
      if (followed.isNotEmpty) _Section('teams', tr('My Teams'), followed),
      if (live.isNotEmpty) _Section('live', tr('Live now'), live),
      if (pre.isNotEmpty) _Section('pre', laterLabel, pre),

      if (_showsUpcoming)
        for (final (offset, games) in _upcoming)
          if (games.isNotEmpty)
            _Section('day$offset', _dayLabel(offset),
                followedFirst(games, soonestFirst: true)),
      if (post.isNotEmpty) _Section('post', tr('Final'), post),
    ];
  }

  FocusNode _chipNode(String id) =>
      _chipNodes[id] ??= FocusNode(debugLabel: 'sports-chip-$id');

  FocusNode _cardNode(String key) =>
      _cardNodes[key] ??= FocusNode(debugLabel: 'sports-card-$key');

  String get _leagueChipId => 'league:${_leagueFilter ?? 'all'}';

  void _ensureInitialFocus() {
    if (_initialFocusDone) return;
    _initialFocusDone = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_modeActive) {
        _modeShell.currentState?.focusRail();
        return;
      }

      _focusZone(0, _sections);
    });
  }

  void _focusZone(int zone, List<_Section> sections) {
    if (_modeActive && _feedVisible && zone >= _firstRowZone) {
      _focusFeed();
      return;
    }
    if (_modeActive && zone < _firstRowZone) {
      final ids = _modeControlIds(zone);
      if (ids.isEmpty) return;
      final remembered = _lastModeControls[zone];
      final selected = zone == 0 ? _leagueChipId : ids.first;
      final id = ids.contains(remembered)
          ? remembered!
          : ids.contains(selected)
              ? selected
              : ids.first;
      _focusModeNode(id);
      _zone = zone;
      return;
    }
    if (zone >= _firstRowZone && sections.isNotEmpty) {
      zone = zone.clamp(_firstRowZone, _firstRowZone + sections.length - 1);
    }
    if (zone == 0) {

      final node = _chipNode(_leagueChipId);
      node.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = node.context;
        if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5);
      });
    } else if (zone == 1 || zone == 2) {

      zone = 2;
      _chipNode('day:menu').requestFocus();
    } else if (sections.isEmpty) {
      if (_modeActive && _chipNode('nextgame').context == null) {
        _focusZone(0, sections);
        return;
      }
      _chipNode('nextgame').requestFocus();
    } else {
      final s = sections[zone - _firstRowZone];
      final remembered = _lastCardInRow[s.id];
      final key = s.games.any((g) => _gameKey(g) == remembered)
          ? remembered!
          : _gameKey(s.games.first);
      if (_guideLayout) {
        _focusGuide(key);
      } else if (_modeActive || !_cardBuilt(_cardNode(key))) {

        _focusRowCard(s, key);
      } else {
        _cardNode(key).requestFocus();
      }
    }
    _zone = zone;
  }

  static const _liveAllId = 'liveall';
  static const _mvOpenId = 'mvopen';

  bool get _showLiveAll =>
      _games.where((g) => g.state == GameState.live).length >= 2;

  static const _seeAllMin = 5;

  String? _headerChipId(_Section s) => s.id == 'live'
      ? (_mvPicks != null
          ? _mvOpenId
          : _showLiveAll
              ? _liveAllId
              : null)
      : (s.games.length >= _seeAllMin ? 'seeall-${s.id}' : null);

  bool _headerChipStep(int delta, List<_Section> sections) {
    for (final (i, s) in sections.indexed) {
      final id = _headerChipId(s);
      if (id == null) continue;
      final zone = _firstRowZone + i;
      if (_chipNodes[id]?.hasFocus ?? false) {
        if (!_backToFeed(delta, zone)) {
          _focusZone(delta < 0 ? zone - 1 : zone, sections);
        }
        return true;
      }
      if (delta > 0 || _zone != zone) continue;
      final c =
          s.games.indexWhere((g) => _cardNodes[_gameKey(g)]?.hasFocus ?? false);
      if (c < 0) return false;
      _chipNode(id).requestFocus();
      _ensureRowVisible(s.id);
      return true;
    }
    return false;
  }

  Future<void> _openSectionGrid(_Section s) async {
    final picked = await Navigator.of(context).push<SportsGame>(
      MaterialPageRoute(
        builder: (pageContext) => _SectionGridScreen(
          title: s.label,
          games: s.games,
          cardFor: (g, focusNode, onTap) => _GameCard(
            focusNode: focusNode,
            game: g,
            match: _matches[_gameKey(g)]?.firstOrNull,
            matching: _matching,
            hideScores: _hideScores,
            starred: _follows.involves(g),
            previewing: false,
            onFocus: () {},
            onTap: onTap,
            onHold: () => unawaited(_openGame(
                g, null, (channel, _) => _watchFromPage(pageContext, channel))),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final sections = _sections;
    final i = sections.indexWhere((x) => x.id == s.id);
    if (i < 0) return;
    final key = _gameKey(picked);
    _lastCardInRow[s.id] = key;

    final index = sections[i].games.indexWhere((g) => _gameKey(g) == key);
    final c = _rowScrolls[s.id];
    if (index >= 0 && c != null && c.hasClients) {
      c.jumpTo((index * (_GameCard.widthOf(context) + 12))
          .clamp(c.position.minScrollExtent, c.position.maxScrollExtent));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusZone(_firstRowZone + i, sections);
      final ctx = _cardNodes[key]?.context;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.5);
      }
      _ensureRowVisible(s.id);
    });
  }

  Future<void> _watchFromPage(BuildContext page, Channel channel) async {
    await _play(channel, source: page);
    if (!mounted || usesMediaKit) return;
    final playback = context.read<PlaybackService>();
    if (playback.currentChannel?.id == channel.id) await playback.stop();
  }

  Future<void> _openLiveList() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (pageContext) => SportsLiveListScreen(
        leagues: _shownLeagues,
        day: _day,
        follows: _follows,
        hideScores: _hideScores,
        matchGames: _matchGames,
        onWatch: (channel) => _play(channel, source: pageContext),
        onMenu: (game, matches, watch) => _openGame(game, matches, watch),
        initialGames: _games,
        initialMatches: _matches,
        cardWidth: _GameCard.widthOf(context),
        cardBuilder: (game, match, matching, node, onFocus, onTap, onHold) =>
            _GameCard(
          focusNode: node,
          game: game,
          match: match,
          matching: matching,
          hideScores: _hideScores,
          starred: _follows.involves(game),
          previewing: false,
          onFocus: onFocus,
          onTap: onTap,
          onHold: onHold,
        ),
      ),
    ));
  }

  void _moveZone(int delta) {
    final sections = _sections;
    if (_modeActive && _feedVisible && delta > 0 && _zone == 2) {
      _focusFeed();
      return;
    }

    if (_backToFeed(delta, _zone)) return;
    if (_headerChipStep(delta, sections)) return;
    var target = _zone + delta;

    if (target == 1) target += delta;
    if (_railLayout && target == 0) return;

    if (_guideLayout && sections.isNotEmpty && target >= _firstRowZone) {
      if (delta > 0) _focusGuide();
      return;
    }
    final rows = sections.isEmpty && _nextGame != null ? 1 : sections.length;
    if (target < 0 || target >= _firstRowZone + rows) return;
    _focusZone(target, sections);
  }

  bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android &&
      !context.read<AppPreferences>().isTelevision;

  bool get _narrow => MediaQuery.sizeOf(context).width < 600;

  void _ensureRowVisible(String sectionId) {

    if (_touch) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _rowKeys[sectionId]?.currentContext;
      if (ctx != null && ctx.mounted) {

        Scrollable.ensureVisible(ctx, alignment: 0.05);
      }
    });
  }

  bool get _railLayout => !_modeActive && !_touch && !_narrow;

  List<String> _railIds() => [
        'rail:expand',
        'league:all',
        for (final l in _navigationLeagues) 'league:${l.id}',
        'league:edit',
        'league:scores',
        'league:mode',
      ];

  void _toggleRail() {
    setState(() => _railExpanded = !_railExpanded);
    unawaited(_storage.setSportsRailExpanded(_railExpanded));
  }

  void _focusRail() {
    if (_zone >= 1) _railReturnZone = _zone;
    _focusZone(0, _sections);
  }

  KeyEventResult _onRailKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    final sideways = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    if (_movingLeague != null) {
      if (up || down) _moveLeague(up ? -1 : 1);
      return up || down || sideways
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowRight) {
      _focusZone(_railReturnZone, _sections);
      return KeyEventResult.handled;
    }
    if (!up && !down) return KeyEventResult.ignored;
    final ids = _railIds();
    final i = ids.indexWhere((id) => _chipNodes[id]?.hasFocus ?? false);
    final target = i + (up ? -1 : 1);
    if (i >= 0 && target >= 0 && target < ids.length) {
      _chipNode(ids[target]).requestFocus();
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onContentKey(FocusNode _, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft ||
        _movingLeague != null) {
      return KeyEventResult.ignored;
    }
    bool has(String id) => _chipNodes[id]?.hasFocus ?? false;
    final edge = has('day:menu') ||
        has('nextgame') ||
        has(_liveAllId) ||
        has(_mvOpenId) ||
        _chipNodes.entries
            .any((e) => e.key.startsWith('seeall-') && e.value.hasFocus);
    if (!edge) return KeyEventResult.ignored;
    _focusRail();
    return KeyEventResult.handled;
  }

  Widget _buildLeagueRail() {
    final enabled = _movingLeague == null;
    SportsLeagueRailItem tool(
            String id, String label, IconData icon, VoidCallback onTap,
            {bool selected = false, bool divider = false}) =>
        SportsLeagueRailItem(
          id: id,
          label: label,
          icon: icon,
          focusNode: _chipNode(id),
          selected: selected,
          enabled: enabled,
          dividerBefore: divider,
          onFocus: () => _zone = 0,
          onTap: onTap,
        );
    return SportsLeagueRail(
      expanded: _railExpanded,
      onKeyEvent: _onRailKey,
      items: [
        tool(
            'rail:expand',
            _railExpanded ? tr('Hide league names') : tr('Show league names'),
            _railExpanded ? Icons.chevron_left : Icons.chevron_right,
            _toggleRail),
        SportsLeagueRailItem(
          id: 'league:all',
          label: tr('All leagues'),
          icon: Icons.layers,
          focusNode: _chipNode('league:all'),
          selected: _leagueFilter == null,
          enabled: enabled,
          onFocus: () => _zone = 0,
          onTap: () => _setLeagueFilter(null),
          onHold: enabled ? _openLeagueMenu : null,
        ),
        for (final l in _navigationLeagues)
          SportsLeagueRailItem(
            id: 'league:${l.id}',
            label: l.shortName,
            logoUrl: l.logoUrl,
            focusNode: _chipNode('league:${l.id}'),
            selected: _leagueFilter == l.id,
            enabled: enabled || _movingLeague == l.id,
            moving: _movingLeague == l.id,
            onFocus: () => _zone = 0,
            onTap: () => _tapLeague(l.id),
            onHold: () => _startLeagueMove(l.id),
          ),
        tool('league:edit', tr('Edit leagues'), Icons.tune, _editLeagues,
            divider: true),
        tool(
            'league:scores',
            _hideScores ? tr('Scores hidden') : tr('Scores shown'),
            _hideScores ? Icons.visibility_off : Icons.visibility,
            _toggleScores),
        tool('league:mode', tr('Sports Mode'), Icons.sports,
            _openSportsModeSettings,
            selected: _modeActive),
      ],
    );
  }

  void _startMultiviewPicks(SportsGame game) {
    if (_desktopSports) {
      debugPrint('DesktopMultiview: Sports Trak Play in Multiview started on '
          '${game.league.id} ${game.away.abbreviation}@'
          '${game.home.abbreviation}');
    }
    setState(() => _mvPicks = [_gameKey(game)]);
    _toast(tr('Check up to 4 live games, then choose Open Multiview'));
  }

  void _toggleMultiviewPick(SportsGame game) {
    final picks = _mvPicks;
    if (picks == null) return;
    final key = _gameKey(game);
    if (picks.contains(key)) {
      setState(() => picks.remove(key));
      return;
    }
    if (game.state != GameState.live) {
      _toast(tr('Only live games can be added'));
      return;
    }
    if (_matches[key]?.firstOrNull == null) {
      _toast(tr('No channel found for this game'));
      return;
    }
    if (picks.length >= 4) {
      _toast(tr('Multiview shows up to 4 screens'));
      return;
    }
    setState(() => picks.add(key));
  }

  void _cancelMultiviewPicks() => setState(() => _mvPicks = null);

  Future<void> _openMultiviewPicks() async {
    final picks = _mvPicks;
    if (picks == null) return;
    final channels = [
      for (final key in picks)
        if (_matches[key]?.firstOrNull case final m?) m.channel,
    ];
    setState(() => _mvPicks = null);
    if (_desktopSports) {
      debugPrint('DesktopMultiview: Sports Trak Open Multiview with '
          '${picks.length} pick(s), ${channels.length} with a channel'
          '${channels.isEmpty ? '' : ': ${channels.map((c) => c.name).join(' | ')}'}');
    }
    if (channels.isEmpty) {
      _toast(tr('Check at least one live game'));
      return;
    }

    final playback = context.read<PlaybackService>();
    await _setPreview(null, null);
    if (_desktopSports) {

      DesktopMiniPlayer.instance.clear();
    } else {
      await playback.stop();
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _desktopSports
            ? DesktopMultiviewScreen(initialChannels: channels)
            : MultiviewScreen(initialChannels: channels)));
  }

  Future<void> _openLeagueMenu() async {
    final anchor = rollDownAnchorOf(_chipNode('league:all').context);
    List<SportsGame> games;
    try {
      games = _leagueFilter == null
          ? _games
          : await _service.gamesForDay(_leagues, _day);
    } catch (_) {
      games = _games;
    }
    if (!mounted) return;
    final counts = <String, (int, int)>{};
    for (final g in games) {
      final (n, live) = counts[g.league.id] ?? (0, 0);
      counts[g.league.id] = (n + 1, live + (g.state == GameState.live ? 1 : 0));
    }

    final shown = _navigationLeagues;
    String gamesLabel(int n) =>
        n == 1 ? tr('1 game') : tr('{n} games', {'n': n});
    final picked = await showRollDownMenu<String>(
      context,
      anchor: anchor,
      centered: false,
      width: 340,
      title: tr('Your leagues'),
      items: [
        RollDownMenuItem(
          value: '',
          icon: Icons.apps,
          label: tr('All leagues'),
          subtitle: gamesLabel(games.length),
          selected: _leagueFilter == null,
        ),
        for (final l in shown)
          RollDownMenuItem(
            value: l.id,
            icon: SportsBackdrop.sportIcon(l),
            label: l.name,
            subtitle: switch (counts[l.id]) {
              null => tr('No games'),
              (final n, 0) => gamesLabel(n),
              (final n, final live) =>
                '${gamesLabel(n)} · ${tr('{live} live', {'live': live})}',
            },
            selected: _leagueFilter == l.id,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    _setLeagueFilter(picked.isEmpty ? null : picked);
  }

  void _setLeagueFilter(String? id) {
    if (_leagueFilter == id) return;
    setState(() => _leagueFilter = id);
    unawaited(_load());
  }

  void _jumpToNextGame() {
    final next = _nextGame;
    if (next == null) return;
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final day = DateTime(next.year, next.month, next.day);

    final offset = (day.difference(today).inHours / 24).round();
    _setDay(offset);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _chipNode('day:menu').requestFocus();
      }
    });
  }

  void _setDay(int offset) {
    if (_dayOffset == offset) return;
    setState(() {
      _dayOffset = offset;
      _emptyLeagues = {};
      _heroGame = null;
    });
    unawaited(_load());
  }

  Future<void> _toggleScores() async {
    setState(() => _hideScores = !_hideScores);
    await context.read<AppPreferences>().setSportsHideScores(_hideScores);
  }

  List<SportsLeague> _savedLeagues() => savedSportsLeagues(_storage);

  Future<void> _editLeagues() async {
    final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const SportsLeagueManagerScreen()));
    if (changed != true || !mounted) return;
    setState(() {
      _leagues = _savedLeagues();
      if (_leagueFilter != null &&
          !_leagues.any((l) => l.id == _leagueFilter)) {
        _leagueFilter = null;
      }
    });
    unawaited(_load());
  }

  String? _movingLeague;

  void _tapLeague(String id) {
    if (_movingLeague != null) {
      _endLeagueMove();
    } else {
      _setLeagueFilter(id);
    }
  }

  void _startLeagueMove(String id) => setState(() {
        _movingVisibleLeagues =
            _navigationLeagues.map((league) => league.id).toSet();
        _movingLeague = id;
      });

  void _endLeagueMove() {
    if (_movingLeague == null) return;
    _updateLeagueNavigation(() {
      _movingLeague = null;
      _movingVisibleLeagues = null;
    });
  }

  void _moveLeague(int delta) {
    final id = _movingLeague;
    if (id == null) return;
    final visible = _navigationLeagues;
    final index = visible.indexWhere((l) => l.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= visible.length) return;
    final from = _leagues.indexWhere((l) => l.id == id);
    final to = _leagues.indexWhere((l) => l.id == visible[target].id);
    setState(() {
      final l = _leagues.removeAt(from);
      _leagues.insert(to, l);
    });
    unawaited(_storage.setSportsLeagues([for (final l in _leagues) l.id]));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final node = _chipNode('league:$id');
      if (_modeActive) node.requestFocus();
      final ctx = node.context;
      if (ctx != null && ctx.mounted) Scrollable.ensureVisible(ctx);
    });
  }

  Widget _buildTouchMoveBar() {
    final id = _movingLeague!;
    final visible = _navigationLeagues;
    final i = visible.indexWhere((l) => l.id == id);

    final vertical = _modeActive && MediaQuery.sizeOf(context).width >= 800;
    return SafeArea(
      top: false,
      child: Container(
        color: Colors.black.withValues(alpha: 0.85),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(children: [
          IconButton.filledTonal(
            tooltip: vertical ? tr('Move up') : tr('Move left'),
            icon: Icon(vertical ? Icons.arrow_upward : Icons.arrow_back),
            onPressed: i > 0 ? () => _moveLeague(-1) : null,
          ),
          Expanded(
            child: Text(sportsLeagueById(id)?.shortName ?? id,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          IconButton.filledTonal(
            tooltip: vertical ? tr('Move down') : tr('Move right'),
            icon: Icon(vertical ? Icons.arrow_downward : Icons.arrow_forward),
            onPressed:
                i >= 0 && i < visible.length - 1 ? () => _moveLeague(1) : null,
          ),
          const SizedBox(width: 12),
          FilledButton(onPressed: _endLeagueMove, child: Text(tr('Done'))),
        ]),
      ),
    );
  }

  Future<void> _openStandings() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (pageContext) => SportsStandingsScreen(
        leagues: _leagues,
        initialLeague: sportsLeagueById(_leagueFilter ?? '') ?? _leagues.first,
        follows: _follows,
        hideScores: _hideScores,
        matchGames: _matchGames,
        onActivate: (game, matches) =>
            _activateFromPage(pageContext, game, matches),
        onMenu: _openGame,
      ),
    ));
  }

  Future<void> _openMyTeams() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (pageContext) => SportsMyTeamsScreen(
        leagues: _leagues,
        follows: _follows,
        hideScores: _hideScores,
        matchGames: _matchGames,
        onActivate: (game, matches) =>
            _activateFromPage(pageContext, game, matches),
        onMenu: _openGame,
      ),
    ));
  }

  Future<void> _openHighlights() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SportsHighlightsScreen(
        leagues: _leagues,
        initialLeague: sportsLeagueById(_leagueFilter ?? ''),
        follows: _follows,
        hideScores: _hideScores,
        onMenu: _openGame,
      ),
    ));
  }

  Future<Map<String, List<ChannelMatch>>> _matchGames(
      List<SportsGame> games) async {
    final playlist = context.read<PlaylistManager>();
    await playlist.ensureLiveChannelsLoaded();
    await _matcher.prepare(playlist.sportsChannels(),
        hidden: playlist.sportsHiddenChannels());
    _picks = SportsChannelPicks.load(_storage);
    return _matcher.matchDay(games, _picks);
  }

  Future<void> _activateGame(SportsGame game,
      [List<ChannelMatch>? matches]) async {
    if (_previewRequested(game)) {
      return _play(_previewChannel!, game: game);
    }
    final best = (matches ?? _matches[_gameKey(game)])?.firstOrNull;
    if (best == null) return _openGame(game, matches);
    await _setPreview(game, best.channel);
  }

  Future<void> _activateFromPage(
      BuildContext page, SportsGame game, List<ChannelMatch>? matches) async {
    final best = matches?.firstOrNull;
    if (best == null) return _openGame(game, matches);
    await _play(best.channel, game: game, source: page);
  }

  bool _previewRequested(SportsGame game) =>
      _previewGame != null &&
      _previewChannel != null &&
      _gameKey(_previewGame!) == _gameKey(game) &&
      (_previewOpened?.isCompleted == false || _isPreviewing(game));

  void _focusGame(SportsGame game) {

    final appears = _heroGame == null;
    _heroGame = game;

    _heroPick = _livePreview(context.read<PlaybackService>()) != null &&
            !_isPreviewing(game)
        ? game
        : null;
    if (appears) {
      setState(() {});
    } else {
      _heroTick.value++;
    }
  }

  SportsGame? _shownPick(SportsGame? preview) {
    final pick = _heroPick;
    if (preview == null || pick == null) return null;
    final key = _gameKey(pick);
    if (key == _gameKey(preview)) return null;
    return _allGames.where((g) => _gameKey(g) == key).firstOrNull ?? pick;
  }

  Future<void> _watch(Channel channel, SportsGame game) =>
      _setPreview(game, channel);

  static Channel? _playingNow(PlaybackService playback) => _desktopSports
      ? DesktopMiniPlayer.instance.channel.value
      : playback.currentChannel;

  SportsGame? _livePreview(PlaybackService playback) {
    final game = _previewGame;
    final channel = _previewChannel;
    if (game == null || channel == null) return null;
    if (_playingNow(playback)?.id != channel.id) return null;
    final key = _gameKey(game);
    return _allGames.where((g) => _gameKey(g) == key).firstOrNull ?? game;
  }

  bool _isPreviewing(SportsGame game) =>
      _livePreview(context.read<PlaybackService>()) != null &&
      _gameKey(_previewGame!) == _gameKey(game);

  SportsGame? _focusedCardGame() {
    if (_guideNode.hasFocus) return _guideGame;
    for (final g in _allGames) {
      if (_cardNodes[_gameKey(g)]?.hasFocus ?? false) return g;
    }
    return null;
  }

  void _onPlayKey() {
    if (_movingLeague != null) return;
    if (_mvPicks != null) {
      unawaited(_openMultiviewPicks());
      return;
    }
    final game = _focusedCardGame();
    if (game == null) return;
    if (_isPreviewing(game)) {
      unawaited(_setPreview(null, null));
      return;
    }
    final best = _matches[_gameKey(game)]?.firstOrNull;
    if (best == null) {
      unawaited(_openGame(game));
      return;
    }
    unawaited(_setPreview(game, best.channel));
  }

  Future<void> _setPreview(SportsGame? game, Channel? channel,
      {bool waitReady = true}) {
    final seq = ++_previewSeq;
    final stopId = _previewChannel?.id;
    final playback = context.read<PlaybackService>();
    final storage = context.read<StorageService>();
    final feedHadFocus = _feedFocused;

    final stayOnCards = _modeActive && game != null && _modeBrowsing;
    _previewFeedFocusSeq =
        _modeActive && game != null && !stayOnCards ? seq : null;
    setState(() {
      _previewGame = game;
      _previewChannel = channel;
      _heroPick = null;
      _modeBrowsing = stayOnCards;
    });
    if (_modeActive && game == null && feedHadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            seq != _previewSeq ||
            !(ModalRoute.of(context)?.isCurrent ?? false)) {
          return;
        }
        _feedFocused = false;
        _focusZone(_firstRowZone, _sections);
      });
    }
    final opened = Completer<void>();
    _previewOpened = opened;
    return _previewChain = _previewChain.then((_) async {
      try {
        if (seq != _previewSeq) return;
        if (_desktopSports) {
          final mini = DesktopMiniPlayer.instance;
          if (channel == null) {
            if (stopId != null && mini.channel.value?.id == stopId) {
              mini.clear();
            }
          } else {
            mini.play(channel);
            unawaited(storage.setLastChannelId(channel.id));
            unawaited(playback.recordWatched(channel));
          }
          return;
        }
        if (channel == null) {
          if (stopId != null && playback.currentChannel?.id == stopId) {
            await playback.stop();
          }
          return;
        }

        if (game != null) {
          debugPrint('SportsPlay: ${game.league.id} '
              '${game.away.abbreviation}@${game.home.abbreviation} -> '
              '${channel.name} | group ${channel.group}');
        }
        await playback.play(channel);

        opened.complete();
        if (waitReady) {
          await playback.initFuture
              ?.timeout(const Duration(seconds: 10), onTimeout: () {});
        }
      } catch (_) {

      } finally {
        if (!opened.isCompleted) opened.complete();
      }
    });
  }

  Future<bool> _ensurePreviewForFullScreen(
      Channel channel, SportsGame? game) async {
    final sameRequest = _previewChannel?.id == channel.id &&
        (game == null ||
            _previewGame != null &&
                _gameKey(_previewGame!) == _gameKey(game)) &&
        (_previewOpened?.isCompleted == false ||
            _playingNow(context.read<PlaybackService>())?.id == channel.id);
    if (!sameRequest) {
      final pending = _setPreview(game, channel, waitReady: false);
      final seq = _previewSeq;
      await pending;
      return mounted && seq == _previewSeq;
    }
    final seq = _previewSeq;

    setState(() => _heroPick = null);
    await _previewOpened?.future;
    return mounted && seq == _previewSeq;
  }

  Future<void> _openGame(SportsGame game,
      [List<ChannelMatch>? gameMatches,
      Future<void> Function(Channel, SportsGame)? watch]) async {

    if (game.start.isAfter(DateTime.now().add(const Duration(hours: 36)))) {
      final found = await _matchGames([game]);
      if (!mounted) return;
      gameMatches = found[_gameKey(game)];
    }
    final play = watch ?? _watch;
    final playlist = context.read<PlaylistManager>();
    final store = SportsChannelLists(context.read<StorageService>());
    final saved = store.sourcesFor(game, _gameKey(game));
    var matches = <ChannelMatch>[
      for (final c in playlist.sportsChannels())
        if (saved.contains(c.id))
          ChannelMatch(c, MatchReason.pick,
              _picks.channelIdFor(game) == c.id ? 1000 : 950,
              detail: tr('Your added source')),
      for (final m
          in gameMatches ?? _matches[_gameKey(game)] ?? const <ChannelMatch>[])
        if (!saved.contains(m.channel.id)) m,
    ];
    matches.sort((a, b) => b.score.compareTo(a.score));
    matches = _picks.orderMatches(matches);
    final result = await showGlassMenu<_GameAction>(
      context: context,

      builder: (_) => SwallowHeldActivate(
          child: _GameDialog(
        game: game,
        matches: matches,
        matching: gameMatches == null && _matching,
        hideScores: _hideScores,
        hasPick: _picks.channelIdFor(game) != null,
        offerPlayHere: watch != null || !_isPreviewing(game),
        offerMultiview: watch == null &&
            game.state == GameState.live &&
            matches.isNotEmpty &&
            !context.read<AppPreferences>().hideMultiview,
        playFullScreen: watch != null,
        recording: RecordingService.supported
            ? RecordingService.instance.entryFor(game)
            : null,
        autoTeam: RecordingService.supported
            ? RecordingService.instance.autoTeam
            : null,
      )),
    );
    if (result == null || !mounted) return;
    Future<void> watchChannel(Channel channel) async {

      final shown =
          (gameMatches ?? _matches[_gameKey(game)])?.firstOrNull?.channel.id;
      if (channel.id != shown) {
        await _picks.pickForGame(game, channel.id);
        unawaited(_rematch());
      }
      await play(channel, game);
    }

    switch (result) {
      case _WatchAction(:final channel):
        await watchChannel(channel);
      case _StatsAction():

        final channel = await showDialog<Channel>(
          context: context,
          builder: (_) => SwallowHeldActivate(
            child: SportsGameDetailsDialog(
              game: game,
              matches: matches,
              hideScores: _hideScores,
              service: _service,
            ),
          ),
        );
        if (channel != null && mounted) await watchChannel(channel);
      case _PickAction():
        await _pickChannel(game, play);
      case _MultiviewAction():
        _startMultiviewPicks(game);
      case _ReminderAction(:final edit):
        final reminders = context.read<GameReminders>();
        if (!reminders.isSet(game) && !reminders.canSet(game)) {
          _toast(tr('This game has already started.'));
          return;
        }
        try {
          final bool enabled;
          if (reminders.isSet(game) && !edit) {
            enabled = await reminders.toggle(game);
          } else {
            final lead =
                await showGameReminderTimingMenu(context, game, reminders);
            if (lead == null || !mounted) return;
            await reminders.setReminder(game, leadMinutes: lead);
            enabled = true;
          }
          if (mounted) {
            _toast(enabled ? tr('Reminder set') : tr('Reminder cancelled'));
          }
        } catch (_) {
          if (mounted) _toast(tr('Could not save reminder.'));
        }

      case _AddSourcesAction():
        await _addSources(game);
      case _MoreSourcesAction():
        final found = await _matcher.matchDay([game], _picks, limit: 100000);
        if (!mounted) return;
        final all = found[_gameKey(game)] ?? [];
        await showGlassMenu<void>(
            context: context,
            builder: (dialog) =>
                GlassMenuDialog(title: Text(tr('More sources')), children: [
                  SizedBox(
                      width: 600,
                      height: MediaQuery.sizeOf(context).height * 0.65,
                      child: SportsChannelTiles(
                          channels: all.map((m) => m.channel).toList(),
                          onTap: (c) {
                            Navigator.pop(dialog);
                            play(c, game);
                          })),
                ]));
      case _ForgetPickAction():
        await _picks.clearFor(game);
        await _rematch();
      case _RecordAction(:final channel):
        await _record(game, channel);
      case _StopRecordAction(:final entry):
        await RecordingService.instance.stop(entry);
        _toast(tr('Recording cancelled'));
      case _AutoTeamAction(:final team):
        await _setAutoTeam(game, team);
      case _HighlightsAction():
        await showGameHighlights(context, game);
    }
  }

  Future<void> _addSources(SportsGame game) async {
    final playlist = context.read<PlaylistManager>();
    final store = SportsChannelLists(context.read<StorageService>());
    final library =
        SportsChannelLibrary(playlist.sportsChannels(), store: store);
    final listId = await showGlassMenu<String>(
        context: context,
        builder: (dialog) =>
            GlassMenuDialog(title: Text(tr('Add sources')), children: [
              TvMenuTile(
                  icon: Icons.live_tv,
                  title: tr('Browse all channels'),
                  onTap: () => Navigator.pop(dialog, 'all')),
              for (final list in store.lists)
                TvMenuTile(
                    icon: Icons.list,
                    title: list.name,
                    onTap: () => Navigator.pop(dialog, list.id)),
            ]));
    if (listId == null || !mounted) return;
    final list = store.lists.where((l) => l.id == listId).firstOrNull;
    final chosen = await Navigator.push<Set<String>>(
        context,
        MaterialPageRoute(
            builder: (_) => SportsChannelPicker(
                channels:
                    list == null ? library.channels : library.members(list),
                selected: store.sourcesFor(game, _gameKey(game)))));
    if (chosen == null || !mounted) return;
    final scope = await showGlassMenu<String>(
        context: context,
        builder: (dialog) =>
            GlassMenuDialog(title: Text(tr('Add sources')), children: [
              TvMenuTile(
                  icon: Icons.event,
                  title: tr('This game'),
                  onTap: () =>
                      Navigator.pop(dialog, 'event:${_gameKey(game)}')),
              for (final team in [game.home, game.away])
                TvMenuTile(
                    icon: Icons.groups,
                    title: team.name,
                    onTap: () => Navigator.pop(
                        dialog, 'team:${game.league.id}:${team.id}')),
              TvMenuTile(
                  icon: Icons.sports,
                  title: game.league.name,
                  onTap: () =>
                      Navigator.pop(dialog, 'league:${game.league.id}')),
            ]));
    if (scope == null) return;
    await store.setSources(scope, chosen, event: scope.startsWith('event:'));
    if (mounted) await _rematch();
  }

  Future<void> _record(SportsGame game, Channel channel) async {
    final service = RecordingService.instance;
    await service.askNotifications();
    if (!await service.hasRoom()) {
      _toast(tr('Not enough free space to record'));
      return;
    }
    if (!mounted) return;
    await service.handOver(channel, context.read<PlaybackService>(),
        () => service.recordGame(game, channel));
    if (!mounted) return;
    _toast(game.state == GameState.live
        ? tr('Recording {title}', {'title': game.title})
        : tr('{title} will be recorded', {'title': game.title}));
    setState(() {});
  }

  Future<void> _setAutoTeam(SportsGame game, SportsTeam? team) async {
    final service = RecordingService.instance;
    if (team == null) {
      final name = service.autoTeam?.teamName ?? '';
      await service.clearAutoTeam();
      _toast(tr('No longer recording every {team} game', {'team': name}));
      return;
    }
    await service.askNotifications();
    await service.setAutoTeam(game.league, team);
    _toast(tr('Every {team} game will be recorded', {'team': team.shortName}));
    if (!mounted) return;
    final playlist = context.read<PlaylistManager>();
    await playlist.ensureLiveChannelsLoaded();
    await service.refreshAutoTeam(
      viewerLeagues: _leagues,
      matcher: _matcher,
      picks: _picks,
      channels: playlist.sportsChannels(),
      hiddenChannels: playlist.sportsHiddenChannels(),
    );
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickChannel(SportsGame game,
      [Future<void> Function(Channel, SportsGame)? watch]) async {
    final channel = await pickChannelForGame(context, game, _matcher);
    if (channel == null || !mounted) return;
    await _rematch();
    if (!mounted) return;
    await (watch ?? _watch)(channel, game);
  }

  Future<void> _play(Channel channel,
      {SportsGame? game,
      bool keepPreview = false,
      BuildContext? source}) async {
    if (_fullScreenPending) return;
    _fullScreenPending = true;
    final origin = source ?? context;
    try {

      if (_desktopSports) {
        final mini = DesktopMiniPlayer.instance;
        (Player, VideoController)? session;
        if (game != null || keepPreview) {
          if (!await _ensurePreviewForFullScreen(channel, game)) return;
          if (!mounted ||
              _previewChannel?.id != channel.id ||
              !origin.mounted ||
              (source == null &&
                  !(ModalRoute.of(origin)?.isCurrent ?? false))) {
            return;
          }
          if (mini.channel.value?.id == channel.id) session = mini.take();
        } else {
          _previewSeq++;
          setState(() {
            _previewGame = null;
            _previewChannel = null;
          });
          mini.clear();
        }
        await Navigator.of(origin).push(MaterialPageRoute(
            builder: (_) => DesktopPlayerScreen(
                  channel: channel,
                  existingPlayer: session?.$1,
                  existingController: session?.$2,
                )));
        _refocusAfterFeed();
        return;
      }

      if (ExternalPlayer.instance.wants(channel)) {
        _previewSeq++;
        await _previewChain;
        if (!mounted) return;
        if (await ExternalPlayer.instance.handOff(channel)) {

          if (mounted &&
              context.read<PlaybackService>().currentChannel == null) {
            setState(() {
              _previewGame = null;
              _previewChannel = null;
            });
          }
          _refocusAfterFeed();
          return;
        }
        if (!mounted) return;
      }
      if (game != null || keepPreview) {
        if (!await _ensurePreviewForFullScreen(channel, game)) return;
      } else {

        _previewSeq++;
        setState(() {
          _previewGame = null;
          _previewChannel = null;
        });
        await _previewChain;
        if (!mounted) return;
        await context.read<PlaybackService>().play(channel);
      }
      if (!mounted ||
          !origin.mounted ||
          (source == null && !(ModalRoute.of(origin)?.isCurrent ?? false))) {
        return;
      }
      if ((game != null || keepPreview) && _previewChannel?.id != channel.id) {
        return;
      }
      await Navigator.of(origin).push(
          PlayerPageRoute(builder: (_) => PlayerScreen(channel: channel)));
      _refocusAfterFeed();
    } finally {
      _fullScreenPending = false;
    }
  }

  void _refocusAfterFeed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_modeActive ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }

      if (_liveOpen) {
        _livePanel.currentState?.focusLast();
        return;
      }
      if (_feedVisible) {
        _focusFeed();
        return;
      }
      if (!_feedFocused) return;
      _feedFocused = false;
      _focusZone(_firstRowZone, _sections);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mode = context.watch<AppPreferences>().sportsMode;
    final channelPage = SportsChannelsScreen(

      initialPreview: _desktopSports
          ? DesktopMiniPlayer.instance.channel.value
          : (_livePreview(context.read<PlaybackService>()) != null
              ? _previewChannel
              : null),
      onGames: _closeNetworks,
      onPreview: (channel) => _setPreview(null, channel),
      onFullScreen: (channel) => _play(channel, keepPreview: true),
    );
    final sections = _sections;

    final guide = _guideLayout;
    if (_guideWas != null && _guideWas != guide) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
        final p = FocusManager.instance.primaryFocus;
        if (p == null || p.context == null || p is FocusScopeNode) {
          _focusZone(_zone, _sections);
        }
      });
    }
    _guideWas = guide;
    final playback = context.watch<PlaybackService>();
    final preview = _livePreview(playback);

    final channelOnly = _modeActive && _panelPreview(playback) != null;

    SportsGame? heroGame() => _shownPick(preview) ?? preview ?? _heroGame;
    final hasHero = (preview ?? _heroGame) != null;
    Widget heroWidget({double? playingHeight, _HeroPart? part}) =>
        ValueListenableBuilder<int>(
          valueListenable: _heroTick,
          builder: (context, _, __) {
            final pick = _shownPick(preview);
            final hero = pick ?? preview ?? _heroGame;
            if (hero == null) return const SizedBox.shrink();
            return _Hero(
              game: hero,
              service: _service,
              matches: _matches[_gameKey(hero)],
              matching: _matching,
              hideScores: _hideScores,
              playing: preview != null || channelOnly,
              showingOther: pick != null,
              touch: _touch,
              narrow: _narrow,
              playingHeight: playingHeight,
              part: part,

              onVideoTap: (_touch || _desktopSports) &&
                      _previewGame != null &&
                      _previewChannel != null
                  ? () => _play(_previewChannel!, game: _previewGame)
                  : null,
            );
          },
        );
    final header = [
      _buildLeagueBar(mode: mode),
      const SizedBox(height: 8),

      _buildModeTools(),
      const SizedBox(height: 4),
      if (hasHero && !_guideHidesHero(preview, channelOnly)) heroWidget(),
    ];

    final gamesPage = PopScope(

      canPop: !_channelsMode &&
          _mvPicks == null &&
          !_liveOpen &&
          _movingLeague == null &&
          preview == null &&
          !channelOnly &&
          (!mode || (!widget.home && _modeRailFocused)),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _channelsMode) return;
        if (_mvPicks != null) {
          _cancelMultiviewPicks();
        } else if (_liveOpen) {
          _liveBack();
        } else if (_movingLeague != null) {
          _endLeagueMove();
        } else if (_shownPick(preview) != null) {
          setState(() => _heroPick = null);
        } else if (!mode && preview != null) {
          unawaited(_setPreview(null, null));
        } else if (mode && !_modeRailFocused) {

          _modeShell.currentState?.backToMenu();
        } else if (mode && (preview != null || channelOnly)) {
          unawaited(_setPreview(null, null));
        } else if (mode && widget.home) {
          unawaited(_confirmModeExit());
        }
      },
      child: SportsScreenFrame(
          child: withTvThemeIfNeeded(
        context,
        (context) => Stack(
          children: [
            const Positioned.fill(child: SettingsGradientBackground()),

            if (_leagueFilter != null)
              Positioned.fill(
                child: Builder(builder: (context) {
                  final league = sportsLeagueById(_leagueFilter!);
                  return SportsBackdrop(
                      logoUrl: league?.logoUrl, league: league);
                }),
              ),

            Positioned.fill(
                child: RepaintBoundary(
                    child: ValueListenableBuilder<int>(
                        valueListenable: _heroTick,
                        builder: (_, __, ___) => _TeamGlow(game: heroGame())))),
            Scaffold(
              backgroundColor: Colors.transparent,
              bottomNavigationBar:
                  _touch && _movingLeague != null ? _buildTouchMoveBar() : null,
              body: SafeArea(
                child: CallbackShortcuts(
                  bindings: _movingLeague != null
                      ? {
                          const SingleActivator(LogicalKeyboardKey.arrowLeft):
                              () => _moveLeague(-1),
                          const SingleActivator(LogicalKeyboardKey.arrowRight):
                              () => _moveLeague(1),

                          const SingleActivator(LogicalKeyboardKey.arrowUp):
                              () {},
                          const SingleActivator(LogicalKeyboardKey.arrowDown):
                              () {},
                        }
                      : {
                          const SingleActivator(LogicalKeyboardKey.arrowUp):
                              () => _moveZone(-1),
                          const SingleActivator(LogicalKeyboardKey.arrowDown):
                              () => _moveZone(1),

                          const SingleActivator(
                              LogicalKeyboardKey.mediaPlayPause): _onPlayKey,
                          const SingleActivator(LogicalKeyboardKey.mediaPlay):
                              _onPlayKey,
                          const SingleActivator(LogicalKeyboardKey.mediaPause):
                              _onPlayKey,
                        },
                  child: mode
                      ? _buildSportsMode(header.first,
                          hasHero ? heroWidget : null, sections, preview,
                          channelOnly: channelOnly)
                      : _touch

                          ? SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(_narrow ? 12 : 24,
                                  _narrow ? 4 : 12, _narrow ? 12 : 24, 32),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ...header,
                                  _buildBody(sections, preview, inPage: true),
                                ],
                              ),
                            )
                          : !_railLayout
                              ? Padding(

                                  padding: EdgeInsets.fromLTRB(
                                      _narrow ? 12 : 24,
                                      _narrow ? 4 : 12,
                                      _narrow ? 12 : 24,
                                      0),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ...header,
                                      Expanded(
                                          child: RepaintBoundary(
                                              child: _buildBody(
                                                  sections, preview))),
                                    ],
                                  ),
                                )

                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _buildLeagueRail(),
                                    Expanded(
                                      child: Focus(
                                        canRequestFocus: false,
                                        skipTraversal: true,
                                        onKeyEvent: _onContentKey,
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              20, 12, 24, 0),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [

                                              ...header.skip(2),

                                              Expanded(
                                                  child: RepaintBoundary(
                                                      child: _buildBody(
                                                          sections, preview))),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                ),
              ),
            ),
          ],
        ),
      )),
    );

    return IndexedStack(index: _channelsMode ? 1 : 0, children: [
      ExcludeFocus(excluding: _channelsMode, child: gamesPage),
      if (_channelsMode) channelPage else const SizedBox.shrink(),
    ]);
  }

  void _openSportsModeSettings() {

    _previewSeq++;
    showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
              title: Text(tr('Sports Mode')),
              content: const SizedBox(width: 520, child: SportsModeToggle()),
            ));
  }

  List<String> _modeControlIds(int zone) => switch (zone) {
        0 => [
            'league:all',
            for (final l in _navigationLeagues.skip(5)) 'league:${l.id}',
            'league:edit',
            'league:scores',
            'league:mode'
          ],

        1 => [],
        2 => [
            'day:menu',
            if (_showStandingsChip) 'standings',
            'myteams',
            'networks',
            if (_showRedZone) 'redzone'
          ],
        _ => [],
      };

  bool get _guideLayout => _storage.getSportsLayout() == 'guide';

  bool _guideHidesHero(SportsGame? preview, bool channelOnly) =>
      _guideLayout && preview == null && !channelOnly;

  void _followGuideLeague() {
    if (!mounted || !_guideLayout || _movingLeague != null) return;
    String? focused;
    for (final e in _chipNodes.entries) {
      if (e.value.hasPrimaryFocus && e.key.startsWith('league:')) {
        focused = e.key.substring('league:'.length);
        break;
      }
    }
    _guideLeagueTimer?.cancel();
    if (focused == null) return;
    final id = focused == 'all' ? null : focused;
    if (id != null && sportsLeagueById(id) == null) return;
    _guideLeagueTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || _movingLeague != null) return;
      if (!(_chipNodes['league:$focused']?.hasPrimaryFocus ?? false)) return;
      if (_leagueFilter == id) return;
      _guideKey = null;
      _setLeagueFilter(id);
    });
  }

  void _rememberModeControlFocus() {
    if (!mounted || !_modeActive) return;
    for (var zone = 0; zone < _firstRowZone; zone++) {
      for (final id in _modeControlIds(zone)) {
        if (_chipNodes[id]?.hasFocus ?? false) {
          _lastModeControls[zone] = id;
          _zone = zone;
          return;
        }
      }
    }
  }

  void _focusModeNode(String id) {
    final node = _chipNode(id);
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = node.context;
      if (mounted && ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx);
      }
    });
  }

  KeyEventResult _onModeControlKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final delta = event.logicalKey == LogicalKeyboardKey.arrowLeft
        ? -1
        : event.logicalKey == LogicalKeyboardKey.arrowRight
            ? 1
            : 0;
    if (delta == 0 || _movingLeague != null) return KeyEventResult.ignored;
    final ids = _modeControlIds(_zone);
    final index = ids.indexWhere((id) => _chipNodes[id]?.hasFocus ?? false);
    if (index >= 0) {
      final target = index + delta;
      if (target < 0) {
        _leftFromContent();
      } else if (target < ids.length) {
        _focusModeNode(ids[target]);
      }
      return KeyEventResult.handled;
    }

    if (_chipNodes.values.any((node) => node.hasFocus)) {
      if (delta < 0) {
        _leftFromContent();
      } else {
        _focusZone(_zone, _sections);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openModePage(Widget page,
      {bool settings = false, bool stopPlayback = false}) async {
    if (settings) {
      final unlocked =
          await context.read<ViewerProfileService>().requireUnlock(context);
      if (!unlocked || !mounted) return;
    }

    await _setPreview(null, null);
    if (!mounted) return;

    if (stopPlayback) {
      if (_desktopSports) {
        DesktopMiniPlayer.instance.clear();
      } else {
        await context.read<PlaybackService>().stop();
      }
      if (!mounted) return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;

    if (_desktopSports) {
      DesktopMiniPlayer.instance.clear();
    } else {
      await context.read<PlaybackService>().stop();
    }
    if (mounted) _modeShell.currentState?.focusRail();
  }

  void _openGuide() {
    if (context.read<AppPreferences>().hideLiveTv) return;
    if (!_livePanelLayout) {
      GuideKey.openGuideOnNextHome();
      unawaited(_openModePage(const TvHomeScreen()));
      return;
    }
    if (!_liveOpen) setState(() => _liveOpen = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _livePanel.currentState?.openGuide());
  }

  void _leftFromContent() {
    final panel = _liveOpen ? _livePanel.currentState : null;
    if (panel != null) {
      panel.focusLast();
    } else {
      _modeShell.currentState?.focusRail();
    }
  }

  void _openLive() {
    if (context.read<AppPreferences>().hideLiveTv) return;
    if (_liveOpen) {
      _livePanel.currentState?.focusLast();
      return;
    }
    setState(() => _liveOpen = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _livePanel.currentState?.focusGroups());
  }

  void _liveBack() {
    final panel = _livePanel.currentState;
    if (!_modeRailFocused && panel != null && panel.back()) return;
    setState(() => _liveOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_modeRailFocused) {
        _modeShell.currentState?.focusRail();
      } else {
        _focusZone(_zone, _sections);
      }
    });
  }

  Channel? _panelPreview(PlaybackService playback) {
    final channel = _previewChannel;
    if (_previewGame != null || channel == null) return null;
    return _playingNow(playback)?.id == channel.id ? channel : null;
  }

  Future<void> _playLive(Channel channel, List<Channel> list) async {
    if (!_desktopSports) {
      context.read<PlaybackService>().zapList = list;
    }
    if (_previewGame != null || _previewChannel?.id != channel.id) {
      await _setPreview(null, channel);
      return;
    }
    await _play(channel, keepPreview: true);
    if (!mounted) return;
    final now = _playingNow(context.read<PlaybackService>());
    if (_previewGame == null && now != null && now.id != _previewChannel?.id) {
      setState(() => _previewChannel = now);
    }
    if (mounted && _liveOpen) _livePanel.currentState?.focusLast();
  }

  void _previewLive(Channel channel, List<Channel> list) {
    if (_previewGame == null && _previewChannel?.id == channel.id) return;
    if (!_desktopSports) {
      context.read<PlaybackService>().zapList = list;
    }
    unawaited(_setPreview(null, channel));
  }

  Future<void> _confirmModeExit() async {
    if (_exitPromptOpen) return;
    if (ProfileGate.backToSelector()) return;
    _exitPromptOpen = true;
    try {
      await AppExit.back(() async {
        final exit = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
                  title: Text(
                      tr('Exit {appName}?', {'appName': AppConstants.appName})),
                  content: Text(tr('Are you sure you want to exit {appName}?',
                      {'appName': AppConstants.appName})),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.of(dialog).pop(true),
                        child: Text(tr('Exit'))),
                    TextButton(
                        autofocus: true,
                        onPressed: () => Navigator.of(dialog).pop(false),
                        child: Text(tr('Stay'))),
                  ],
                ));
        return exit == true && mounted;
      });
    } finally {
      _exitPromptOpen = false;
    }
  }

  bool get _previewOn => _livePreview(context.read<PlaybackService>()) != null;

  bool _backToFeed(int delta, int zone) {
    if (!_modeActive ||
        !_modeBrowsing ||
        delta > 0 ||
        zone != _firstRowZone ||
        !_previewOn) {
      return false;
    }
    setState(() => _modeBrowsing = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusFeed(last: true);
    });
    return true;
  }

  List<_Section> get _feedSections => [
        for (final s in _sections)
          if (s.id == 'teams' || s.id == 'live') s
      ];

  List<SportsGame> get _feedGames =>
      [for (final s in _feedSections) ...s.games];

  List<SportsGame> get _guideGames => [for (final s in _sections) ...s.games];

  void _focusFeed({SportsGame? game, bool last = false}) {
    _zone = _firstRowZone;
    final games = _feedGames;
    if (game != null) {
      final i = games.indexWhere((g) => _gameKey(g) == _gameKey(game));
      if (i >= 0) _feedIndex = i;
    } else if (last) {
      _feedIndex = games.length - 1;
    }
    _selectFeed(_feedIndex.clamp(0, games.isEmpty ? 0 : games.length - 1));
    _feedNode.requestFocus();
  }

  int _feedItemOf(int index) {
    var item = 0;
    var seen = 0;
    for (final s in _feedSections) {
      item++;
      if (index < seen + s.games.length) return item + index - seen;
      item += s.games.length;
      seen += s.games.length;
    }
    return item;
  }

  void _selectFeed(int index) {

    _feedIndex = index;
    _heroTick.value++;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_feedScroll.hasClients) return;
      final pos = _feedScroll.position;
      final item = _feedItemOf(index);

      final top = (item - 1) * _feedRowHeight;
      final bottom = (item + 1) * _feedRowHeight;
      if (top < pos.pixels) {
        _feedScroll.jumpTo(top.clamp(0.0, pos.maxScrollExtent));
      } else if (bottom > pos.pixels + pos.viewportDimension) {
        _feedScroll.jumpTo(
            (bottom - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent));
      }
    });
  }

  Future<void> _watchFeedGame(SportsGame game) async {
    await _activateGame(game);
  }

  Future<void> _feedStats(SportsGame game) async {
    final channel = await showDialog<Channel>(
      context: context,
      builder: (_) => SwallowHeldActivate(
        child: SportsGameDetailsDialog(
          game: game,
          matches: _matches[_gameKey(game)] ?? const [],
          hideScores: _hideScores,
        ),
      ),
    );
    if (!mounted) return;
    if (channel != null) {
      await _setPreview(game, channel);
    } else {
      _feedNode.requestFocus();
    }
  }

  KeyEventResult _onFeedKey(FocusNode _, KeyEvent event) {
    final games = _feedGames;
    final key = event.logicalKey;
    final selected =
        games.isEmpty ? null : games[_feedIndex.clamp(0, games.length - 1)];
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {

      if (event is KeyDownEvent) {
        _feedSelectDown = true;
        _feedHoldFired = false;
        _feedHeld
          ..reset()
          ..start();
      } else if (event is KeyRepeatEvent) {
        if (_feedSelectDown &&
            !_feedHoldFired &&
            _feedHeld.elapsed >= const Duration(milliseconds: 550)) {
          _feedHoldFired = true;
          if (selected != null) unawaited(_feedStats(selected));
        }
      } else if (event is KeyUpEvent) {
        final tap = _feedSelectDown && !_feedHoldFired;
        _feedSelectDown = false;
        _feedHeld.stop();
        if (tap && selected != null) unawaited(_watchFeedGame(selected));
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent && selected != null) {
        if (_isPreviewing(selected)) {
          unawaited(_setPreview(null, null));
        } else {
          unawaited(_watchFeedGame(selected));
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_feedIndex > 0) {
        _selectFeed(_feedIndex - 1);
      } else {
        _focusZone(2, _sections);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_feedIndex < games.length - 1) {
        _selectFeed(_feedIndex + 1);
      } else if (_sections.isNotEmpty) {
        _browseCards();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _leftFromContent();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowRight) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  double get _guideTextScale =>
      (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.6);

  bool _guideCompact(double width) => width < 640;

  double _guideRowExtent(bool compact) =>
      (compact ? 70.0 : 54.0) * _guideTextScale;
  double get _guideHeaderExtent => 30.0 * _guideTextScale;
  double get _guideLeagueExtent => 28.0 * _guideTextScale;
  static const _guideTopPad = 6.0;

  bool _guideLeagueLines(bool compact) => compact && _leagueFilter == null;

  static bool _leagueLineBefore(List<SportsGame> games, int i) =>
      i == 0 || games[i].league.id != games[i - 1].league.id;

  SportsGame? get _guideGame {
    final games = _guideGames;
    if (games.isEmpty) return null;
    return games.where((g) => _gameKey(g) == _guideKey).firstOrNull ??
        games.first;
  }

  void _focusGuide([String? key]) {
    final games = _guideGames;
    if (games.isEmpty) return;
    bool known(String? k) => k != null && games.any((g) => _gameKey(g) == k);
    final target = known(key)
        ? key!
        : known(_guideKey)
            ? _guideKey!
            : _gameKey(games.first);
    _selectGuide(target);
    _guideNode.requestFocus();
  }

  void _selectGuide(String key) {
    final sections = _sections;
    final r =
        sections.indexWhere((s) => s.games.any((g) => _gameKey(g) == key));
    if (r < 0) return;
    final game = sections[r].games.firstWhere((g) => _gameKey(g) == key);
    _zone = _firstRowZone + r;
    _lastCardInRow[sections[r].id] = key;

    _guideKey = key;
    _heroTick.value++;
    if (_heroGame != game || _heroPick != null) _focusGame(game);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_guideScroll.hasClients) {
        _guideKeepVisible(sections, key);
      } else {

        final ctx = _guideRowKeys[key]?.currentContext;
        if (ctx != null && ctx.mounted && !_touch) {
          Scrollable.ensureVisible(ctx,
              duration: Duration.zero, alignment: 0.3);
        }
      }
    });
  }

  void _guideKeepVisible(List<_Section> sections, String key) {
    final pos = _guideScroll.position;
    final row = _guideRowExtent(_guideIsCompact);
    final lines = _guideLeagueLines(_guideIsCompact);
    var offset = _guideTopPad;
    double? top;
    for (final s in sections) {
      final headerTop = offset;
      offset += _guideHeaderExtent;
      for (final (i, g) in s.games.indexed) {
        final lineTop = offset;
        if (lines && _leagueLineBefore(s.games, i)) {
          offset += _guideLeagueExtent;
        }
        if (_gameKey(g) == key) {

          top = i == 0 ? headerTop : lineTop;
          break;
        }
        offset += row;
      }
      if (top != null) break;
    }
    if (top == null) return;
    final bottom = offset + row;
    if (top < pos.pixels) {
      _guideScroll.jumpTo(top.clamp(0.0, pos.maxScrollExtent));
    } else if (bottom > pos.pixels + pos.viewportDimension) {
      _guideScroll.jumpTo(
          (bottom - pos.viewportDimension + 8).clamp(0.0, pos.maxScrollExtent));
    }
  }

  void _guideTap(SportsGame game) {
    if (_mvPicks != null) {
      _toggleMultiviewPick(game);
    } else {
      unawaited(_activateGame(game));
    }
  }

  void _guideHold(SportsGame game) {
    if (_mvPicks != null) {
      unawaited(_openMultiviewPicks());
    } else {
      unawaited(_openGame(game));
    }
  }

  KeyEventResult _onGuideKey(FocusNode _, KeyEvent event) {
    final games = _guideGames;
    final selected = _guideGame;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {

      void fireHold() {
        if (_guideHoldFired || !_guideSelectDown) return;
        _guideHoldFired = true;
        if (selected != null) _guideHold(selected);
      }

      if (event is KeyDownEvent) {
        _guideSelectDown = true;
        _guideHoldFired = false;
        _guideRepeatSeen = false;
        _guideTimerElapsed = false;
        _guideHoldTimer?.cancel();
        _guideHoldTimer = Timer(const Duration(milliseconds: 550), () {
          _guideTimerElapsed = true;
          if (_guideRepeatSeen) fireHold();
        });
      } else if (event is KeyRepeatEvent) {
        if (_guideSelectDown) {
          _guideRepeatSeen = true;
          if (_guideTimerElapsed) fireHold();
        }
      } else if (event is KeyUpEvent) {
        _guideHoldTimer?.cancel();
        final tap = _guideSelectDown && !_guideHoldFired;
        _guideSelectDown = false;
        if (tap && selected != null) _guideTap(selected);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_movingLeague != null) return KeyEventResult.ignored;
    final i = selected == null
        ? -1
        : games.indexWhere((g) => _gameKey(g) == _gameKey(selected));
    if (key == LogicalKeyboardKey.arrowUp) {
      if (i > 0) {
        _selectGuide(_gameKey(games[i - 1]));
      } else if (!_backToFeed(-1, _firstRowZone)) {
        _focusZone(2, _sections);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (i >= 0 && i < games.length - 1) _selectGuide(_gameKey(games[i + 1]));
      return KeyEventResult.handled;
    }

    final pageUp =
        key == LogicalKeyboardKey.channelUp || key == LogicalKeyboardKey.pageUp;
    final pageDown = key == LogicalKeyboardKey.channelDown ||
        key == LogicalKeyboardKey.pageDown;
    if ((pageUp || pageDown) && i >= 0) {
      final t = (i + (pageUp ? -6 : 6)).clamp(0, games.length - 1);
      _selectGuide(_gameKey(games[t]));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (_modeActive) {
        _leftFromContent();
      } else if (_railLayout) {
        _focusRail();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  Widget _buildGuide(List<_Section> sections, SportsGame? preview,
      {bool inPage = false}) {
    return LayoutBuilder(builder: (context, constraints) {
      final compact = _guideCompact(constraints.maxWidth);
      _guideIsCompact = compact;
      final rowExtent = _guideRowExtent(compact);

      final allKeys = [
        for (final s in sections)
          for (final g in s.games) _gameKey(g)
      ];
      final keySet = allKeys.toSet();
      final firstKey = allKeys.firstOrNull;
      Widget header(_Section s) => SizedBox(
            height: _guideHeaderExtent,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: s.label.toUpperCase(),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w800)),
                    TextSpan(
                        text: '   ${s.games.length}',
                        style: const TextStyle(color: Colors.white54)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
          );
      Widget row(SportsGame g) {
        final key = _gameKey(g);
        return SizedBox(
          key: _guideRowKeys[key] ??= GlobalKey(),
          height: rowExtent,
          child: ListenableBuilder(
            listenable: _guideRepaint,
            builder: (context, _) => _GuideRow(
              key: ValueKey('guide-row-$key'),
              game: g,
              compact: compact,
              match: _matches[key]?.firstOrNull,
              matching: _matching,
              hideScores: _hideScores,
              starred: _follows.involves(g),
              previewing: preview != null && _gameKey(preview) == key,
              selected: _guideNode.hasFocus &&
                  key == (keySet.contains(_guideKey) ? _guideKey : firstKey),
              checked: _mvPicks == null || g.state != GameState.live
                  ? null
                  : _mvPicks!.contains(key),
              onTap: () {
                _selectGuide(key);
                _guideNode.requestFocus();
                _guideTap(g);
              },
              onLongPress: () {
                _selectGuide(key);
                _guideHold(g);
              },
            ),
          ),
        );
      }

      Widget leagueLine(SportsLeague l, String id) => SizedBox(
            key: ValueKey('guide-league-$id'),
            height: _guideLeagueExtent,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 2),
              child: Row(children: [
                SportsLogo(url: l.logoUrl, size: 14, fallback: l.shortName),
                const SizedBox(width: 6),
                Text(l.shortName.toUpperCase(),
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70)),
                const SizedBox(width: 10),
                const Expanded(
                    child: Divider(height: 1, color: Colors.white24)),
              ]),
            ),
          );
      final lines = _guideLeagueLines(compact);
      final items = <Object>[
        for (final s in sections) ...[
          s,
          for (final (i, g) in s.games.indexed) ...[
            if (lines && _leagueLineBefore(s.games, i))
              (league: g.league, id: '${s.id}-$i'),
            g,
          ],
        ]
      ];
      Widget build(Object item) => switch (item) {
            _Section s => header(s),
            (league: SportsLeague l, id: String id) => leagueLine(l, id),
            _ => row(item as SportsGame),
          };
      final list = inPage
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: _guideTopPad),
                for (final item in items) build(item),
              ],
            )
          : ListView.builder(
              key: const ValueKey('sports-guide'),
              controller: _guideScroll,
              padding: const EdgeInsets.only(top: _guideTopPad, bottom: 24),
              itemCount: items.length,
              itemBuilder: (context, i) => build(items[i]),
            );
      return Focus(
        focusNode: _guideNode,
        onKeyEvent: _onGuideKey,
        onFocusChange: (focused) {
          if (focused && _guideKey == null) {
            final first = _guideGames.firstOrNull;
            if (first != null) _selectGuide(_gameKey(first));
          }
        },
        child: inPage
            ? list
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: list),
                  if (!_touch)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                      child: _KeyHintText(
                          tr(
                              'OK: watch  ·  OK again: full screen  ·  Hold OK: game menu'),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white54)),
                    ),
                ],
              ),
      );
    });
  }

  void _browseCards() {
    setState(() => _modeBrowsing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusZone(_firstRowZone, _sections);
    });
  }

  Widget _buildFeed(List<_Section> sections) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Object>[
      for (final s in sections) ...[s, ...s.games]
    ];
    var gameIndex = -1;
    final indexOf = <int, int>{};
    for (final (i, item) in items.indexed) {
      if (item is SportsGame) indexOf[i] = ++gameIndex;
    }
    return Focus(
      focusNode: _feedNode,
      onKeyEvent: _onFeedKey,
      onFocusChange: (focused) {
        _feedFocused = focused;
        if (mounted) setState(() {});
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                        tr('No games from your leagues are live right now.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70)))
                : ListView.builder(
                    key: const ValueKey('sports-mode-feed'),
                    controller: _feedScroll,
                    itemCount: items.length,
                    itemExtent: _feedRowHeight,
                    itemBuilder: (context, i) {
                      final item = items[i];
                      if (item is _Section) {
                        return Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                            child: Text('${item.label}  ${item.games.length}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white)),
                          ),
                        );
                      }
                      final game = item as SportsGame;
                      final index = indexOf[i]!;
                      return ListenableBuilder(
                          listenable: _feedRepaint,
                          builder: (context, _) => _FeedRow(
                                key: ValueKey('feed-${_gameKey(game)}'),
                                game: game,
                                channel: _isPreviewing(game)
                                    ? _previewChannel
                                    : _matches[_gameKey(game)]
                                        ?.firstOrNull
                                        ?.channel,
                                selected:
                                    index == _feedIndex && _feedNode.hasFocus,
                                watching: _isPreviewing(game),
                                starred: _follows.involves(game),
                                hideScores: _hideScores,
                                accent: scheme.primary,
                                onTap: () {
                                  _feedIndex = index;
                                  _feedNode.requestFocus();
                                  unawaited(_watchFeedGame(game));
                                },
                                onLongPress: () {
                                  _feedIndex = index;
                                  unawaited(_feedStats(game));
                                },
                              ));
                    },
                  ),
          ),
          GestureDetector(
            onTap: items.isEmpty ? null : _browseCards,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
              child: _KeyHintText(
                  tr('OK: watch  ·  OK again: full screen  ·  Hold OK: stats  ·  ▼ all games'),
                  style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSportsMode(
      Widget leagueBar,
      Widget Function({double? playingHeight, _HeroPart? part})? hero,
      List<_Section> sections,
      SportsGame? preview,
      {bool channelOnly = false}) {
    final prefs = context.watch<AppPreferences>();
    final scrollPage =
        _touch || _narrow || MediaQuery.sizeOf(context).height < 500;
    if (scrollPage) _feedVisible = false;
    _livePanelLayout = !scrollPage;
    SportsModeRailEntry app(String id, String label, IconData icon, Widget page,
            {bool settings = false, bool stopPlayback = false}) =>
        SportsModeRailEntry(
          id: id,
          label: label,
          icon: icon,
          focusNode: _chipNode('mode:$id'),
          enabled: _movingLeague == null,
          onTap: () => _openModePage(page,
              settings: settings, stopPlayback: stopPlayback),
        );
    return SportsModeShell(
      key: _modeShell,

      collapse: !scrollPage,
      moving: _movingLeague != null,
      onMove: _moveLeague,
      topCount: 1 + (prefs.homeHidden ? 0 : 1) + (prefs.hideMultiview ? 0 : 1),
      leagueCount: _navigationLeagues.take(5).length,
      entries: [

        if (!prefs.homeHidden)
          app('home', tr('Home'), Icons.home_outlined, const HomeScreen()),
        app('search', tr('Search'), Icons.search,
            const SearchScreen(initialScope: 'TV')),
        if (!prefs.hideMultiview)
          app(
              'multiview',
              tr('Multiview'),
              Icons.grid_view,
              _desktopSports
                  ? const DesktopMultiviewScreen()
                  : const MultiviewScreen(),
              stopPlayback: true),
        for (final league in _navigationLeagues.take(5))
          SportsModeRailEntry(
            id: 'league:${league.id}',
            label: league.shortName,
            focusNode: _chipNode('league:${league.id}'),
            logoUrl: league.logoUrl,
            selected: _leagueFilter == league.id,
            enabled: _movingLeague == null || _movingLeague == league.id,
            moving: _movingLeague == league.id,
            onTap: () => _tapLeague(league.id),
            onHold: () => _startLeagueMove(league.id),
          ),

        if (!prefs.hideLiveTv)
          scrollPage
              ? app('tv', tr('Live TV'), Icons.live_tv, const TvHomeScreen())
              : SportsModeRailEntry(
                  id: 'tv',
                  label: tr('Live TV'),
                  icon: Icons.live_tv,
                  focusNode: _chipNode('mode:tv'),
                  enabled: _movingLeague == null,
                  selected: _liveOpen,
                  onTap: _openLive),
        if (!prefs.hideMovies)
          app('movies', tr('Movies'), Icons.movie_outlined,
              const TvHomeScreen(initialTab: 'Movies')),
        if (!prefs.hideShows)
          app('series', tr('TV Shows'), Icons.video_library_outlined,
              const TvHomeScreen(initialTab: 'TV Shows')),

        if (!prefs.isTabHidden(AppPreferences.favouritesTab))
          app('favourites_tab', tr('Favourites'), Icons.star_outline,
              const TvHomeScreen(initialTab: AppPreferences.favouritesTab)),
        if (!prefs.hideArchive)
          app('hub', tr('Media Hub'), Icons.explore_outlined,
              const ArchiveScreen()),
        if (!_desktopSports && !prefs.hideRecordings)
          app('recordings', tr('Recordings'), Icons.fiber_manual_record,
              const RecordingsScreen()),
        if (!prefs.hideProfiles)
          app('profiles', tr('Profiles'), Icons.people_outline,
              const ProfilesScreen()),
        app('settings', tr('Settings'), Icons.settings_outlined,
            const SettingsMenuScreen(),
            settings: true),
        SportsModeRailEntry(
            id: 'mode',
            label: tr('Sports Mode'),
            icon: Icons.sports,
            focusNode: _chipNode('mode:toggle'),
            enabled: _movingLeague == null,
            selected: true,
            onTap: _openSportsModeSettings),

        if (!isIosTarget)
          SportsModeRailEntry(
              id: 'exit',
              label: tr('Exit {appName}', {'appName': AppConstants.appName}),
              icon: Icons.power_settings_new,
              focusNode: _chipNode('mode:exit'),
              enabled: _movingLeague == null,
              onTap: () => unawaited(AppExit.full())),
      ],
      onEnterContent: () => _liveOpen
          ? _livePanel.currentState?.focusLast()
          : _feedVisible
              ? _focusFeed()
              : _focusZone(_zone, sections),
      live: _liveOpen && !scrollPage
          ? SportsModeLivePanel(
              key: _livePanel,
              onPlay: _playLive,
              onHighlight: _previewLive,
              onLeft: () => _modeShell.currentState?.focusRail(),
              onRight: () =>
                  _feedVisible ? _focusFeed() : _focusZone(_zone, sections),
              onOpenFull: () => _openModePage(const TvHomeScreen()))
          : null,
      onRailFocusChanged: (value) {
        if (mounted && value != _modeRailFocused) {
          setState(() => _modeRailFocused = value);
        }
      },
      bar: Focus(
          canRequestFocus: false,
          onKeyEvent: _onModeControlKey,
          child: leagueBar),
      content: Focus(
        canRequestFocus: false,
        onKeyEvent: _onModeControlKey,
        child: scrollPage
            ? SingleChildScrollView(
                key: const ValueKey('sports-mode-content'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      _buildModeTools(),
                      const SizedBox(height: 6),
                      if (hero != null &&
                          !_guideHidesHero(preview, channelOnly))
                        hero(),
                      _buildBody(sections, preview, inPage: true),
                    ]),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LayoutBuilder(builder: (context, constraints) {
                  const tools = 50.0;
                  _feedVisible = hero != null &&
                      (preview != null || channelOnly) &&
                      !_modeBrowsing;
                  if (_feedVisible && _previewFeedFocusSeq == _previewSeq) {
                    final seq = _previewSeq;
                    _previewFeedFocusSeq = null;

                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted ||
                          seq != _previewSeq ||
                          !_feedVisible ||
                          !(ModalRoute.of(context)?.isCurrent ?? false)) {
                        return;
                      }
                      _focusFeed(game: preview);
                    });
                  }

                  if (channelOnly && hero == null) {
                    final height = math
                        .min(
                            (constraints.maxWidth - _GameCard.width - 56) *
                                9 /
                                16,
                            constraints.maxHeight - tools - 32)
                        .clamp(_Hero.height - 8, 600.0);
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          _buildModeTools(),
                          const SizedBox(height: 6),
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: _buildBody(sections, preview)),
                                const SizedBox(width: 16),
                                _HeroVideo(
                                    key: const ValueKey('sports-mode-player'),
                                    width: height * 16 / 9,
                                    height: height),
                              ],
                            ),
                          ),
                        ]);
                  }
                  if (!_feedVisible) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          _buildModeTools(),
                          const SizedBox(height: 6),
                          if (hero != null &&
                              !_guideHidesHero(preview, channelOnly))
                            hero(),
                          Expanded(child: _buildBody(sections, preview)),
                        ]);
                  }

                  final videoHeight = math
                      .min(
                          (constraints.maxWidth - _GameCard.width - 56) *
                              9 /
                              16,
                          constraints.maxHeight - tools - 32)
                      .clamp(_Hero.height - 8, 600.0);
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        _buildModeTools(),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _buildFeed(_feedSections)),
                              const SizedBox(width: 16),
                              hero!(
                                  part: _HeroPart.video,
                                  playingHeight: videoHeight + 8),
                            ],
                          ),
                        ),
                      ]);
                }),
              ),
      ),
    );
  }

  List<Widget> _leagueControls({bool mode = false}) => [

        HoldToActivate(
          key: const ValueKey('league:all'),
          onTap: mode ? _openLeagueMenu : () => _setLeagueFilter(null),
          onHold: _movingLeague == null ? _openLeagueMenu : null,
          child: SportsChip(
            focusNode: _chipNode('league:all'),
            enabled: _movingLeague == null,
            label: tr('All'),
            dropdown: mode,
            selected: _leagueFilter == null,
            onFocus: () => _zone = 0,
            onTap: mode ? _openLeagueMenu : () => _setLeagueFilter(null),
          ),
        ),
        for (final l in _navigationLeagues.skip(mode ? 5 : 0))
          HoldToActivate(

            key: ValueKey('league:${l.id}'),
            onTap: () => _tapLeague(l.id),
            onHold: () => _startLeagueMove(l.id),
            child: SportsChip(
              focusNode: _chipNode('league:${l.id}'),
              enabled: _movingLeague == null || _movingLeague == l.id,
              label: l.shortName,
              logoUrl: l.logoUrl,
              selected: _leagueFilter == l.id,
              moving: _movingLeague == l.id,
              onFocus: () => _zone = 0,
              onTap: () => _tapLeague(l.id),
            ),
          ),
        SportsChip(
          key: const ValueKey('league:edit'),
          focusNode: _chipNode('league:edit'),
          enabled: _movingLeague == null,
          label: tr('Edit leagues'),
          icon: Icons.tune,
          selected: false,
          onFocus: () => _zone = 0,
          onTap: _editLeagues,
        ),
        SportsChip(
          key: const ValueKey('league:scores'),
          focusNode: _chipNode('league:scores'),
          enabled: _movingLeague == null,
          label: _hideScores ? tr('Scores hidden') : tr('Scores shown'),
          icon: _hideScores ? Icons.visibility_off : Icons.visibility,
          selected: false,
          onFocus: () => _zone = 0,
          onTap: _toggleScores,
        ),
        SportsChip(
          key: const ValueKey('league:mode'),
          focusNode: _chipNode('league:mode'),
          enabled: _movingLeague == null,
          label: tr('Sports Mode'),
          icon: Icons.sports,
          selected: _modeActive,
          onFocus: () => _zone = 0,
          onTap: _openSportsModeSettings,
        ),
      ];

  Widget _buildLeagueBar({bool mode = false}) {
    if (mode) {
      return SizedBox(
          height: 40,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: _leagueControls(mode: true)),
          ));
    }
    final text = Theme.of(context).textTheme;

    final title = Flexible(
      child: Text(AppConstants.sportsTabName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (_narrow ? text.titleLarge : text.headlineSmall)
              ?.copyWith(fontWeight: FontWeight.w800)),
    );

    final leagues = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: _leagueControls(mode: mode)),
    );
    if (_narrow) {

      return SizedBox(
        height: 44,
        child: Row(children: [
          const SportsBackButton(),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                SportsTrakName(
                    style: (text.titleLarge ?? const TextStyle())
                        .copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 12),
                ..._leagueControls(mode: mode),
              ]),
            ),
          ),
        ]),
      );
    }
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SportsBackButton(),
          title,
          const SizedBox(width: 16),
          Expanded(child: leagues),
        ],
      ),
    );
  }

  String _dayLabel(int offset) {
    if (offset == -1) return tr('Yesterday');
    if (offset == 0) return tr('Today');
    if (offset == 1) return tr('Tomorrow');
    final n = DateTime.now();
    return DateFormat(offset < -1 || offset > 6 ? 'EEE d MMM' : 'EEE d')
        .format(DateTime(n.year, n.month, n.day + offset));
  }

  Future<void> _openDayMenu() async {
    final node = _chipNode('day:menu');
    final picked = await showRollDownMenu<int>(
      context,
      anchor: rollDownAnchorOf(node.context),
      centered: false,
      width: 260,
      title: tr('Day'),
      items: [
        for (final o in [
          for (var o = -1; o <= 6; o++) o,
          if (_dayOffset < -1 || _dayOffset > 6) _dayOffset,
        ])
          RollDownMenuItem(
            value: o,
            icon: o == 0 ? Icons.today : Icons.event,
            label: _dayLabel(o),
            selected: o == _dayOffset,
          ),
      ],
    );
    if (!mounted) return;
    if (picked != null) _setDay(picked);
    node.requestFocus();
  }

  Widget _buildModeTools() {
    final live = _games.where((g) => g.state == GameState.live).length;

    return Row(children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_dayOffset == 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: _LiveCount(count: live),
                  ),
                SportsChip(
                  focusNode: _chipNode('day:menu'),
                  label: _dayLabel(_dayOffset),
                  icon: Icons.calendar_month,
                  dropdown: true,
                  selected: false,
                  compact: true,
                  onFocus: () => _zone = 2,
                  onTap: _openDayMenu,
                ),
                ..._toolChips(),
              ],
            ),
          ),
        ),
      ),
      const _SportsClock(),
    ]);
  }

  bool get _showStandingsChip =>
      sportsLeagueById(_leagueFilter ?? '')?.hasStandings ?? true;

  List<Widget> _toolChips() {
    final league = sportsLeagueById(_leagueFilter ?? '');
    return [
      if (_showStandingsChip)
        SportsChip(
          focusNode: _chipNode('standings'),
          label: league == null
              ? tr('Standings')
              : league.kind == SportsKind.racing
                  ? tr('{name} championship', {'name': league.name})
                  : tr('{name} standings', {'name': league.name}),
          icon: Icons.leaderboard,
          selected: false,
          compact: true,
          onFocus: () => _zone = 2,
          onTap: _openStandings,
        ),
      SportsChip(
        focusNode: _chipNode('myteams'),
        label: tr('My Teams'),
        icon: Icons.star,
        selected: false,
        compact: true,
        onFocus: () => _zone = 2,
        onTap: _openMyTeams,
      ),

      if (!kAppStoreBinary)
        SportsChip(
          focusNode: _chipNode('highlights'),
          label: tr('Highlights'),
          icon: Icons.smart_display_outlined,
          selected: false,
          compact: true,
          onFocus: () => _zone = 2,
          onTap: _openHighlights,
        ),

      SportsChip(
        focusNode: _chipNode('networks'),
        label: tr('Networks'),
        icon: Icons.live_tv,
        selected: false,
        compact: true,
        onFocus: () => _zone = 2,
        onTap: _openNetworks,
      ),
      if (_showRedZone)
        RedZonePill(
          focusNode: _chipNode('redzone'),
          onFocus: () => _zone = 2,
          onTap: () => _play(_redZone!),
          onHold: _chooseRedZone,
        ),
    ];
  }

  Widget _buildBody(List<_Section> sections, SportsGame? preview,
      {bool inPage = false}) {
    if (inPage && (sections.isEmpty || (_loading && _games.isEmpty))) {
      return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 280),
          child: _buildBody(sections, preview, inPage: false));
    }
    if (_guideLayout && sections.isNotEmpty && !(_loading && _games.isEmpty)) {
      return _buildGuide(sections, preview, inPage: inPage);
    }
    if (inPage) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, s) in sections.indexed)
              _buildSection(s, preview, _firstRowZone + i),
          ],
        ),
      );
    }
    if (_loading && _games.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (sections.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_error != null ? Icons.cloud_off : Icons.event_busy,
                size: 44, color: Colors.white38),
            const SizedBox(height: 10),
            Text(_error ?? tr('No games on this day for your leagues'),
                style: const TextStyle(color: Colors.white70, fontSize: 16)),
            if (_error == null && _nextGame != null) ...[
              const SizedBox(height: 14),
              SportsChip(
                focusNode: _chipNode('nextgame'),
                label: tr('Next game: {date}', {
                  'date': DateFormat('EEE d MMM').format(_nextGame!),
                }),
                icon: Icons.event,
                selected: false,
                onFocus: () => _zone = _firstRowZone,
                onTap: _jumpToNextGame,
              ),
            ] else if (_error == null && _nextGameLooked) ...[
              const SizedBox(height: 4),
              Text(tr('No upcoming games listed yet for this league.'),
                  style: const TextStyle(color: Colors.white38, fontSize: 13)),
            ] else if (_error == null) ...[
              const SizedBox(height: 4),
              Text(tr('Try another day, or add leagues with Edit leagues.'),
                  style: const TextStyle(color: Colors.white38, fontSize: 13)),
            ],
          ],
        ),
      );
    }
    if (_modeActive) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: _buildBody(sections, preview, inPage: true),
      );
    }

    return ClipRect(
      clipper: _PageClipper(_zoomRoom(context) + 4),
      child: SingleChildScrollView(
        clipBehavior: Clip.none,
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, s) in sections.indexed)
              _buildSection(s, preview, _firstRowZone + i),
          ],
        ),
      ),
    );
  }

  static bool _cardBuilt(FocusNode node) => node.context?.mounted ?? false;

  int _cardFocusSeq = 0;

  void _focusRowCard(_Section section, String key) {
    final index = section.games.indexWhere((game) => _gameKey(game) == key);
    if (index < 0) return;
    final seq = ++_cardFocusSeq;
    final from = FocusManager.instance.primaryFocus;
    void focus(int tries) {
      if (!mounted || seq != _cardFocusSeq) return;

      final now = FocusManager.instance.primaryFocus;
      if (tries > 0 && now != from && now != null && now is! FocusScopeNode) {
        return;
      }
      var target = key;
      if (!_cardBuilt(_cardNode(target))) {
        if (tries < 2) {

          _jumpRowTo(section, index);
          WidgetsBinding.instance
            ..addPostFrameCallback((_) => focus(tries + 1))
            ..scheduleFrame();
          return;
        }
        final near = _nearestBuiltCard(section, index);
        if (near == null) return;
        target = near;
      }
      final node = _cardNode(target);
      final ctx = node.context!;
      node.requestFocus();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ctx.mounted) return;
        var reveal = ctx;
        ctx.visitAncestorElements((e) {
          if (e.widget.key == ValueKey('card-$target')) {
            reveal = e;
            return false;
          }
          return true;
        });
        _revealInRow(reveal);
      });
    }

    focus(0);
  }

  void _jumpRowTo(_Section section, int index) {
    final positions = _rowScrolls[section.id]?.positions;
    if (positions == null || positions.length != 1) return;
    final position = positions.single;
    final games = section.games;
    final mixed = _leagueFilter == null &&
        games.any((game) => game.league.id != games.first.league.id);
    double divider(int i) =>
        mixed && (i == 0 || games[i - 1].league.id != games[i].league.id)
            ? 64
            : 0;
    var extent = _GameCard.widthOf(context) + 12;
    var known = -1;
    var left = 0.0;
    for (var d = 0; d < games.length && known < 0; d++) {
      for (final i in {index - d, index + d}) {
        if (i < 0 || i >= games.length) continue;
        final card = _cardElement(games[i]);
        final box = card?.findRenderObject();
        final view = card == null
            ? null
            : Scrollable.maybeOf(card)?.context.findRenderObject();
        if (box is! RenderBox ||
            view is! RenderBox ||
            !box.attached ||
            !view.attached ||
            !box.hasSize) {
          continue;
        }
        known = i;
        left =
            position.pixels + box.localToGlobal(Offset.zero, ancestor: view).dx;
        extent = box.size.width;
        break;
      }
    }
    var offset = left;
    if (known < 0) {

      offset = index * extent;
      for (var i = 0; i <= index; i++) {
        offset += divider(i);
      }
    } else if (index > known) {
      for (var i = known + 1; i <= index; i++) {
        offset += extent + divider(i);
      }
    } else {
      for (var i = index + 1; i <= known; i++) {
        offset -= extent + divider(i);
      }
    }
    position.jumpTo(
        offset.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  Element? _cardElement(SportsGame game) {
    final key = _gameKey(game);
    final ctx = _cardNodes[key]?.context;
    if (ctx == null || !ctx.mounted) return null;
    Element? card;
    ctx.visitAncestorElements((e) {
      if (e.widget.key == ValueKey('card-$key')) {
        card = e;
        return false;
      }
      return true;
    });
    return card;
  }

  String? _nearestBuiltCard(_Section section, int index) {
    for (var d = 1; d < section.games.length; d++) {
      for (final i in [index - d, index + d]) {
        if (i < 0 || i >= section.games.length) continue;
        final key = _gameKey(section.games[i]);
        final node = _cardNodes[key];
        if (node != null && _cardBuilt(node)) return key;
      }
    }
    return null;
  }

  static void _revealInRow(BuildContext card) {
    final scrollable = Scrollable.maybeOf(card);
    final box = card.findRenderObject();
    final view = scrollable?.context.findRenderObject();
    if (scrollable == null ||
        box is! RenderBox ||
        view is! RenderBox ||
        !box.attached ||
        !view.attached) {
      return;
    }
    const margin = 20.0;
    final left = box.localToGlobal(Offset.zero, ancestor: view).dx;
    final right = left + box.size.width;
    final position = scrollable.position;
    final double to;
    if (left < margin) {
      to = position.pixels + left - margin;
    } else if (right > view.size.width - margin) {
      to = position.pixels + right - (view.size.width - margin);
    } else {
      return;
    }
    position
        .jumpTo(to.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  KeyEventResult _onRowKey(_Section s, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final delta = event.logicalKey == LogicalKeyboardKey.arrowRight
        ? 1
        : event.logicalKey == LogicalKeyboardKey.arrowLeft
            ? -1
            : 0;
    if (delta == 0 || _movingLeague != null) return KeyEventResult.ignored;
    final i =
        s.games.indexWhere((g) => _cardNodes[_gameKey(g)]?.hasFocus ?? false);
    if (i < 0) return KeyEventResult.ignored;
    final target = i + delta;

    if (target < 0 || target >= s.games.length) {
      if (target < 0 && _modeActive) _leftFromContent();
      if (target < 0 && _railLayout) _focusRail();
      return KeyEventResult.handled;
    }
    if (_modeActive) {
      _focusRowCard(s, _gameKey(s.games[target]));
      return KeyEventResult.handled;
    }
    final node = _cardNode(_gameKey(s.games[target]));
    void focus() {
      final ctx = node.context;
      if (ctx == null || !ctx.mounted) return;
      node.requestFocus();

      Scrollable.ensureVisible(ctx,
          alignmentPolicy: delta > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }

    if (_cardBuilt(node)) {
      focus();
    } else {
      final c = _rowScrolls[s.id];
      if (c != null && c.hasClients) {
        final p = c.position;
        c.jumpTo((p.pixels + delta * (_GameCard.widthOf(context) + 12))
            .clamp(p.minScrollExtent, p.maxScrollExtent));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focus();
      });
    }
    return KeyEventResult.handled;
  }

  Widget _buildSection(_Section s, SportsGame? preview, int zoneIndex) {

    final cardHeight = _GameCard.height *
        (MediaQuery.textScalerOf(context).scale(14) / 14)
            .clamp(1.0, double.infinity);
    final cardScale = _GameCard.scaleOf(context);
    final rowKey = _rowKeys[s.id] ??= GlobalKey();
    return Padding(
      key: rowKey,
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                  child: Text(s.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white))),
              const SizedBox(width: 8),
              Text('${s.games.length}',
                  style: const TextStyle(fontSize: 15, color: Colors.white54)),
              if (s.id == 'live' && _mvPicks != null) ...[
                const SizedBox(width: 14),
                SportsChip(
                  focusNode: _chipNode(_mvOpenId),
                  label: tr('Open Multiview ({n})', {'n': _mvPicks!.length}),
                  icon: Icons.grid_view,
                  compact: true,
                  selected: true,
                  onFocus: () => _zone = zoneIndex,
                  onTap: () => unawaited(_openMultiviewPicks()),
                ),
                const SizedBox(width: 8),
                SportsChip(
                  focusNode: _chipNode('mvcancel'),
                  label: tr('Cancel'),
                  icon: Icons.close,
                  compact: true,
                  selected: false,
                  onFocus: () => _zone = zoneIndex,
                  onTap: _cancelMultiviewPicks,
                ),
              ] else if (s.id == 'live' && _showLiveAll) ...[
                const SizedBox(width: 14),
                SportsChip(
                  focusNode: _chipNode(_liveAllId),
                  label: tr('See all'),
                  icon: Icons.grid_view,
                  compact: true,
                  selected: false,
                  onFocus: () {
                    _zone = zoneIndex;
                  },
                  onTap: _openLiveList,
                ),
              ] else if (_headerChipId(s) case final id?) ...[
                const SizedBox(width: 14),
                SportsChip(
                  focusNode: _chipNode(id),
                  label: tr('See all'),
                  icon: Icons.grid_view,
                  compact: true,
                  selected: false,
                  onFocus: () => _zone = zoneIndex,
                  onTap: () => _openSectionGrid(s),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: cardHeight * cardScale + 18 + _HoldHint.height,
            child: SportsRowArrows(
              controller: _rowScrolls[s.id] ??= ScrollController(),
              arrowAreaHeight: cardHeight * cardScale,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) => _onRowKey(s, event),

                child: ClipRect(
                  clipper: _RowSideClipper(_zoomRoom(context) + 4),
                  child: ListView(
                    controller: _rowScrolls[s.id],
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,

                    padding: _modeActive
                        ? EdgeInsets.symmetric(horizontal: _zoomRoom(context))
                        : null,
                    children: [
                      for (final (k, g) in s.games.indexed) ...[

                        if (_leagueFilter == null &&
                            s.games.any((x) => x.league.id != g.league.id) &&
                            (k == 0 || s.games[k - 1].league.id != g.league.id))
                          _LeagueDivider(league: g.league),
                        _GameCard(
                          key: ValueKey('card-${_gameKey(g)}'),
                          cardHeight: cardHeight,
                          focusNode: _cardNode(_gameKey(g)),
                          game: g,
                          match: _matches[_gameKey(g)]?.firstOrNull,
                          matching: _matching,
                          hideScores: _hideScores,
                          starred: _follows.involves(g),
                          previewing: preview != null &&
                              _gameKey(preview) == _gameKey(g),
                          onFocus: () {
                            _zone = zoneIndex;
                            _lastCardInRow[s.id] = _gameKey(g);
                            _ensureRowVisible(s.id);
                            if (_heroGame != g || _heroPick != null) {
                              _focusGame(g);
                            }
                          },
                          checked: _mvPicks == null || g.state != GameState.live
                              ? null
                              : _mvPicks!.contains(_gameKey(g)),
                          onTap: _mvPicks != null
                              ? () => _toggleMultiviewPick(g)
                              : () => _activateGame(g),
                          onHold: _mvPicks != null
                              ? () => unawaited(_openMultiviewPicks())
                              : () => _openGame(g),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RowSideClipper extends CustomClipper<Rect> {
  const _RowSideClipper(this.margin);

  final double margin;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-margin, -1000, size.width + margin, size.height + 1000);

  @override
  bool shouldReclip(_RowSideClipper oldClipper) => oldClipper.margin != margin;
}

class _PageClipper extends CustomClipper<Rect> {
  const _PageClipper(this.margin);

  final double margin;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-margin, 0, size.width + margin, size.height);

  @override
  bool shouldReclip(_PageClipper oldClipper) => oldClipper.margin != margin;
}

double _zoomRoom(BuildContext context) =>
    (_GameCard.widthOf(context) * 0.025).ceilToDouble() + 4;

class _LeagueDivider extends StatelessWidget {
  const _LeagueDivider({required this.league});
  final SportsLeague league;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: SizedBox(
        width: 64,
        height: _GameCard.height * _GameCard.scaleOf(context),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SportsLogo(
                url: league.logoUrl, size: 34, fallback: league.shortName),
            const SizedBox(height: 6),
            Text(league.shortName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white60)),
            const SizedBox(height: 6),
            Container(width: 2, height: 28, color: Colors.white12),
          ],
        ),
      ),
    );
  }
}

class _SectionGridScreen extends StatefulWidget {
  const _SectionGridScreen(
      {required this.title, required this.games, required this.cardFor});
  final String title;
  final List<SportsGame> games;
  final Widget Function(SportsGame, FocusNode, VoidCallback) cardFor;

  @override
  State<_SectionGridScreen> createState() => _SectionGridScreenState();
}

class _SectionGridScreenState extends State<_SectionGridScreen> {
  late final List<FocusNode> _nodes = [
    for (final _ in widget.games) FocusNode()
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _nodes.isNotEmpty) _nodes.first.requestFocus();
    });
  }

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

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
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                title: Text('${widget.title} · ${widget.games.length}'),
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final (i, g) in widget.games.indexed)
                      SizedBox(
                        width: _GameCard.widthOf(context),
                        child: widget.cardFor(
                            g, _nodes[i], () => Navigator.of(context).pop(g)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _timeLabel(DateTime utc) => TimeFormat.hm.format(utc.toLocal());

String _preLabel(SportsGame g) {
  final end = g.end;
  if (end == null) return _timeLabel(g.start);
  DateTime eastern(DateTime utc) => utc.subtract(const Duration(hours: 4));
  final a = eastern(g.start);
  final b = eastern(end);
  final first = DateFormat.MMMd().format(a);
  if (a.year == b.year && a.month == b.month && a.day == b.day) return first;
  return '$first – ${a.month == b.month ? DateFormat.d().format(b) : DateFormat.MMMd().format(b)}';
}

class _EventCardBody extends StatelessWidget {
  const _EventCardBody({required this.game, required this.hideScores});
  final SportsGame game;
  final bool hideScores;

  @override
  Widget build(BuildContext context) {
    final ev = game.event;
    final leaders =
        hideScores ? const <SportsEventEntry>[] : (ev?.leaders ?? const []);
    var details = [
      if (ev?.session != null) trSports(ev!.session!),
      if (ev?.venue != null) ev!.venue!,
    ].join(' · ');

    if (details.isEmpty) details = game.broadcasts.take(2).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(game.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white)),
        const SizedBox(height: 3),
        if (leaders.isEmpty)
          Text(details,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white60))
        else
          for (final e in leaders.take(3))
            _EventLeaderLine(entry: e, fontSize: 12.5, flagSize: 13),
      ],
    );
  }
}

class _EventLeaderLine extends StatelessWidget {
  const _EventLeaderLine(
      {required this.entry, required this.fontSize, required this.flagSize});
  final SportsEventEntry entry;
  final double fontSize;
  final double flagSize;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: fontSize, color: Colors.white);
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Row(
        children: [
          SizedBox(
            width: fontSize * 2.2,
            child: Text(entry.position,
                style: style.copyWith(color: Colors.white54)),
          ),
          if (entry.flagUrl != null) ...[
            CachedNetworkImage(
              imageUrl: sportsLogoUrl(entry.flagUrl, size: 64) ?? '',
              width: flagSize * 1.4,
              height: flagSize,
              fit: BoxFit.cover,
              memCacheWidth: 64,
              errorWidget: (_, __, ___) => SizedBox(width: flagSize * 1.4),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (entry.value != null)
            Text(entry.value!,
                style: style.copyWith(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _EventHero extends StatelessWidget {
  const _EventHero(
      {required this.game, required this.center, required this.hideScores});
  final SportsGame game;
  final Widget center;
  final bool hideScores;

  @override
  Widget build(BuildContext context) {
    final ev = game.event;
    final leaders =
        hideScores ? const <SportsEventEntry>[] : (ev?.leaders ?? const []);
    return LayoutBuilder(builder: (context, constraints) {
      if (game.league.kind == SportsKind.fight && constraints.maxWidth < 650) {
        return SizedBox(
            height: 168,
            child: Row(children: [
              Expanded(
                  child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(game.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700)),
                  if (ev?.venue case final venue?)
                    Text(venue,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12)),
                ],
              )),
              SizedBox(width: constraints.maxWidth * 0.45, child: center),
            ]));
      }
      return SizedBox(
        height: 168,
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  SportsLogo(
                      url: game.league.logoUrl,
                      size: 92,
                      fallback: game.league.shortName),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(game.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        if (ev?.session != null)
                          Text(trSports(ev!.session!),
                              style: const TextStyle(
                                  fontSize: 15, color: Colors.white70)),
                        if (ev?.venue != null)
                          Text(ev!.venue!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 13, color: Colors.white54)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 230, child: center),
            Expanded(
              child: leaders.isEmpty
                  ? const SizedBox()
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final e in leaders.take(5))
                          _EventLeaderLine(
                              entry: e, fontSize: 15, flagSize: 15),
                      ],
                    ),
            ),
          ],
        ),
      );
    });
  }
}

class _SportsClock extends StatefulWidget {
  const _SportsClock();

  @override
  State<_SportsClock> createState() => _SportsClockState();
}

class _SportsClockState extends State<_SportsClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(
        Duration(seconds: 60 - now.second, milliseconds: -now.millisecond), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool show;
    try {
      show = context.select<AppPreferences, bool>((p) => p.showClock);
    } on ProviderNotFoundException {
      show = false;
    }
    if (!show) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Text(TimeFormat.hm.format(DateTime.now()),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(color: Colors.white70)),
    );
  }
}

class _TeamGlow extends StatelessWidget {
  const _TeamGlow({required this.game});
  final SportsGame? game;

  @override
  Widget build(BuildContext context) {
    final a = sportsTeamColor(game?.first.color) ?? Colors.transparent;
    final b = sportsTeamColor(game?.second.color) ?? Colors.transparent;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 400),

        child: SizedBox.expand(
          key: ValueKey('${game?.id}'),
          child: BakedBackdrop(layers: [
            BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.topRight,
                colors: [
                  a.withValues(alpha: 0.32),
                  Colors.transparent,
                  b.withValues(alpha: 0.32),
                ],
                stops: const [0, 0.5, 1],
              ),
            ),
            const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black],
                stops: [0.3, 0.85],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _LiveCount extends StatelessWidget {
  const _LiveCount({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final on = count > 0;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? Colors.redAccent : Colors.white24,
          ),
        ),
        const SizedBox(width: 6),
        Text(tr('Live now  {count}', {'count': count}),
            style: TextStyle(
                color: on ? Colors.white : Colors.white54,
                fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class _FeedRow extends StatelessWidget {
  const _FeedRow({
    super.key,
    required this.game,
    required this.channel,
    required this.selected,
    required this.watching,
    required this.starred,
    required this.hideScores,
    required this.accent,
    required this.onTap,
    required this.onLongPress,
  });

  final SportsGame game;
  final Channel? channel;
  final bool selected;
  final bool watching;
  final bool starred;
  final bool hideScores;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final g = game;
    final status = switch (g.state) {
      GameState.pre => TimeFormat.hm.format(g.start.toLocal()),
      _ => trSports(g.statusText),
    };
    final showScore = !hideScores && g.state != GameState.pre && !g.isEventOnly;
    final scoreStyle = TextStyle(color: accent, fontWeight: FontWeight.w800);
    final sub = [
      g.league.shortName,
      status,
      if (channel != null) channel!.name,
    ].join('  ·  ');
    Widget team(SportsTeam t) => SizedBox(
          width: 32,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SportsLogo(
                  url: t.logoUrl,
                  size: 26,
                  fallback: t.abbreviation,
                  color: t.color),
              if (showScore)
                Text(t.score ?? '',
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70)),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        canRequestFocus: false,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: selected
                ? Color.lerp(Colors.black, accent, 0.25)
                : watching
                    ? accent.withValues(alpha: .10)
                    : Colors.transparent,
            border: Border.all(
                color: selected
                    ? accent
                    : watching
                        ? accent.withValues(alpha: .5)
                        : Colors.transparent,
                width: 2),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (g.isEventOnly)
                SportsLogo(
                    url: g.league.logoUrl,
                    size: 30,
                    fallback: g.league.shortName)
              else ...[
                team(g.first),
                const SizedBox(width: 2),
                team(g.second),
              ],
              const SizedBox(width: 8),
              if (watching)
                Icon(Icons.play_arrow, color: accent, size: 16)
              else if (g.state == GameState.live)
                const Icon(Icons.circle, color: Colors.redAccent, size: 8),
              if (watching || g.state == GameState.live)
                const SizedBox(width: 6),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                        g.isEventOnly
                            ? TextSpan(text: g.title)
                            : TextSpan(children: [
                                if (starred) const TextSpan(text: '★ '),
                                TextSpan(text: '${g.first.abbreviation} '),
                                if (showScore) ...[
                                  TextSpan(
                                      text: g.first.score ?? '',
                                      style: scoreStyle),
                                  const TextSpan(text: '  -  '),
                                  TextSpan(
                                      text: g.second.score ?? '',
                                      style: scoreStyle),
                                ] else
                                  TextSpan(text: tr(g.joiner)),
                                TextSpan(text: ' ${g.second.abbreviation}'),
                              ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    super.key,
    required this.game,
    required this.compact,
    required this.match,
    required this.matching,
    required this.hideScores,
    required this.starred,
    required this.previewing,
    required this.selected,
    required this.checked,
    required this.onTap,
    required this.onLongPress,
  });

  final SportsGame game;
  final bool compact;
  final ChannelMatch? match;
  final bool matching;
  final bool hideScores;
  final bool starred;
  final bool previewing;
  final bool selected;
  final bool? checked;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final g = game;
    final live = g.state == GameState.live;
    final showScore = !hideScores && g.state != GameState.pre && !g.isEventOnly;

    Widget team(SportsTeam t, {required double logo}) {
      final mine = int.tryParse(t.score ?? '');
      final other = int.tryParse(
          (identical(t, g.first) ? g.second.score : g.first.score) ?? '');
      final lost = g.state == GameState.post &&
          t.score != 'W' &&
          (mine == null || other == null || mine <= other);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SportsLogo(
              url: t.logoUrl,
              size: logo,
              fallback: t.abbreviation,
              color: t.color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(SportsRanks.name(g.league, t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: lost ? Colors.white70 : Colors.white)),
          ),
        ],
      );
    }

    final matchup = g.isEventOnly
        ? Row(children: [
            SportsLogo(
                url: g.league.logoUrl, size: 22, fallback: g.league.shortName),
            const SizedBox(width: 8),
            Expanded(
              child: Text(g.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white)),
            ),
          ])
        : Row(children: [
            Flexible(child: team(g.first, logo: 22)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(tr(g.joiner),
                  style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ),
            Flexible(child: team(g.second, logo: 22)),
          ]);

    final score = showScore && !g.isEventOnly
        ? '${g.first.score ?? ''} - ${g.second.score ?? ''}'
        : null;
    final statusText = switch (g.state) {
      GameState.pre => _preLabel(g),
      GameState.live =>
        g.statusText.isEmpty ? tr('LIVE') : trSports(g.statusText),
      GameState.post =>
        g.statusText.isEmpty ? tr('Final') : trSports(g.statusText),
    };

    final status = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: selected
            ? Colors.black.withValues(alpha: 0.45)
            : live
                ? Colors.redAccent.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: live
                ? Colors.redAccent.withValues(alpha: 0.6)
                : selected
                    ? Colors.white24
                    : Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (live)
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(right: 6),
              decoration: const BoxDecoration(
                  shape: BoxShape.circle, color: Colors.redAccent),
            )
          else if (g.state == GameState.pre)
            const Padding(
              padding: EdgeInsets.only(right: 5),
              child: Icon(Icons.schedule, size: 13, color: Colors.white54),
            ),

          Flexible(
            child: Text.rich(
                TextSpan(children: [
                  if (score != null) ...[
                    TextSpan(
                        text: score,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white)),
                    const TextSpan(
                        text: '  ·  ', style: TextStyle(color: Colors.white38)),
                  ],
                  TextSpan(text: statusText),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: live
                        ? Colors.redAccent
                        : selected
                            ? Colors.white
                            : Colors.white70)),
          ),
        ],
      ),
    );

    final matched = match != null;
    final channelColor = selected
        ? Colors.white
        : matched
            ? scheme.primary
            : Colors.white38;
    final channelText = match?.channel.name ??
        (matching
            ? tr('Looking…')
            : SportsChannelMatcher.sharedWhyNoMatch(g)?.card ??
                tr('Pick a channel'));
    final channel = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(matched ? Icons.live_tv : Icons.add_circle_outline,
            size: 13, color: channelColor),
        const SizedBox(width: 6),
        Flexible(
          child: Text(channelText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight:
                      matched || selected ? FontWeight.w700 : FontWeight.w400,
                  color: channelColor)),
        ),
      ],
    );

    final leagueTag = Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 7, 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SportsLogo(
              url: g.league.logoUrl, size: 14, fallback: g.league.shortName),
          const SizedBox(width: 5),
          Flexible(
            child: Text(g.league.shortName.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 9.5,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: Colors.white70)),
          ),
        ],
      ),
    );

    final badges = [
      if (starred)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Icon(Icons.star, size: 14, color: scheme.primary),
        ),
      if (previewing)
        Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.fromLTRB(4, 2, 7, 2),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_arrow, size: 13, color: scheme.onPrimary),
              const SizedBox(width: 2),
              Text(tr('Watching').toUpperCase(),
                  style: TextStyle(
                      fontSize: 9.5,
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimary)),
            ],
          ),
        ),
      RecPill(game: g, small: true),
    ];

    final content = compact
        ? Row(children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [...badges, Expanded(child: matchup)]),
                  const SizedBox(height: 5),
                  Row(children: [
                    Flexible(child: status),
                    const SizedBox(width: 8),
                    Expanded(child: channel),
                  ]),
                ],
              ),
            ),
            if (checked != null) ...[
              const SizedBox(width: 8),
              _MultiviewCheck(checked: checked!),
            ],
          ])
        : Row(children: [
            ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 70, maxWidth: 110),
                child: leagueTag),
            const SizedBox(width: 12),
            ...badges,
            Expanded(flex: 5, child: matchup),
            const SizedBox(width: 12),
            Expanded(
                flex: 3,
                child: Align(alignment: Alignment.centerLeft, child: status)),
            const SizedBox(width: 10),
            Expanded(flex: 3, child: channel),
            if (checked != null) ...[
              const SizedBox(width: 8),
              _MultiviewCheck(checked: checked!),
            ],
          ]);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: InkWell(
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          key: selected ? const ValueKey('guide-selected') : null,
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: RefinedFinish.decorate(
              context,
              BoxDecoration(
                color: selected
                    ? null
                    : previewing
                        ? scheme.primary.withValues(alpha: 0.14)
                        : Colors.white.withValues(alpha: 0.06),
                gradient: selected ? sportsFocusSheen(scheme) : null,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                    color: selected
                        ? scheme.primary
                        : previewing
                            ? scheme.primary.withValues(alpha: 0.6)
                            : Colors.white10,
                    width: selected ? 2.5 : (previewing ? 1.5 : 1)),
                boxShadow: GlassBlur.shadows(selected
                    ? [
                        BoxShadow(
                            color: scheme.primary.withValues(alpha: 0.35),
                            blurRadius: 12)
                      ]
                    : null),
              ),
              focused: selected),
          child: content,
        ),
      ),
    );
  }
}

enum _HeroPart { info, video }

class _HeroVideo extends StatelessWidget {
  const _HeroVideo(
      {super.key, required this.width, required this.height, this.onTap});

  final double width;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playingChannel = _desktopSports
        ? DesktopMiniPlayer.instance.channel.value
        : context.read<PlaybackService>().currentChannel;
    final miniController =
        _desktopSports ? DesktopMiniPlayer.instance.controller : null;
    return VideoTapLayer(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: Colors.black,
            border: Border.all(color: scheme.primary, width: 2),
            borderRadius: BorderRadius.circular(6),
          ),
          child: SizedBox(
            width: width,
            height: height,
            child: playingChannel == null
                ? const SizedBox()
                : miniController != null

                    ? DesktopVideoWithSpinner(
                        player: miniController.player,
                        video: PlaneVideo(
                            player: miniController.player,
                            why: 'Sports Trak',
                            child: Video(
                                controller: miniController,
                                controls: NoVideoControls,
                                pauseUponEnteringBackgroundMode:
                                    mediaKitPausesInBackground)))
                    : VideoPlayerPane(
                        key: ValueKey(playingChannel.id),
                        showEpgBar: false,
                        showControls: false),
          ),
        ));
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.game,
    required this.service,
    required this.matches,
    required this.matching,
    required this.hideScores,
    required this.playing,
    this.showingOther = false,
    this.touch = false,
    this.narrow = false,
    this.onVideoTap,
    this.playingHeight,
    this.part,
  });

  final _HeroPart? part;

  final double? playingHeight;

  final VoidCallback? onVideoTap;

  final bool showingOther;

  static const double height = 168;

  final SportsGame game;
  final SportsService service;
  final List<ChannelMatch>? matches;
  final bool matching;
  final bool hideScores;

  final bool playing;

  final bool touch;

  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final showScore = game.state != GameState.pre && !hideScores;
    if (playing) return _buildPlaying(context, showScore);
    if (game.isEventOnly) {
      return _EventHero(
          game: game, center: _center(context, false), hideScores: hideScores);
    }
    if (narrow) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        _narrowInfo(context, showScore),
        _stats(context),
      ]);
    }
    return SizedBox(
      height: height,
      child: Column(children: [
        Expanded(
            child: Row(children: [
          Expanded(
              child:
                  _side(context, game.first, alignEnd: false, compact: true)),
          SizedBox(width: 230, child: _center(context, showScore)),
          Expanded(
              child:
                  _side(context, game.second, alignEnd: true, compact: true)),
        ])),
        _stats(context, compact: true),
      ]),
    );
  }

  Widget _stats(BuildContext context, {bool compact = false}) =>
      SportsMatchupStats(
          game: game,
          service: service,
          hideScores: hideScores,
          compact: compact,
          showOdds: context.read<StorageService>().getSportsShowOdds());

  Widget _buildPlaying(BuildContext context, bool showScore) {
    final playingChannel = _desktopSports
        ? DesktopMiniPlayer.instance.channel.value
        : context.read<PlaybackService>().currentChannel;

    final channel = showingOther ? null : playingChannel;
    final heroHeight = playingHeight ?? height;
    final videoHeight = heroHeight - 8;

    final info = game.isEventOnly
        ? Row(
            children: [
              Expanded(
                child: Text(game.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
              ),
              SizedBox(
                  width: 190, child: _center(context, false, channel: channel)),
            ],
          )
        : Row(
            children: [
              Expanded(
                  child: _side(context, game.first,
                      alignEnd: false, compact: true)),
              SizedBox(
                  width: 190,
                  child: _center(context, showScore, channel: channel)),
              Expanded(
                  child: _side(context, game.second,
                      alignEnd: true, compact: true)),
            ],
          );

    Widget video(double w, double h) =>
        _HeroVideo(width: w, height: h, onTap: onVideoTap);
    final hint = _KeyHintText(
        showingOther
            ? touch
                ? tr('Tap: watch here  ·  Hold: pick the channel')
                : _mouseHints
                    ? tr('Click: watch here  ·  Hold: pick the channel')
                    : tr('OK: watch here  ·  Hold: pick the channel')
            : touch
                ? tr('Tap the game again: full screen  ·  Back: stop')
                : _mouseHints
                    ? tr(
                        'Click the game again or Enter: full screen  ·  Esc: stop')
                    : tr('OK: full screen  ·  ▶❚❚ or Back: stop'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: Colors.white54));

    if (part == _HeroPart.video) {
      final videoHint = touch || _desktopSports || showingOther
          ? hint

          : _KeyHintText(tr('OK again on a game: full screen  ·  ▶❚❚: stop'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white54));
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          video(videoHeight * 16 / 9, videoHeight),
          const SizedBox(height: 6),
          SizedBox(width: videoHeight * 16 / 9 + 8, child: videoHint),
        ],
      );
    }
    if (part == _HeroPart.info) {
      return game.isEventOnly
          ? SizedBox(
              height: 130, child: _center(context, false, channel: channel))
          : Column(mainAxisSize: MainAxisSize.min, children: [
              _narrowInfo(context, showScore, channel: channel),
              _stats(context, compact: true),
            ]);
    }
    if (narrow) {

      return Column(
        children: [
          LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth - 8;
            return video(w, w * 9 / 16);
          }),
          const SizedBox(height: 8),
          if (game.isEventOnly)
            SizedBox(
                height: 130, child: _center(context, false, channel: channel))
          else
            _narrowInfo(context, showScore, channel: channel),
          if (!game.isEventOnly) _stats(context),
          hint,
        ],
      );
    }

    return SizedBox(
      height: heroHeight,
      child: Row(
        children: [
          video(videoHeight * 16 / 9, videoHeight),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              children: [
                Expanded(child: info),
                if (!game.isEventOnly) _stats(context, compact: true),
                hint,
                const SizedBox(height: 4),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _narrowInfo(BuildContext context, bool showScore, {Channel? channel}) {
    Widget side(SportsTeam t) => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SportsLogo(
                url: t.logoUrl,
                size: 52,
                fallback: t.abbreviation,
                color: t.color),
            const SizedBox(height: 6),
            Text(SportsRanks.name(game.league, t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
            if (t.record != null)
              Text(t.record!,
                  style: const TextStyle(fontSize: 12, color: Colors.white60)),
          ],
        );
    return SizedBox(
      height: 140,
      child: Row(
        children: [
          Expanded(child: side(game.first)),
          SizedBox(
              width: 150,
              child:
                  _center(context, showScore, channel: channel, small: true)),
          Expanded(child: side(game.second)),
        ],
      ),
    );
  }

  Widget _side(BuildContext context, SportsTeam t,
      {required bool alignEnd, bool compact = false}) {
    final logo = SportsLogo(
        url: t.logoUrl,
        size: compact ? 56 : 92,
        fallback: t.abbreviation,
        color: t.color);
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(SportsRanks.name(game.league, t),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: compact ? 19 : 26,
                fontWeight: FontWeight.w800,
                color: Colors.white)),
        if (t.record != null)
          Text(t.record!,
              style: TextStyle(
                  fontSize: compact ? 13 : 15, color: Colors.white60)),
      ],
    );
    final gap = SizedBox(width: compact ? 10 : 14);
    return Row(
      mainAxisAlignment:
          alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: alignEnd
          ? [Flexible(child: text), gap, logo]
          : [logo, gap, Flexible(child: text)],
    );
  }

  Widget _center(BuildContext context, bool showScore,
      {Channel? channel, bool small = false}) {
    final scheme = Theme.of(context).colorScheme;
    final best = matches?.firstOrNull;
    final channelName = channel?.name ?? best?.channel.name;
    String status;
    Color statusColor = Colors.white70;
    switch (game.state) {
      case GameState.live:
        status =
            game.statusText.isEmpty ? tr('Live') : trSports(game.statusText);
        statusColor = Colors.redAccent;
      case GameState.post:
        status =
            game.statusText.isEmpty ? tr('Final') : trSports(game.statusText);
      case GameState.pre:
        final until = game.start.difference(DateTime.now().toUtc());
        status = game.end != null

            ? DateFormat.MMMEd()
                .format(game.start.subtract(const Duration(hours: 4)))
            : until.inMinutes > 0 && until.inHours < 24
                ? tr('Starts in {p}{p2}m', {
                    'p': until.inHours > 0
                        ? tr('{h}h ', {'h': until.inHours})
                        : '',
                    'p2': until.inMinutes % 60
                  })
                : DateFormat.MMMEd().format(game.start.toLocal());
        statusColor = scheme.primary;
    }
    final ev = game.event;
    return LayoutBuilder(
        builder: (context, constraints) => FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
                width: constraints.maxWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [

                    Text(
                        (game.league.kind == SportsKind.fight ||
                                    game.league.kind == SportsKind.tennis) &&
                                ev != null
                            ? ev.title
                            : game.league.name.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.2,
                            color: Colors.white54)),
                    const SizedBox(height: 4),
                    if (game.isEventOnly)
                      Text(
                          game.state == GameState.pre
                              ? _preLabel(game)
                              : trSports(ev?.session ?? game.league.shortName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: Colors.white))
                    else if (showScore)
                      Text(
                          '${game.first.score ?? '-'}  -  ${game.second.score ?? '-'}',
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: small ? 28 : 38,
                              fontWeight: FontWeight.w800,
                              color: Colors.white))
                    else
                      Text(
                          game.state == GameState.pre
                              ? _timeLabel(game.start)
                              : game.joiner,
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: small ? 24 : 30,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: statusColor)),
                        ),
                        RecPill(game: game, small: true),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (channelName != null)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.live_tv,
                                  size: 15, color: scheme.primary),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(channelName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ],
                          ),
                        ],
                      )
                    else
                      Text(
                          matching
                              ? tr('Looking for the channel…')
                              : SportsChannelMatcher.sharedWhyNoMatch(game)
                                      ?.short ??
                                  tr('No channel found — OK to pick one'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white54)),
                  ],
                ))));
  }
}

class _KeyHintText extends StatelessWidget {
  const _KeyHintText(this.text, {required this.style, this.textAlign});
  final String text;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final parts = text.split('▶❚❚');
    final size = (style.fontSize ?? 12) + 2;
    final keys = WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.play_arrow, size: size, color: Colors.white),
          Text('/', style: style.copyWith(color: Colors.white)),
          Icon(Icons.pause, size: size, color: Colors.white),
        ],
      ),
    );
    return Text.rich(
      TextSpan(children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) keys,
          TextSpan(text: parts[i]),
        ],
      ]),
      textAlign: textAlign,
      style: style,
    );
  }
}

class _HoldHint extends StatelessWidget {
  const _HoldHint({required this.visible});
  final bool visible;

  static const double height = 22;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.6), width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.touch_app, size: 11, color: scheme.primary),
                const SizedBox(width: 4),
                _KeyHintText(
                    _mouseHints
                        ? tr('Click: watch here  ·  Hold: pick the channel')
                        : !context.read<AppPreferences>().isTelevision
                            ? tr('Tap: watch here  ·  Hold: pick the channel')
                            : tr('OK: watch here  ·  Hold: pick the channel'),
                    style:
                        const TextStyle(fontSize: 10, color: Colors.white70)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GameCard extends StatefulWidget {
  const _GameCard({
    super.key,
    this.cardHeight = height,
    required this.focusNode,
    required this.game,
    required this.match,
    required this.matching,
    required this.hideScores,
    required this.starred,
    required this.previewing,
    required this.onFocus,
    required this.onTap,
    required this.onHold,
    this.checked,
  });

  static const double width = 268;
  static const double height = 132;

  static double scaleOf(BuildContext context) =>
      switch (context.read<StorageService>().getSportsCardSize()) {
        'medium' => 0.85,
        'small' => 0.72,
        _ => 1.0,
      };

  static double widthOf(BuildContext context) => width * scaleOf(context);

  final double cardHeight;
  final FocusNode focusNode;
  final SportsGame game;
  final ChannelMatch? match;
  final bool matching;
  final bool hideScores;

  final bool starred;

  final bool previewing;
  final VoidCallback onFocus;
  final VoidCallback onTap;
  final VoidCallback onHold;

  final bool? checked;

  @override
  State<_GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<_GameCard> {
  bool _focused = false;

  Widget _scaled(Widget card) {
    final scale = _GameCard.scaleOf(context);
    if (scale == 1.0) return card;
    return SizedBox(
      width: _GameCard.width * scale,
      height: widget.cardHeight * scale,
      child: FittedBox(
        alignment: Alignment.topLeft,
        child: card,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final g = widget.game;
    final live = g.state == GameState.live;
    final showScore = g.state != GameState.pre && !widget.hideScores;

    final odds = g.state != GameState.post &&
            context.read<StorageService>().getSportsShowOdds()
        ? g.odds?.line
        : null;
    final status = switch (g.state) {
      GameState.pre => _preLabel(g),
      GameState.live =>
        g.statusText.isEmpty ? tr('LIVE') : trSports(g.statusText),
      GameState.post =>
        g.statusText.isEmpty ? tr('Final') : trSports(g.statusText),
    };

    Widget teamLine(SportsTeam t, {required bool leading}) {
      final firstScore = int.tryParse(g.first.score ?? '');
      final secondScore = int.tryParse(g.second.score ?? '');
      final mine = int.tryParse(t.score ?? '');
      final other = identical(t, g.first) ? secondScore : firstScore;
      final winning = g.state == GameState.post &&
          (t.score == 'W' || (mine != null && other != null && mine > other));
      return Row(
        children: [
          SizedBox(
            width: 22,
            child: leading
                ? const SizedBox()
                : Text(g.joiner,
                    style:
                        const TextStyle(fontSize: 12, color: Colors.white54)),
          ),
          SportsLogo(
              url: t.logoUrl,
              size: 30,
              fallback: t.abbreviation,
              color: t.color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(SportsRanks.name(g.league, t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: g.state == GameState.post && !winning
                        ? Colors.white70
                        : Colors.white)),
          ),
          if (showScore)
            Text(t.score ?? '',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: winning || live ? Colors.white : Colors.white70))
          else if (t.record != null)
            Text(t.record!,
                style: const TextStyle(fontSize: 13, color: Colors.white54)),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 12, top: 4, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [

          HoldToActivate(
            onTap: widget.onTap,
            onHold: widget.onHold,
            child: InkWell(
              focusNode: widget.focusNode,
              borderRadius: BorderRadius.circular(16),

              onTap: () {
                widget.focusNode.requestFocus();
                widget.onTap();
              },
              onFocusChange: (f) {
                setState(() => _focused = f);
                if (f) widget.onFocus();
              },
              child: Stack(clipBehavior: Clip.none, children: [
                AnimatedScale(
                  scale: _focused ? 1.05 : 1.0,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  child: _scaled(Container(
                    width: _GameCard.width,
                    height: widget.cardHeight,
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
                    decoration: RefinedFinish.decorate(
                        context,
                        BoxDecoration(

                          color: _focused
                              ? null
                              : widget.previewing
                                  ? scheme.primary.withValues(alpha: 0.14)
                                  : Colors.white.withValues(alpha: 0.07),
                          gradient: _focused ? sportsFocusSheen(scheme) : null,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: _focused
                                  ? scheme.primary
                                  : widget.previewing
                                      ? scheme.primary.withValues(alpha: 0.6)
                                      : Colors.white10,
                              width: _focused
                                  ? 2.5
                                  : (widget.previewing ? 1.5 : 1)),
                          boxShadow: GlassBlur.shadows(_focused
                              ? [
                                  BoxShadow(
                                      color: scheme.primary
                                          .withValues(alpha: 0.35),
                                      blurRadius: 16)
                                ]
                              : null),
                        ),
                        focused: _focused),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (widget.starred)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(Icons.star,
                                    size: 13, color: scheme.primary),
                              ),
                            Text(g.league.shortName.toUpperCase(),
                                style: const TextStyle(
                                    fontSize: 11,
                                    letterSpacing: 1,
                                    color: Colors.white54)),
                            const SizedBox(width: 6),

                            if (widget.previewing)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.fromLTRB(4, 2, 7, 2),
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.play_arrow,
                                        size: 13, color: scheme.onPrimary),
                                    const SizedBox(width: 2),
                                    Text(tr('Watching').toUpperCase(),
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            letterSpacing: 0.6,
                                            fontWeight: FontWeight.w800,
                                            color: scheme.onPrimary)),
                                  ],
                                ),
                              ),
                            RecPill(game: g, small: true),

                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (live)
                                    Container(
                                      width: 7,
                                      height: 7,
                                      margin: const EdgeInsets.only(right: 5),
                                      decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: Colors.redAccent),
                                    ),
                                  Flexible(
                                    child: Text(status,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: live
                                                ? Colors.redAccent
                                                : Colors.white)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        if (g.isEventOnly)
                          _EventCardBody(game: g, hideScores: widget.hideScores)
                        else ...[
                          teamLine(g.first, leading: true),
                          const SizedBox(height: 4),
                          teamLine(g.second, leading: false),
                        ],
                        const Spacer(),
                        Row(
                          children: [
                            Icon(
                                widget.match != null
                                    ? Icons.live_tv
                                    : Icons.add_circle_outline,
                                size: 13,
                                color: widget.match != null
                                    ? scheme.primary
                                    : Colors.white38),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                widget.match?.channel.name ??
                                    (widget.matching
                                        ? tr('Looking…')
                                        : SportsChannelMatcher.sharedWhyNoMatch(
                                                    g)
                                                ?.card ??
                                            tr('Pick a channel')),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: widget.match != null
                                        ? scheme.primary
                                        : Colors.white38),
                              ),
                            ),
                            if (odds != null && odds.isNotEmpty)
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 140),
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Text(odds,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white70)),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  )),
                ),

                if (widget.checked != null)
                  Positioned(
                    top: -6,
                    right: -6,
                    child: _MultiviewCheck(checked: widget.checked!),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 6),

          if (_GameCard.scaleOf(context) < 1.0)
            SizedBox(
              width: _GameCard.widthOf(context),
              height: _HoldHint.height,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: _HoldHint(visible: _focused),
              ),
            )
          else
            _HoldHint(visible: _focused),
        ],
      ),
    );
  }
}

class _MultiviewCheck extends StatelessWidget {
  const _MultiviewCheck({required this.checked});
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? scheme.primary : Colors.black.withValues(alpha: .7),
        border: Border.all(
            color: checked ? scheme.primary : Colors.white70, width: 2),
      ),
      child:
          checked ? Icon(Icons.check, size: 20, color: scheme.onPrimary) : null,
    );
  }
}

sealed class _GameAction {}

class _WatchAction extends _GameAction {
  _WatchAction(this.channel);
  final Channel channel;
}

class _PickAction extends _GameAction {}

class _StatsAction extends _GameAction {}

class _MultiviewAction extends _GameAction {}

class _ReminderAction extends _GameAction {
  _ReminderAction({this.edit = false});
  final bool edit;
}

class _AddSourcesAction extends _GameAction {}

class _MoreSourcesAction extends _GameAction {}

class _ForgetPickAction extends _GameAction {}

class _RecordAction extends _GameAction {
  _RecordAction(this.channel);
  final Channel channel;
}

class _StopRecordAction extends _GameAction {
  _StopRecordAction(this.entry);
  final RecordingEntry entry;
}

class _AutoTeamAction extends _GameAction {
  _AutoTeamAction(this.team);
  final SportsTeam? team;
}

class _HighlightsAction extends _GameAction {}

class _GameDialog extends StatelessWidget {
  const _GameDialog({
    required this.game,
    required this.matches,
    required this.matching,
    required this.hideScores,
    required this.hasPick,
    this.recording,
    this.autoTeam,
    required this.offerPlayHere,
    this.offerMultiview = false,
    this.playFullScreen = false,
  });

  final SportsGame game;
  final List<ChannelMatch> matches;
  final bool matching;
  final bool hideScores;
  final bool hasPick;

  final bool offerPlayHere;

  final bool playFullScreen;

  final bool offerMultiview;

  final RecordingEntry? recording;

  final AutoTeam? autoTeam;

  List<Widget> _recordTiles(BuildContext context) {
    if (!RecordingService.supported) return const [];
    final rec = recording;
    final tiles = <Widget>[];
    if (rec != null &&
        (rec.state == RecState.scheduled ||
            rec.state == RecState.waiting ||
            rec.state == RecState.recording)) {
      final running = rec.state == RecState.recording;
      tiles.add(TvMenuTile(
        icon: running ? Icons.stop_circle_outlined : Icons.event_busy,
        title: running ? tr('Stop recording') : tr('Cancel recording'),
        subtitle: rec.state == RecState.waiting
            ? tr('Waiting for a channel in the guide')
            : '${rec.channelName} · ${_timeLabel(rec.startAt)}–${_timeLabel(rec.endAt)}',
        onTap: () => Navigator.of(context).pop(_StopRecordAction(rec)),
      ));
    } else if (game.state != GameState.post && matches.isNotEmpty) {
      tiles.add(TvMenuTile(
        icon: Icons.fiber_manual_record,
        title: tr('Record'),
        subtitle: game.state == GameState.live
            ? tr('{channel} · starts now',
                {'channel': matches.first.channel.name})
            : tr('{channel} · from {time}', {
                'channel': matches.first.channel.name,
                'time': _timeLabel(game.start),
              }),
        onTap: () =>
            Navigator.of(context).pop(_RecordAction(matches.first.channel)),
      ));
    }
    if (!game.isEventOnly) {
      for (final team in [game.first, game.second]) {
        final isAuto = RecordingService.instance.isAutoTeam(game, team);
        tiles.add(TvMenuTile(
          icon: isAuto ? Icons.event_repeat : Icons.repeat,
          title: isAuto
              ? tr('Stop recording every {team} game', {'team': team.shortName})
              : tr('Record every {team} game', {'team': team.shortName}),
          subtitle: isAuto
              ? tr('Recordings already made are kept')
              : autoTeam == null
                  ? tr('One team at a time, on the channel {tab} picks',
                      {'tab': AppConstants.sportsTabName})
                  : tr('Replaces {team}', {'team': autoTeam!.teamName}),
          onTap: () =>
              Navigator.of(context).pop(_AutoTeamAction(isAuto ? null : team)),
        ));
      }
    }
    return tiles;
  }

  @override
  Widget build(BuildContext context) {
    final showScore =
        game.state != GameState.pre && !hideScores && !game.isEventOnly;
    final playlistsMixed =
        matches.map((m) => m.channel.playlistId).toSet().length > 1;
    return GlassMenuDialog.custom(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SportsLogo(
                      url: game.first.logoUrl,
                      size: 44,
                      fallback: game.first.abbreviation,
                      color: game.first.color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            showScore
                                ? '${game.first.shortName} ${game.first.score ?? ''}  ${game.joiner}  ${game.second.shortName} ${game.second.score ?? ''}'
                                : game.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        Text(
                            '${game.league.name} · ${game.state == GameState.pre ? '${DateFormat('EEE').format(game.start.toLocal())} ${_timeLabel(game.start)}' : trSports(game.statusText)}'
                            '${game.broadcasts.isEmpty ? '' : ' · ${game.broadcasts.take(3).join(', ')}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, color: Colors.white60)),
                      ],
                    ),
                  ),

                  if (!game.isEventOnly) ...[
                    const SizedBox(width: 10),
                    SportsLogo(
                        url: game.second.logoUrl,
                        size: 44,
                        fallback: game.second.abbreviation,
                        color: game.second.color),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Text(
                  matches.isEmpty
                      ? (matching
                          ? tr('Still looking for channels…')
                          : SportsChannelMatcher.sharedWhyNoMatch(game)
                                  ?.reason ??
                              tr('No channel found for this game'))
                      : tr('On {matches} channel{s}', {
                          'matches': matches.length,
                          's': matches.length == 1 ? '' : 's'
                        }),
                  style: const TextStyle(
                      fontSize: 12, letterSpacing: 1, color: Colors.white54)),
              const SizedBox(height: 6),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [

                    if (GameHighlights.offered(game))
                      TvMenuTile(
                        autofocus: true,
                        icon: Icons.smart_display_outlined,
                        title: tr('Highlights'),
                        onTap: () =>
                            Navigator.of(context).pop(_HighlightsAction()),
                      ),
                    GameScoreAlertMenuTile(game: game),
                    GameReminderMenuTile(
                        game: game,
                        onEdit: () =>
                            Navigator.pop(context, _ReminderAction(edit: true)),
                        onTap: () => Navigator.pop(context, _ReminderAction())),
                    TvMenuTile(
                        icon: Icons.playlist_add,
                        title: tr('Add sources'),
                        onTap: () =>
                            Navigator.pop(context, _AddSourcesAction())),
                    TvMenuTile(
                        icon: Icons.list,
                        title: tr('More sources'),
                        onTap: () =>
                            Navigator.pop(context, _MoreSourcesAction())),

                    TvMenuTile(
                        icon: Icons.scoreboard_outlined,
                        title: tr('Game stats'),
                        onTap: () => Navigator.pop(context, _StatsAction())),
                    if (offerPlayHere && matches.isNotEmpty)
                      TvMenuTile(
                        autofocus: true,
                        icon: Icons.play_arrow,
                        title: playFullScreen ? tr('Play') : tr('Play here'),
                        subtitle: playFullScreen
                            ? tr('{channel} · full screen',
                                {'channel': matches.first.channel.name})
                            : tr('{channel} · plays at the top of {tab}', {
                                'channel': matches.first.channel.name,
                                'tab': AppConstants.sportsTabName,
                              }),
                        onTap: () => Navigator.of(context)
                            .pop(_WatchAction(matches.first.channel)),
                      ),
                    if (offerMultiview)
                      TvMenuTile(
                        icon: Icons.grid_view,
                        title: tr('Play in Multiview'),
                        subtitle:
                            tr('Check other live games to watch together'),
                        onTap: () =>
                            Navigator.of(context).pop(_MultiviewAction()),
                      ),
                    for (var i = 0; i < matches.length; i++)
                      TvMenuTile(
                        autofocus: i == 0 && !offerPlayHere,
                        titleMaxLines: 2,
                        leading: _ChannelLogo(channel: matches[i].channel),
                        title: matches[i].channel.name,
                        subtitle: [

                          if (playlistsMixed)
                            context
                                .read<PlaylistManager>()
                                .playlistNameFor(matches[i].channel.playlistId)
                                .trim(),
                          matches[i].detail == null ||
                                  matches[i].reason == MatchReason.name
                              ? matches[i].reason.label
                              : '${matches[i].reason.label} · ${matches[i].detail}',
                        ].where((s) => s.isNotEmpty).join(' · '),

                        trailing: context
                                .read<PlaylistManager>()
                                .isInHiddenGroup(matches[i].channel)
                            ? const HiddenChannelTag()
                            : null,
                        onTap: () => Navigator.of(context)
                            .pop(_WatchAction(matches[i].channel)),
                      ),
                    TvMenuTile(
                      autofocus: matches.isEmpty,
                      icon: Icons.search,
                      title: matches.isEmpty
                          ? tr('Pick the channel')
                          : tr('Choose a different channel'),
                      subtitle: tr(
                          'Search your channels — it can be remembered for this game or team'),
                      onTap: () => Navigator.of(context).pop(_PickAction()),
                    ),
                    if (hasPick)
                      TvMenuTile(
                        icon: Icons.restart_alt,
                        title: tr('Forget my pick'),
                        subtitle: tr('Go back to the automatic match'),
                        onTap: () =>
                            Navigator.of(context).pop(_ForgetPickAction()),
                      ),
                    ..._recordTiles(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelLogo extends StatelessWidget {
  const _ChannelLogo({required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final url = channel.logoUrl;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(4),
      child: url == null || url.isEmpty
          ? const Icon(Icons.live_tv, color: Colors.white54, size: 20)
          : CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              memCacheWidth: 96,
              errorWidget: (_, __, ___) =>
                  const Icon(Icons.live_tv, color: Colors.white54, size: 20),
            ),
    );
  }
}

Future<Channel?> pickChannelForGame(
    BuildContext context, SportsGame game, SportsChannelMatcher matcher) async {
  final storage = context.read<StorageService>();
  final channel = await Navigator.of(context).push<Channel>(
    MaterialPageRoute(
      builder: (_) => _ChannelPickerScreen(game: game, matcher: matcher),
    ),
  );
  if (channel == null || !context.mounted) return null;
  final scope = await showGlassMenu<_PickScope>(
    context: context,
    builder: (_) => _PickScopeDialog(game: game, channel: channel),
  );
  if (scope == null) return null;
  final picks = SportsChannelPicks.load(storage);
  switch (scope) {
    case _PickScope.game:
      await picks.pickForGame(game, channel.id);
    case _PickScope.first when game.league.kind != SportsKind.team:
      await picks.pickForSeries(game, channel.id);
    case _PickScope.first:
      await picks.pickForTeam(game, game.first, channel.id);
    case _PickScope.second:
      await picks.pickForTeam(game, game.second, channel.id);
  }
  return channel;
}

enum _PickScope { game, first, second }

class _PickScopeDialog extends StatelessWidget {
  const _PickScopeDialog({required this.game, required this.channel});
  final SportsGame game;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    return GlassMenuDialog(
      title: Text(tr('Remember this channel?')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(channel.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
            TvMenuTile(
              autofocus: true,
              icon: Icons.event,
              title: tr('Just this game'),
              subtitle: tr('Best for channels named after one game'),
              onTap: () => Navigator.of(context).pop(_PickScope.game),
            ),

            if (game.league.kind != SportsKind.team)
              TvMenuTile(
                leading: SportsLogo(
                    url: game.league.logoUrl,
                    size: 36,
                    fallback: game.league.shortName),
                title: tr('Always for {name}', {'name': game.league.name}),
                subtitle:
                    tr('Best for a channel that carries the whole series'),
                onTap: () => Navigator.of(context).pop(_PickScope.first),
              )
            else
              for (final (scope, team) in [
                (_PickScope.first, game.first),
                (_PickScope.second, game.second),
              ])
                TvMenuTile(
                  leading: SportsLogo(
                      url: team.logoUrl,
                      size: 36,
                      fallback: team.abbreviation,
                      color: team.color),
                  title: tr('Always for the {shortName}',
                      {'shortName': team.shortName}),
                  subtitle:
                      tr('Best for a regular channel, like a regional network'),
                  onTap: () => Navigator.of(context).pop(scope),
                ),
          ],
        ),
      ),
    );
  }
}

class _ChannelPickerScreen extends StatefulWidget {
  const _ChannelPickerScreen({required this.game, required this.matcher});
  final SportsGame game;
  final SportsChannelMatcher matcher;

  @override
  State<_ChannelPickerScreen> createState() => _ChannelPickerScreenState();
}

class _ChannelPickerScreenState extends State<_ChannelPickerScreen> {
  final _controller = TextEditingController();
  late final List<FocusNode> _chipNodes;
  late final FocusNode _fieldNode = FocusNode(onKeyEvent: _onFieldKey);
  final _firstResult = FocusNode();
  late String _query;
  late final List<String> _suggestions;

  @override
  void initState() {
    super.initState();
    final g = widget.game;

    String lastName(SportsTeam t) =>
        t.name.split(' ').where((w) => w.length > 3).lastOrNull ?? t.name;
    _suggestions = (g.isEventOnly
            ? {
                g.league.name,
                g.league.shortName,
                ...g.broadcasts.take(4),
              }
            : g.league.kind == SportsKind.fight ||
                    g.league.kind == SportsKind.tennis
                ? {
                    lastName(g.second),
                    lastName(g.first),
                    g.league.shortName,
                    ...g.broadcasts.take(4),
                  }
                : {
                    g.first.shortName,
                    g.second.shortName,

                    if (g.first.abbreviation.trim().length >= 2 &&
                        g.second.abbreviation.trim().length >= 2)
                      '${g.first.abbreviation.trim()} '
                          '${g.second.abbreviation.trim()}',
                    g.league.shortName,
                    ...g.broadcasts.take(4),
                  })
        .toList();
    _chipNodes = [for (final _ in _suggestions) FocusNode()];
    _query = _suggestions.first == g.first.shortName
        ? g.second.shortName
        : _suggestions.first;
    _controller.text = _query;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _chipNodes[_suggestions.indexOf(_query)].requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final n in _chipNodes) {
      n.dispose();
    }
    _fieldNode.dispose();
    _firstResult.dispose();
    super.dispose();
  }

  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (TvTextFieldGate.isEditing(node)) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_firstResult.context == null) return KeyEventResult.ignored;
      _firstResult.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      final i = _suggestions.indexOf(_query);
      _chipNodes[i < 0 ? 0 : i].requestFocus();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _setQuery(String q) {
    _controller.text = q;
    setState(() => _query = q);
  }

  Widget _gameHeader(BuildContext context) {
    final g = widget.game;
    final status =
        g.state == GameState.pre ? _timeLabel(g.start) : trSports(g.statusText);
    Widget crest(String? url, String? fallback) =>
        SportsLogo(url: url, size: 40, fallback: fallback);
    return Row(
      children: [
        if (g.isEventOnly)
          crest(g.league.logoUrl, g.league.shortName)
        else ...[
          crest(g.first.logoUrl, g.first.abbreviation),
          const SizedBox(width: 6),
          crest(g.second.logoUrl, g.second.abbreviation),
        ],
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(g.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700)),
              Text('${g.league.shortName}  ·  $status',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }

  OutlineInputBorder _pill(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide(color: color, width: width),
      );

  String? _resultsFor;
  List<Channel> _results = const [];

  @override
  Widget build(BuildContext context) {
    if (_resultsFor != _query) {
      _resultsFor = _query;
      _results = widget.matcher.search(_query);
    }
    final results = _results;
    final epg = context.read<EpgService>();
    final playlists = context.read<PlaylistManager>();

    final namePlaylists = playlists.profiles.length > 1;
    return SportsScreenFrame(
        child: withTvThemeIfNeeded(
      context,
      (context) => SettingsScaffold(

        wide: true,
        title: tr('Pick the channel'),
        body: Stack(
          children: [
            Positioned.fill(
              child: SportsBackdrop(
                  logoUrl: widget.game.league.logoUrl,
                  league: widget.game.league),
            ),
            Positioned.fill(child: _TeamGlow(game: widget.game)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [

                  if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                    _gameHeader(context),
                    const SizedBox(height: 12),
                  ],
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final (i, s) in _suggestions.indexed)
                          SportsChip(
                            focusNode: _chipNodes[i],
                            label: s,
                            selected: _query == s,
                            compact: true,
                            onFocus: () {},
                            onTap: () => _setQuery(s),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),

                  TvTextFieldGate(
                    focusNode: _fieldNode,
                    builder: (context, readOnly) => TextField(
                      controller: _controller,
                      focusNode: _fieldNode,
                      readOnly: readOnly,
                      style: const TextStyle(fontSize: 15),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.06),
                        prefixIcon: const Icon(Icons.search, size: 20),
                        hintText: tr('Search channels'),
                        border: _pill(Colors.white24),
                        enabledBorder: _pill(Colors.white24),
                        focusedBorder:
                            _pill(Theme.of(context).colorScheme.primary, 2),
                      ),
                      onChanged: (v) => setState(() => _query = v),

                      onSubmitted: (_) {
                        if (_firstResult.context != null) {
                          _firstResult.requestFocus();
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(

                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: GlassRowScope(
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                            child: Text(
                                results.isEmpty
                                    ? tr('No channels match "{query}"',
                                        {'query': _query})
                                    : tr('{results}{p} channels', {
                                        'results': results.length,
                                        'p': results.length >= 200 ? '+' : ''
                                      }),
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 12)),
                          ),
                          Expanded(
                            child: ListView.builder(
                              padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                              itemCount: results.length,
                              itemBuilder: (context, i) {
                                final c = results[i];
                                final now =
                                    epg.getCurrentProgram(c.epgId)?.title;
                                final name = namePlaylists
                                    ? playlists
                                        .playlistNameFor(c.playlistId)
                                        .trim()
                                    : '';
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: TvMenuTile(
                                    focusNode: i == 0 ? _firstResult : null,
                                    titleMaxLines: 2,
                                    leading: _ChannelLogo(channel: c),
                                    title: c.name,
                                    subtitle: now == null
                                        ? c.group
                                        : tr('{group} · Now: {now}',
                                            {'group': c.group, 'now': now}),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (playlists.isInHiddenGroup(c)) ...[
                                          const HiddenChannelTag(),
                                          const SizedBox(width: 4),
                                        ],
                                        if (name.isNotEmpty)
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 180),
                                            child: GoldTag(label: name),
                                          ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.chevron_right,
                                            color: Colors.white54),
                                      ],
                                    ),
                                    onTap: () => Navigator.of(context).pop(c),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      )),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ));
  }
}
