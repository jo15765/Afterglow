import '../utils/refined_finish.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../utils/constants.dart';
import '../utils/time_format.dart';
import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/sports.dart';
import '../services/epg_service.dart';
import '../services/app_preferences.dart';
import '../services/playback_service.dart';
import '../services/playing_game.dart';
import '../services/playlist_manager.dart';
import '../services/sports_channel_library.dart';
import '../services/sports_channel_matcher.dart';
import '../services/sports_follows.dart';
import '../services/sports_service.dart';
import '../services/storage_service.dart';
import '../screens/sports_live_list_screen.dart';
import '../screens/sports_screen.dart' show pickChannelForGame;
import 'hidden_channel_tag.dart';
import 'hold_to_activate.dart';
import 'sports_widgets.dart';

class PlayerSidePanel extends StatefulWidget {
  const PlayerSidePanel(
      {super.key,
      required this.current,
      required this.onClose,
      this.onPlay,
      this.startOnFavourites = false});

  final Channel current;
  final VoidCallback onClose;

  final Future<void> Function(Channel)? onPlay;

  final bool startOnFavourites;

  static const double width = 400;

  @override
  State<PlayerSidePanel> createState() => _PlayerSidePanelState();
}

enum _PanelTab { game, recent, favourites, teams, live }

class _PlayerSidePanelState extends State<PlayerSidePanel> {
  static const double _rowHeight = 64;

  static _PanelTab _lastTab = _PanelTab.recent;

  final FocusNode _focus = FocusNode(debugLabel: 'player-side-panel');
  final ScrollController _scroll = ScrollController();
  late _PanelTab _tab =
      widget.startOnFavourites ? _PanelTab.favourites : _lastTab;
  final Map<_PanelTab, int> _index = {for (final t in _PanelTab.values) t: 0};

  bool _moved = false;

  List<Channel> _favourites = const [];
  int? _favouritesSeen;

  bool _favouritesMixed = false;

  List<SportsGame> _teamGames = const [];
  List<SportsGame> _liveGames = const [];
  Map<String, List<ChannelMatch>> _matches = const {};
  PlayingGame? _playing;
  bool _sportsLoading = true;
  bool _hasFollows = false;
  bool _hideScores = false;
  String? _message;
  Timer? _poll;

  bool _selectDown = false;
  bool _holdFired = false;
  final Stopwatch _held = Stopwatch();
  static const _holdDuration = Duration(milliseconds: 550);

  late final bool _zapOnMove = context.read<AppPreferences>().panelZapOnMove;
  late final bool _keepOpen =
      _zapOnMove || context.read<AppPreferences>().panelKeepOpen;
  Timer? _zapTimer;

  List<Channel>? _recentFrozen;

  @override
  void initState() {
    super.initState();
    if (_keepOpen) {
      final frozen = [widget.current, ..._freshRecent()];
      _recentFrozen = frozen;

      if (frozen.length > 1) _index[_PanelTab.recent] = 1;
    }
    _readFavourites();

    final cached =
        PlayingGame.on(widget.current.id, maxAge: const Duration(minutes: 10));
    if (cached != null) _showPlaying(cached);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });

    if (_shown == _PanelTab.favourites) _reveal();
    unawaited(_loadFavourites());
    unawaited(_loadSports());
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) unawaited(_loadSports());
    });
  }

  @override
  void didUpdateWidget(PlayerSidePanel oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_keepOpen && oldWidget.current.id != widget.current.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_focus.hasFocus) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _zapTimer?.cancel();
    _poll?.cancel();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_PanelTab> get _tabs => [
        if (_playing != null) _PanelTab.game,
        _PanelTab.recent,
        _PanelTab.favourites,

        if (!_sportsOff) ...[_PanelTab.teams, _PanelTab.live],
      ];

  bool get _sportsOff => context.read<StorageService>().getSportsOff();

  _PanelTab get _shown =>
      _tab == _PanelTab.game && _playing == null ? _PanelTab.recent : _tab;

  bool get _channelTab =>
      _shown == _PanelTab.recent || _shown == _PanelTab.favourites;

  static String _label(_PanelTab t) => switch (t) {
        _PanelTab.game => tr('This game'),
        _PanelTab.recent => tr('Last channels'),
        _PanelTab.favourites => tr('Favourites'),
        _PanelTab.teams => tr('My Teams'),
        _PanelTab.live => tr('Live now'),
      };

  void _readFavourites() {
    final playlist = context.read<PlaylistManager>();
    _favouritesSeen = playlist.favoritesVersion;
    final list = playlist.orderedFavoriteLiveChannels(
        mixPlaylists: context.read<AppPreferences>().mixFavoritePlaylists);
    _favourites = list;
    _favouritesMixed = list.map((c) => c.playlistId).toSet().length > 1;
    if (!_moved) {
      final at = list.indexWhere((c) => c.id == widget.current.id);
      _index[_PanelTab.favourites] = at < 0 ? 0 : at;
    } else if (_index[_PanelTab.favourites]! >= list.length) {
      _index[_PanelTab.favourites] = list.isEmpty ? 0 : list.length - 1;
    }
  }

  Future<void> _loadFavourites() async {
    await context.read<PlaylistManager>().ensureLiveChannelsLoaded();
    if (!mounted) return;
    setState(_readFavourites);
    if (_shown == _PanelTab.favourites && !_moved) _reveal();
  }

  List<Channel> get _recent => _recentFrozen ?? _freshRecent();

  List<Channel> _freshRecent() {
    final seen = <String>{widget.current.id};
    final out = <Channel>[];
    for (final c in context.read<PlaybackService>().recentlyPlayed) {
      if (!c.isLive || !seen.add(c.id)) continue;
      out.add(c);
      if (out.length >= 15) break;
    }
    return out;
  }

  int get _count => switch (_shown) {

        _PanelTab.game => _playing == null ? 0 : _playing!.sources.length + 1,
        _PanelTab.recent => _recent.length,
        _PanelTab.favourites => _favourites.length,
        _PanelTab.teams => _teamGames.length,
        _PanelTab.live => _liveGames.length,
      };

  SportsGame? get _selectedGame {
    final tab = _shown;
    if (tab == _PanelTab.game) return _playing?.game;
    if (_channelTab) return null;
    final games = tab == _PanelTab.teams ? _teamGames : _liveGames;
    final i = _index[tab]!;
    return i < games.length ? games[i] : null;
  }

  Future<void> _loadSports() async {
    final storage = context.read<StorageService>();
    if (storage.getSportsOff()) return;
    final follows = SportsFollows.load(storage);
    final saved = savedSportsLeagues(storage);
    final leagues = <String, SportsLeague>{
      for (final l in saved) l.id: l,
      for (final t in follows.teams)
        if (sportsLeagueById(t.leagueId) case final l?) l.id: l,
    };
    final games = await SportsService.instance
        .gamesForDay(leagues.values.toList(), DateTime.now());
    if (!mounted) return;
    int byState(SportsGame g) => switch (g.state) {
          GameState.live => 0,
          GameState.pre => 1,
          GameState.post => 2,
        };
    final team = games.where(follows.involves).toList()
      ..sort((a, b) {
        final s = byState(a).compareTo(byState(b));
        return s != 0 ? s : a.start.compareTo(b.start);
      });
    final savedIds = {for (final l in saved) l.id};

    final favoriteId = favoriteSportsLeague(storage)?.id;
    int rank(SportsGame g) =>
        (g.league.id == favoriteId ? 0 : 2) + (follows.involves(g) ? 0 : 1);
    final live = [
      for (var r = 0; r < 4; r++)
        ...games.where((g) =>
            g.state == GameState.live &&
            savedIds.contains(g.league.id) &&
            rank(g) == r),
    ];

    final nearby = PlayingGame.nearby(games, DateTime.now());
    setState(() {
      _teamGames = team;
      _liveGames = live;
      _hasFollows = !follows.isEmpty;
      _hideScores = storage.getSportsHideScores();
      _sportsLoading = false;
      for (final t in [_PanelTab.teams, _PanelTab.live]) {
        final n = t == _PanelTab.teams ? team.length : live.length;
        if (_index[t]! >= n) _index[t] = n == 0 ? 0 : n - 1;
      }
    });

    final playlist = context.read<PlaylistManager>();
    final matcher = SportsChannelMatcher.shared(context.read<EpgService>());
    await playlist.ensureLiveChannelsLoaded();
    if (!mounted) return;
    final channels = playlist.sportsChannels();
    await matcher.prepare(channels, hidden: playlist.sportsHiddenChannels());
    if (!mounted) return;
    final picks = SportsChannelPicks.load(storage);
    final wanted = {...team, ...live, ...nearby}.toList();
    final matches = await matcher.matchDay(wanted, picks);
    if (!mounted) return;

    SportsChannelLists(storage)
        .mergeAddedSources(wanted, matches, channels, picks);

    final found = PlayingGame.record(
        widget.current.id, gameOnChannel(widget.current, nearby, matches));
    setState(() {
      _matches = matches;
      if (found == null) {
        _playing = null;
      } else {
        _showPlaying(found);
      }
    });
  }

  void _showPlaying(PlayingGame p) {
    _playing = p;
    final n = p.sources.length;
    if (!_moved && !widget.startOnFavourites) {
      final at = p.sources.indexWhere((m) => m.channel.id == p.channelId);
      _tab = _PanelTab.game;
      _index[_PanelTab.game] = at < 0 ? 0 : at;
      _reveal();
    } else if (_index[_PanelTab.game]! > n) {

      _index[_PanelTab.game] = n;
    }
  }

  void _select(_PanelTab tab, int index) {
    setState(() {
      _moved = true;
      _tab = tab;
      if (!widget.startOnFavourites) _lastTab = tab;
      _index[tab] = index;
      _message = null;
    });
    _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final top = _index[_shown]! * _rowHeight;
      if (top < pos.pixels) {
        _scroll.jumpTo(top);
      } else if (top + _rowHeight > pos.pixels + pos.viewportDimension) {
        _scroll.jumpTo((top + _rowHeight - pos.viewportDimension)
            .clamp(0.0, pos.maxScrollExtent));
      }
    });
  }

  void _switchTab(_PanelTab tab) {
    if (tab == _shown) return;
    _zapTimer?.cancel();
    if (_scroll.hasClients) _scroll.jumpTo(0);

    _select(
        tab,
        tab == _PanelTab.game || tab == _PanelTab.favourites
            ? _index[tab]!
            : 0);
  }

  void _stepTab(int delta) {
    final tabs = _tabs;
    final next = tabs.indexOf(_shown) + delta;
    if (next >= 0 && next < tabs.length) _switchTab(tabs[next]);
  }

  Future<void> _activate({bool fromMove = false}) async {
    _zapTimer?.cancel();
    final tab = _shown;
    final i = _index[tab]!;
    Channel? channel;
    if (tab == _PanelTab.game) {
      final p = _playing;
      if (p == null) return;
      if (i == p.sources.length) {

        if (!fromMove) unawaited(_findChannel(p.game));
        return;
      }
      if (i > p.sources.length) return;
      channel = p.sources[i].channel;
      if (channel.id == widget.current.id) {
        if (!fromMove) widget.onClose();
        return;
      }

      if (channel.id != p.sources.first.channel.id) {
        unawaited(SportsChannelPicks.load(context.read<StorageService>())
            .pickForGame(p.game, channel.id));
      }
    } else if (tab == _PanelTab.recent) {
      final recent = _recent;
      if (i < recent.length) channel = recent[i];
    } else if (tab == _PanelTab.favourites) {
      final favourites = _favourites;
      if (i >= favourites.length) return;
      channel = favourites[i];

      if (channel.id == widget.current.id) {
        if (!fromMove) widget.onClose();
        return;
      }
    } else {
      final game = _selectedGame;
      if (game == null) return;
      channel =
          _matches[SportsChannelPicks.eventKey(game)]?.firstOrNull?.channel;
      if (channel == null) {
        if (fromMove) return;
        final why = SportsChannelMatcher.sharedWhyNoMatch(game);
        setState(() =>
            _message = why?.reason ?? tr('No channel found for this game'));
        return;
      }
    }
    if (channel == null) return;
    if (!_keepOpen) {
      widget.onClose();
    } else if (channel.id == widget.current.id) {

      if (!fromMove) widget.onClose();
      return;
    }
    await _play(channel);
  }

  Future<void> _findChannel(SportsGame game) async {
    final matcher = SportsChannelMatcher.shared(context.read<EpgService>());
    final channel = await pickChannelForGame(context, game, matcher);
    if (!mounted) return;
    if (channel == null) {
      _focus.requestFocus();
      return;
    }
    PlayingGame.forget(widget.current.id);
    if (!_keepOpen) widget.onClose();
    if (channel.id != widget.current.id) await _play(channel);

    if (_keepOpen && mounted) unawaited(_loadSports());
  }

  void _scheduleZap() {
    if (!_zapOnMove) return;
    _zapTimer?.cancel();
    _zapTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) unawaited(_activate(fromMove: true));
    });
  }

  Future<void> _openStats() async {
    final g = _selectedGame;
    if (g == null) return;
    final onGame = _shown == _PanelTab.game;
    final sources = onGame
        ? _playing!.sources
        : _matches[SportsChannelPicks.eventKey(g)] ?? const <ChannelMatch>[];
    final size = MediaQuery.sizeOf(context);
    final channel = await showDialog<Channel>(
      context: context,
      barrierColor: Colors.transparent,

      useSafeArea: context.read<AppPreferences>().isTelevision ||
          size.width <= size.height,

      builder: (_) => SwallowHeldActivate(
        child: SportsGameDetailsDialog(
          game: g,
          matches: sources,
          hideScores: _hideScores,
          overStream: true,
        ),
      ),
    );
    if (!mounted) return;
    if (channel == null) {
      _focus.requestFocus();
      return;
    }

    if (onGame &&
        channel.id != widget.current.id &&
        channel.id != sources.first.channel.id) {
      unawaited(SportsChannelPicks.load(context.read<StorageService>())
          .pickForGame(g, channel.id));
    }
    if (_keepOpen) {
      _focus.requestFocus();
    } else {
      widget.onClose();
    }
    if (channel.id != widget.current.id) await _play(channel);
  }

  Future<void> _play(Channel channel) {
    final play = widget.onPlay;
    return play != null
        ? play(channel)
        : context.read<PlaybackService>().play(channel);
  }

  static bool _isSelect(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  KeyEventResult _onSelectKey(KeyEvent event) {
    _moved = true;
    if (_channelTab) {
      if (event is KeyDownEvent) unawaited(_activate());
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      _selectDown = true;
      _holdFired = false;
      _held
        ..reset()
        ..start();
    } else if (event is KeyRepeatEvent) {
      if (_selectDown && !_holdFired && _held.elapsed >= _holdDuration) {
        _holdFired = true;
        unawaited(_openStats());
      }
    } else if (event is KeyUpEvent) {

      final tap = _selectDown && !_holdFired;
      _selectDown = false;
      _held.stop();
      if (tap) unawaited(_activate());
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_isSelect(event.logicalKey)) return _onSelectKey(event);
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onClose();
      return KeyEventResult.handled;
    }
    final tab = _shown;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_index[tab]! > 0) {
        _select(tab, _index[tab]! - 1);
        _scheduleZap();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_index[tab]! < _count - 1) {
        _select(tab, _index[tab]! + 1);
        _scheduleZap();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (event is KeyDownEvent) _stepTab(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent) _stepTab(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    context.watch<PlaybackService>();
    final epg = context.watch<EpgService>();

    if (context.select<PlaylistManager, int>((p) => p.favoritesVersion) !=
        _favouritesSeen) {
      _readFavourites();
    }
    final shown = _shown;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Material(
        color: RefinedFinish.surface(
            context, Colors.black.withValues(alpha: 0.62)),
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                child: Row(
                  children: [
                    for (final t in _tabs)
                      Expanded(
                        child: InkWell(
                          canRequestFocus: false,
                          onTap: () => _switchTab(t),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                vertical: 8, horizontal: 2),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: t == shown ? accent : Colors.white24,
                                  width: t == shown ? 3 : 1,
                                ),
                              ),
                            ),

                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _label(t),
                                maxLines: 1,
                                style: TextStyle(
                                  color: t == shown ? accent : Colors.white70,
                                  fontSize: 14,
                                  fontWeight: t == shown
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(child: _buildList(accent, epg)),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(_message!,
                      style: const TextStyle(
                          color: Colors.orangeAccent, fontSize: 13)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  _channelTab
                      ? tr('◀ ▶ tabs  ·  OK to watch  ·  Back to close')
                      : tr(
                          '◀ ▶ tabs  ·  OK to watch  ·  Hold OK for stats  ·  Back to close'),
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14)),
        ),
      );

  Widget _channelLogo(Channel c) => SizedBox(
        width: 36,
        height: 36,
        child: (c.logoUrl != null && c.logoUrl!.isNotEmpty)
            ? CachedNetworkImage(
                imageUrl: c.logoUrl!,
                fit: BoxFit.contain,

                memCacheWidth: 160,
                errorWidget: (_, __, ___) =>
                    const Icon(Icons.tv, color: Colors.white54))
            : const Icon(Icons.tv, color: Colors.white54),
      );

  Widget _buildList(Color accent, EpgService epg) {
    final tab = _shown;
    if (tab == _PanelTab.game) return _buildGame(_playing!, accent, epg);
    if (tab == _PanelTab.recent) {
      final recent = _recent;
      if (recent.isEmpty) {
        return _empty(tr('No other live channels watched yet this session.'));
      }
      return _list(recent.length, accent, (i) {
        final c = recent[i];
        return Row(
          children: [
            _channelLogo(c),
            const SizedBox(width: 12),
            Expanded(
              child: _twoLines(
                  c.name, epg.getCurrentProgram(c.epgId)?.title ?? ''),
            ),
            if (c.id == widget.current.id) ...[
              const SizedBox(width: 6),
              _watchingTag(accent),
            ],
          ],
        );
      });
    }
    if (tab == _PanelTab.favourites) {
      final favourites = _favourites;
      if (favourites.isEmpty) return _empty(tr('No favourites yet.'));
      final playlists = context.read<PlaylistManager>();
      return _list(favourites.length, accent, (i) {
        final c = favourites[i];
        final program = epg.getCurrentProgram(c.epgId)?.title ?? '';
        final sub = [
          if (_favouritesMixed) playlists.playlistNameFor(c.playlistId).trim(),
          program,
        ].where((s) => s.isNotEmpty).join('  ·  ');
        return Row(
          children: [
            _channelLogo(c),
            const SizedBox(width: 12),
            Expanded(child: _twoLines(c.name, sub)),
            if (c.id == widget.current.id) ...[
              const SizedBox(width: 6),
              _watchingTag(accent),
            ],
          ],
        );
      });
    }
    if (_sportsLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final games = tab == _PanelTab.teams ? _teamGames : _liveGames;
    if (games.isEmpty) {
      return _empty(tab == _PanelTab.teams
          ? (_hasFollows
              ? tr('None of your teams play today.')
              : tr('Follow teams from {tab} > Standings to see them here.',
                  {'tab': AppConstants.sportsTabName}))
          : tr('No games from your leagues are live right now.'));
    }
    return _list(games.length, accent, (i) => _gameRow(games[i]));
  }

  Widget _buildGame(PlayingGame p, Color accent, EpgService epg) {
    final playlists = context.read<PlaylistManager>();

    final mixed = p.sources.map((m) => m.channel.playlistId).toSet().length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: _rowHeight,
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white24)),
          ),
          child: _gameRow(p.game, withChannel: false),
        ),
        Expanded(
          child: _list(p.sources.length + 1, accent, (i) {
            if (i == p.sources.length) return _findRow();
            final m = p.sources[i];
            final c = m.channel;
            final program = epg.getCurrentProgram(c.epgId)?.title ?? '';
            final why = m.detail == null || m.reason == MatchReason.name
                ? m.reason.label
                : '${m.reason.label} · ${m.detail}';
            final sub = [
              if (mixed) playlists.playlistNameFor(c.playlistId).trim(),
              program.isNotEmpty ? program : why,
            ].where((s) => s.isNotEmpty).join('  ·  ');
            return Row(
              children: [
                _channelLogo(c),
                const SizedBox(width: 12),
                Expanded(child: _twoLines(c.name, sub)),
                if (playlists.isInHiddenGroup(c)) ...[
                  const SizedBox(width: 6),
                  const HiddenChannelTag(),
                ],
                if (c.id == widget.current.id) ...[
                  const SizedBox(width: 6),
                  _watchingTag(accent),
                ],
              ],
            );
          }),
        ),
        if (p.sources.length == 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(tr('No other source found for this game.'),
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ),
      ],
    );
  }

  Widget _findRow() => Row(
        children: [
          const SizedBox(
              width: 36,
              height: 36,
              child: Icon(Icons.search, color: Colors.white70)),
          const SizedBox(width: 12),
          Expanded(
              child: _twoLines(tr('Choose a different channel'),
                  tr('Search your channels — it can be remembered for this game or team'))),
        ],
      );

  Widget _watchingTag(Color accent) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: accent),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(tr('Watching').toUpperCase(),
            style: TextStyle(
                color: accent, fontSize: 10, fontWeight: FontWeight.w800)),
      );

  Widget _list(int count, Color accent, Widget Function(int i) row) =>
      ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: count,
        itemExtent: _rowHeight,
        itemBuilder: (context, i) {
          final tab = _shown;
          final selected = i == _index[tab];
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: InkWell(
              canRequestFocus: false,
              onTap: () {
                _select(tab, i);
                unawaited(_activate());
              },
              onLongPress: _channelTab
                  ? null
                  : () {
                      _select(tab, i);
                      unawaited(_openStats());
                    },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: selected
                      ? Color.lerp(Colors.black, accent, 0.25)
                      : Colors.transparent,
                  border: Border.all(
                      color: selected ? accent : Colors.transparent, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: row(i),
              ),
            ),
          );
        },
      );

  Widget _twoLines(String top, String bottom, {List<InlineSpan>? topSpans}) =>
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
              TextSpan(text: topSpans == null ? top : null, children: topSpans),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          if (bottom.isNotEmpty)
            Text(bottom,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
        ],
      );

  Widget _gameRow(SportsGame g, {bool withChannel = true}) {
    final status = switch (g.state) {
      GameState.pre => TimeFormat.hm.format(g.start.toLocal()),
      _ => trSports(g.statusText),
    };
    final showScore =
        !_hideScores && g.state != GameState.pre && !g.isEventOnly;
    final title = g.isEventOnly
        ? g.title
        : showScore
            ? '${g.first.abbreviation} ${g.first.score ?? ''}  -  ${g.second.score ?? ''} ${g.second.abbreviation}'
            : '${g.first.abbreviation} ${tr(g.joiner)} ${g.second.abbreviation}';

    final scoreStyle = TextStyle(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w800);
    final channel = withChannel
        ? _matches[SportsChannelPicks.eventKey(g)]?.firstOrNull?.channel
        : null;
    final sub = [
      g.league.shortName,
      status,
      if (channel != null) channel.name,
    ].join('  ·  ');

    Widget team(SportsTeam t) => SizedBox(
          width: 34,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SportsLogo(
                  url: t.logoUrl,
                  size: 28,
                  fallback: t.abbreviation,
                  color: t.color),
              if (showScore)
                Text(t.score ?? '',
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70)),
            ],
          ),
        );
    return Row(
      children: [
        if (g.isEventOnly)
          SportsLogo(
              url: g.league.logoUrl, size: 32, fallback: g.league.shortName)
        else ...[
          team(g.first),
          const SizedBox(width: 2),
          team(g.second),
        ],
        const SizedBox(width: 10),
        if (g.state == GameState.live) ...[
          const Icon(Icons.circle, color: Colors.redAccent, size: 8),
          const SizedBox(width: 6),
        ],
        Expanded(
            child: _twoLines(title, sub,
                topSpans: showScore
                    ? [
                        TextSpan(text: '${g.first.abbreviation} '),
                        TextSpan(text: g.first.score ?? '', style: scoreStyle),
                        const TextSpan(text: '  -  '),
                        TextSpan(text: g.second.score ?? '', style: scoreStyle),
                        TextSpan(text: ' ${g.second.abbreviation}'),
                      ]
                    : null)),
      ],
    );
  }
}

class PlayerSidePanelTab extends StatelessWidget {
  const PlayerSidePanelTab({
    super.key,
    required this.onTap,
    this.rightEdge = false,
    this.icon = Icons.view_list_rounded,
    this.label,
  });

  final VoidCallback onTap;
  final bool rightEdge;
  final IconData icon;

  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: rightEdge
                ? const EdgeInsets.fromLTRB(10, 18, 8, 18)
                : const EdgeInsets.fromLTRB(8, 18, 10, 18),
            decoration: RefinedFinish.decorate(
                context,
                BoxDecoration(
                  color: RefinedFinish.surface(
                      context, Colors.black.withValues(alpha: 0.62)),
                  borderRadius: rightEdge
                      ? const BorderRadius.horizontal(left: Radius.circular(24))
                      : const BorderRadius.horizontal(
                          right: Radius.circular(24)),
                  border: Border.all(color: Colors.white24),
                )),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: scheme.primary, size: 24),
                const SizedBox(height: 4),
                Icon(rightEdge ? Icons.chevron_left : Icons.chevron_right,
                    color: Colors.white70, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
