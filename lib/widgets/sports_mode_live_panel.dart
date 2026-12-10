import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/app_preferences.dart';
import '../services/epg_service.dart';
import '../services/playback_service.dart';
import '../services/playlist_manager.dart';
import '../services/storage_service.dart';
import '../utils/live_group_sort.dart';
import '../utils/time_format.dart';
import 'connection_badge.dart';
import 'roll_down_menu.dart';
import 'sports_widgets.dart';

/// A game playing now and its matched channels, as a groups-column row
/// ([SportsModeLivePanel.liveGames]).
typedef LivePanelGame = ({
  String id,
  String title,
  String? note,
  List<Channel> channels
});

/// Sports Mode's own Live TV (owner, 2026-10-28): a groups column that pushes
/// the sports page right and a see-through channel guide over it, so channels
/// can be browsed without leaving Sports Mode. OK on a channel = full screen,
/// Back from there returns here with both still open. Back walks guide ->
/// groups -> closed ([back]).
///
/// Deliberately not the TV home's live list (TvHomeScreen is untouched): one
/// focus node per column with its own index, fixed-extent lazy lists and
/// `jumpTo`, so a big group costs only the rows on screen (NOTES.md §10).
class SportsModeLivePanel extends StatefulWidget {
  const SportsModeLivePanel({
    super.key,
    required this.onPlay,
    this.onLeft,
    this.onOpenFull,
    this.onRight,
    this.current,
    this.liveGames,
    this.onHighlight,
    this.showConnections = false,
  });

  /// Multiview's picker: each channel row shows its playlist (2+ shown) and
  /// that account's connections in use ([ConnectionSourceTag]), like the
  /// Search and add list (owner, 2026-12-03, Apple TV 1144: "I don't see
  /// the connection check in multiview").
  final bool showConnections;

  /// The remote stayed on a channel (Settings > Preview on highlight, as in
  /// the full Live TV): play it in the preview. Null = OK only (Multiview).
  final void Function(Channel channel, List<Channel> list)? onHighlight;

  /// Multiview: one group per game playing now (its matched channels) under
  /// Favourites, for a quick channel swap (owner, 2026-11-03). Null = none.
  final Future<List<LivePanelGame>> Function()? liveGames;

  /// The channel to open the guide on and mark as playing; null = the main
  /// player's live channel. Multiview passes the screen's own channel.
  final Channel? current;

  /// Right from the groups with no guide open: into the sports page (owner,
  /// 2026-10-29: OK opens a group's guide, Right means "go right").
  final VoidCallback? onRight;

  /// OK on a channel: full screen, [list] being the guide's channels (CH+/-).
  final Future<void> Function(Channel channel, List<Channel> list) onPlay;

  /// Left from the groups column (the rail).
  final VoidCallback? onLeft;

  /// "Open full Live TV": the regular TV home, for everything not here.
  /// Null = no such row (Multiview's channel picker).
  final VoidCallback? onOpenFull;

  static const groupsWidth = 230.0;
  static const guideWidth = 440.0;

  @override
  State<SportsModeLivePanel> createState() => SportsModeLivePanelState();
}

/// One groups-column row: the full Live TV link, Favourites, an own group or
/// a playlist's group.
class _Group {
  const _Group(this.key, this.title, this.icon,
      {this.playlistId, this.playlistName});
  final String key;
  final String title;
  final IconData icon;
  final String? playlistId;
  final String? playlistName;
}

const _fullKey = 'full';
const _favoritesKey = 'favorites';
const _liveKey = 'livegames';
const _playlistsKey = 'playlists';

class SportsModeLivePanelState extends State<SportsModeLivePanel> {
  // Remembered for the app session, like the TV home's last group.
  static String? _lastGroupKey;
  static int _lastChannelIndex = 0;

  final _groupsNode = FocusNode(debugLabel: 'sports-live-groups');
  final _guideNode = FocusNode(debugLabel: 'sports-live-guide');
  final _groupsScroll = ScrollController();
  final _guideScroll = ScrollController();

  static const _groupExtent = 46.0;
  static const _channelExtent = 64.0;

  int _groupIndex = 0;
  int _channelIndex = 0;

  /// Bumped by an Up / Down step: only the rows' highlight listens. A
  /// setState per step rebuilt the panel, which lists every group and the
  /// open group's channels again (27k channels on the Homatics: Multiview's
  /// guide stuttered, 2026-11-13).
  final _stepTick = ValueNotifier<int>(0);
  late final _groupsRepaint = Listenable.merge([_stepTick, _groupsNode]);
  late final _guideRepaint = Listenable.merge([_stepTick, _guideNode]);

  /// The group the guide shows (null = guide closed).
  String? _openKey;

  List<_Group> _groups = const [];
  List<Channel> _channels = const [];
  List<LivePanelGame> _games = const [];

  /// Live now's guide: each row's game ("A vs B · 16' · 3 sources").
  final Map<String, String> _liveLabels = {};

  /// Live now lists one row per game on its best channel (owner,
  /// 2026-11-03: every source of every game was too long); hold OK on one
  /// = that game's sources ([_liveGameId]), Back/Left = the games again.
  String? _liveGameId;
  final List<String> _liveRowGames = [];
  bool _liveOkDown = false;
  bool _liveOkHeld = false;

  bool get _liveSummary => _openKey == _liveKey && _liveGameId == null;

  bool get guideOpen => _openKey != null;

  Channel? get _current =>
      widget.current ?? context.read<PlaybackService>().liveChannel;

  @override
  void initState() {
    super.initState();
    _groupsNode.addListener(_repaint);
    _guideNode.addListener(_repaint);
    // Sports Mode can be the root: the live lists load after launch.
    context.read<PlaylistManager>().ensureLiveChannelsLoaded();
    _loadGames();
  }

  Future<void> _loadGames() async {
    final load = widget.liveGames;
    if (load == null) return;
    List<LivePanelGame> games;
    try {
      games = await load();
    } catch (_) {
      return;
    }
    if (!mounted || games.isEmpty) return;
    // Keep the highlighted group where it is (the rows above it move).
    final key = _groups.isEmpty
        ? null
        : _groups[_groupIndex.clamp(0, _groups.length - 1)].key;
    setState(() => _games = games);
    if (key == null) return;
    final i = _groups.indexWhere((g) => g.key == key);
    if (i >= 0) {
      setState(() => _groupIndex = i);
      _keepVisible(_groupsScroll, i, _groupExtent);
    }
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  /// Settings > Show channels while moving through groups: the group the
  /// remote stops on opens in the guide, focus stays in the groups (as in
  /// the full Live TV, same pause). Settings > Preview on highlight: the
  /// channel the remote stops on plays.
  Timer? _followTimer;
  Timer? _highlightTimer;
  static const _followDelay = Duration(milliseconds: 700);
  static const _highlightDelay = Duration(milliseconds: 800);

  void _scheduleFollow() {
    _followTimer?.cancel();
    if (!context.read<AppPreferences>().groupsFollowFocus) return;
    final index = _groupIndex;
    _followTimer = Timer(_followDelay, () {
      if (!mounted || !_groupsNode.hasFocus || _groupIndex != index) return;
      if (index >= _groups.length) return;
      final key = _groups[index].key;
      if (key == _fullKey || key == _playlistsKey || key == _openKey) return;
      _openGroup(index, focus: false);
    });
  }

  void _scheduleHighlight() {
    _highlightTimer?.cancel();
    final onHighlight = widget.onHighlight;
    if (onHighlight == null ||
        _liveSummary ||
        !context.read<AppPreferences>().guideFocusPreview) {
      return;
    }
    final index = _channelIndex;
    final key = _openKey;
    _highlightTimer = Timer(_highlightDelay, () {
      if (!mounted ||
          !_guideNode.hasFocus ||
          _channelIndex != index ||
          _openKey != key ||
          index >= _channels.length) {
        return;
      }
      _lastChannelIndex = index;
      onHighlight(_channels[index], List.of(_channels));
    });
  }

  @override
  void dispose() {
    _followTimer?.cancel();
    _highlightTimer?.cancel();
    _groupsNode.dispose();
    _guideNode.dispose();
    _groupsScroll.dispose();
    _guideScroll.dispose();
    _stepTick.dispose();
    super.dispose();
  }

  /// Focus the groups column on the last group (first open) or the current.
  void focusGroups() {
    _groupsNode.requestFocus();
    _keepVisible(_groupsScroll, _groupIndex, _groupExtent);
  }

  /// The remote's Guide button: the guide on the playing channel's group
  /// (else the last group, else the first channel group), focus on the
  /// playing channel.
  void openGuide() {
    if (_groups.isEmpty) return;
    final playing = _current;
    var index = playing == null
        ? -1
        : _groups.indexWhere(
            (g) => g.key == '${playing.playlistId}::${playing.group}');
    if (index < 0 && _lastGroupKey != null) {
      index = _groups.indexWhere((g) => g.key == _lastGroupKey);
    }
    if (index < 0) index = _groups.indexWhere((g) => g.key != _fullKey);
    if (index < 0) return;
    if (_groupsScroll.hasClients) {
      _keepVisible(_groupsScroll, index, _groupExtent);
    }
    _openGroup(index);
  }

  /// Back to the guide (after full screen), else the groups.
  void focusLast() => guideOpen ? _focusGuide() : focusGroups();

  void _focusGuide() {
    _guideNode.requestFocus();
    _keepVisible(_guideScroll, _channelIndex, _channelExtent);
  }

  /// Back: closes the guide (true), or says the panel should close (false).
  bool back() {
    if (_closeLiveGame()) return true;
    if (guideOpen) {
      setState(() => _openKey = null);
      focusGroups();
      return true;
    }
    return false;
  }

  List<_Group> _buildGroups(PlaylistManager playlist) {
    final prefs = context.read<AppPreferences>();
    final hidden = context.read<StorageService>().getHiddenPlaylistGroups('tv');
    final visible = playlist.tvGroups
        .where((g) => !g.isHidden && !hidden.contains(g.playlistId))
        .toList();
    final sort = prefs.liveGroupSort;
    final ids = visible.map((g) => g.playlistId).toSet();
    final named = ids.length > 1;
    return [
      if (widget.onOpenFull != null)
        _Group(_fullKey, tr('Open full Live TV'), Icons.open_in_new),
      _Group(_favoritesKey, tr('Favorites'), Icons.star),
      // 2+ playlists: jump to one's groups, as in the full Live TV's groups
      // column (owner, 2026-12-03, Multiview: "skip to the next playlist to
      // add a channel there").
      if (named) _Group(_playlistsKey, tr('Playlists'), Icons.playlist_play),
      // One group for every game playing now (owner, 2026-11-03).
      if (_games.isNotEmpty)
        _Group(_liveKey, tr('Live now'), Icons.sensors,
            playlistName: '${_games.length}'),
      for (final title in sort.sorted(playlist.userGroups, (t) => t))
        _Group('my::$title', title, Icons.folder_special_outlined),
      for (final id in ids)
        for (final g in sort.sorted(
            visible.where((g) => g.playlistId == id), (g) => g.title))
          _Group('$id::${g.title}', g.title, Icons.grid_view_rounded,
              playlistId: id,
              playlistName: named ? playlist.playlistNameFor(id) : null),
    ];
  }

  List<Channel> _channelsFor(PlaylistManager playlist, String key) {
    if (key == _favoritesKey) {
      return playlist.orderedFavoriteLiveChannels(
          mixPlaylists: context.read<AppPreferences>().mixFavoritePlaylists);
    }
    if (key == _liveKey) {
      _liveLabels.clear();
      _liveRowGames.clear();
      String label(LivePanelGame g) => g.note == null || g.note!.isEmpty
          ? g.title
          : '${g.title} · ${g.note}';
      final open = _games.where((g) => g.id == _liveGameId).firstOrNull;
      if (open != null) {
        for (final c in open.channels) {
          _liveLabels[c.id] = label(open);
        }
        return open.channels;
      }
      _liveGameId = null;
      final out = <Channel>[];
      for (final game in _games) {
        if (game.channels.isEmpty) continue;
        final best = game.channels.first;
        final n = game.channels.length;
        _liveLabels[best.id] = n > 1
            ? '${label(game)} · ${tr('{n} sources', {'n': n})}'
            : label(game);
        _liveRowGames.add(game.id);
        out.add(best);
      }
      return out;
    }
    final group = _groups.where((g) => g.key == key).firstOrNull;
    if (group == null) return const [];
    return playlist.visibleChannels(
        playlistId: group.playlistId, groupTitle: group.title, category: 'tv');
  }

  void _keepVisible(ScrollController scroll, int index, double extent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final pos = scroll.position;
      final top = index * extent;
      double? to;
      if (top < pos.pixels) {
        to = top;
      } else if (top + extent > pos.pixels + pos.viewportDimension) {
        to = top + extent - pos.viewportDimension;
      }
      if (to != null) {
        scroll.jumpTo(to.clamp(0.0, pos.maxScrollExtent));
      }
    });
  }

  void _openGroup(int index, {bool focus = true}) {
    if (index < 0 || index >= _groups.length) return;
    final group = _groups[index];
    if (group.key == _fullKey) {
      widget.onOpenFull?.call();
      return;
    }
    if (group.key == _playlistsKey) {
      setState(() => _groupIndex = index);
      _showPlaylistJump();
      return;
    }
    final reopen = group.key == _lastGroupKey;
    _liveGameId = null;
    _lastGroupKey = group.key;
    final channels = _channelsFor(context.read<PlaylistManager>(), group.key);
    final playing = _current?.id;
    final playingIndex = channels.indexWhere((c) => c.id == playing);
    setState(() {
      _groupIndex = index;
      _openKey = group.key;
      _channelIndex = playingIndex >= 0
          ? playingIndex
          : reopen
              ? _lastChannelIndex.clamp(
                  0, channels.isEmpty ? 0 : channels.length - 1)
              : 0;
    });
    if (_guideScroll.hasClients) _guideScroll.jumpTo(0);
    if (focus) {
      _focusGuide();
    } else {
      _keepVisible(_guideScroll, _channelIndex, _channelExtent);
    }
  }

  /// The Playlists row, the jump menu's anchor.
  final _playlistsRowKey = GlobalKey(debugLabel: 'sports-live-playlists');

  /// "Jump to playlist": the playlists in the column's order, each with its
  /// groups count (and, in Multiview, its connections in use); the pick puts
  /// the cursor on that playlist's first group (it opens there like any
  /// group the remote stops on).
  Future<void> _showPlaylistJump() async {
    final playlist = context.read<PlaylistManager>();
    final ids = <String>[];
    final counts = <String, int>{};
    for (final g in _groups) {
      final id = g.playlistId;
      if (id == null) continue;
      if (!counts.containsKey(id)) ids.add(id);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    if (ids.isEmpty) return;
    final open = _groups.where((g) => g.key == _openKey).firstOrNull;
    final current = open?.playlistId ?? _current?.playlistId;
    String nameOf(String id) {
      final name = playlist.playlistNameFor(id);
      return name.isEmpty ? tr('Playlist') : name;
    }

    final picked = await showRollDownMenu<String>(
      context,
      anchor: rollDownAnchorOf(_playlistsRowKey.currentContext ?? context),
      centered: false,
      width: 340,
      title: tr('Jump to playlist'),
      focusValue: current != null && ids.contains(current) ? current : null,
      items: [
        for (final id in ids)
          RollDownMenuItem(
            value: id,
            icon: Icons.playlist_play,
            label: nameOf(id),
            subtitle: tr('{n} groups', {'n': counts[id]}),
            selected: id == current,
            trailing:
                widget.showConnections ? ConnectionBadge(playlistId: id) : null,
          ),
      ],
    );
    if (!mounted) return;
    _groupsNode.requestFocus();
    if (picked == null) return;
    final i = _groups.indexWhere((g) => g.playlistId == picked);
    if (i < 0) return;
    _groupIndex = i;
    _stepTick.value++;
    _keepVisible(_groupsScroll, i, _groupExtent);
    _scheduleFollow();
  }

  bool _isActivate(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  int _step(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowDown) return 1;
    if (key == LogicalKeyboardKey.arrowUp) return -1;
    if (key == LogicalKeyboardKey.channelDown ||
        key == LogicalKeyboardKey.pageDown) {
      return 8;
    }
    if (key == LogicalKeyboardKey.channelUp ||
        key == LogicalKeyboardKey.pageUp) {
      return -8;
    }
    return 0;
  }

  KeyEventResult _onGroupsKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final step = _step(key);
    if (step != 0) {
      if (_groups.isEmpty) return KeyEventResult.handled;
      _groupIndex = (_groupIndex + step).clamp(0, _groups.length - 1);
      _stepTick.value++;
      _keepVisible(_groupsScroll, _groupIndex, _groupExtent);
      _scheduleFollow();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      widget.onLeft?.call();
      return KeyEventResult.handled;
    }
    // Right: into the open guide, else into the sports page.
    if (key == LogicalKeyboardKey.arrowRight && event is KeyDownEvent) {
      if (guideOpen) {
        _focusGuide();
      } else {
        widget.onRight?.call();
      }
      return KeyEventResult.handled;
    }
    // A held OK repeats: open once.
    if (_isActivate(key) && event is KeyDownEvent) {
      _openGroup(_groupIndex);
      return KeyEventResult.handled;
    }
    return key == LogicalKeyboardKey.arrowRight
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Live now: [index]'s game sources in the guide.
  void _openLiveGame(int index) {
    if (index < 0 || index >= _liveRowGames.length) return;
    setState(() {
      _liveGameId = _liveRowGames[index];
      _channelIndex = 0;
    });
    if (_guideScroll.hasClients) _guideScroll.jumpTo(0);
  }

  /// Back from a game's sources to Live now's games (true), on that game.
  bool _closeLiveGame() {
    final id = _liveGameId;
    if (id == null || _openKey != _liveKey) return false;
    setState(() => _liveGameId = null);
    final i = _games
        .where((g) => g.channels.isNotEmpty)
        .toList()
        .indexWhere((g) => g.id == id);
    setState(() => _channelIndex = i < 0 ? 0 : i);
    _keepVisible(_guideScroll, _channelIndex, _channelExtent);
    return true;
  }

  KeyEventResult _onGuideKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    // Live now's games: short OK plays the best channel (on release),
    // hold OK opens the game's sources.
    if (_liveSummary && _isActivate(key)) {
      if (event is KeyDownEvent) {
        _liveOkDown = true;
        _liveOkHeld = false;
      } else if (event is KeyRepeatEvent && _liveOkDown && !_liveOkHeld) {
        _liveOkHeld = true;
        _openLiveGame(_channelIndex);
      } else if (event is KeyUpEvent) {
        if (_liveOkDown && !_liveOkHeld) _play(_channelIndex);
        _liveOkDown = _liveOkHeld = false;
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent && _isActivate(key) && _liveOkDown) {
      // The hold that opened a game's sources: its release isn't a press.
      _liveOkDown = _liveOkHeld = false;
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step = _step(key);
    if (step != 0) {
      if (_channels.isEmpty) return KeyEventResult.handled;
      _channelIndex = (_channelIndex + step).clamp(0, _channels.length - 1);
      _stepTick.value++;
      _lastChannelIndex = _channelIndex;
      _keepVisible(_guideScroll, _channelIndex, _channelExtent);
      _scheduleHighlight();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (!_closeLiveGame()) focusGroups();
      return KeyEventResult.handled;
    }
    // Right from a channel: into the sports page, like Right on a group
    // (owner, 2026-10-31: the guide collapses and the page takes focus).
    if (key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent) {
        // Close the guide first (as Back does), then hand focus to the page.
        setState(() => _openKey = null);
        widget.onRight?.call();
      }
      return KeyEventResult.handled;
    }
    if (_isActivate(key)) {
      if (event is KeyDownEvent) _play(_channelIndex);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _play(int index) {
    if (index < 0 || index >= _channels.length) return;
    _channelIndex = index;
    _lastChannelIndex = index;
    widget.onPlay(_channels[index], List.of(_channels));
  }

  @override
  Widget build(BuildContext context) {
    final playlist = context.watch<PlaylistManager>();
    context.watch<AppPreferences>();
    _groups = _buildGroups(playlist);
    if (_groups.isNotEmpty) {
      if (_lastGroupKey != null && !_groupsNode.hasFocus && !guideOpen) {
        final i = _groups.indexWhere((g) => g.key == _lastGroupKey);
        if (i >= 0) _groupIndex = i;
      }
      _groupIndex = _groupIndex.clamp(0, _groups.length - 1);
    }
    if (_openKey != null && !_groups.any((g) => g.key == _openKey)) {
      _openKey = null;
    }
    _channels = _openKey == null ? const [] : _channelsFor(playlist, _openKey!);
    if (_channels.isNotEmpty) {
      _channelIndex = _channelIndex.clamp(0, _channels.length - 1);
    }
    return Row(
      key: const ValueKey('sports-live-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
            width: SportsModeLivePanel.groupsWidth,
            child: _buildGroupsColumn()),
        if (guideOpen)
          SizedBox(width: SportsModeLivePanel.guideWidth, child: _buildGuide()),
      ],
    );
  }

  Widget _frame(
          {required Key key,
          required String title,
          required Widget child,
          double alpha = .55}) =>
      Container(
        key: key,
        margin: const EdgeInsets.fromLTRB(8, 8, 0, 8),
        decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: alpha),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white12)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800))),
          Expanded(child: child),
        ]),
      );

  Widget _buildGroupsColumn() {
    final scheme = Theme.of(context).colorScheme;
    return _frame(
      key: const ValueKey('sports-live-groups'),
      title: tr('Live TV'),
      child: Focus(
        focusNode: _groupsNode,
        onKeyEvent: _onGroupsKey,
        child: ListView.builder(
          controller: _groupsScroll,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          itemExtent: _groupExtent,
          itemCount: _groups.length,
          itemBuilder: (context, i) {
            final g = _groups[i];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _groupsNode.requestFocus();
                setState(() => _groupIndex = i);
                _openGroup(i);
              },
              // A step redraws the highlight only ([_stepTick]).
              child: ListenableBuilder(
                listenable: _groupsRepaint,
                builder: (context, child) {
                  final focused = _groupsNode.hasFocus;
                  final current = i == _groupIndex;
                  return _Row(
                    focused: focused && current,
                    marked: g.key == _openKey ||
                        (!focused && current && !guideOpen),
                    scheme: scheme,
                    child: child!,
                  );
                },
                child: Row(
                    key: g.key == _playlistsKey ? _playlistsRowKey : null,
                    children: [
                      Icon(g.icon,
                          size: 18,
                          color: g.key == _favoritesKey
                              ? Colors.amber
                              : g.key == _liveKey
                                  ? Colors.redAccent
                                  : Colors.white70),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(g.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14))),
                      if (g.key == _playlistsKey)
                        const Icon(Icons.expand_more,
                            color: Colors.white54, size: 18),
                      if (g.playlistName != null)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 64),
                          child: Text(g.playlistName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.white38)),
                        ),
                    ]),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildGuide() {
    final scheme = Theme.of(context).colorScheme;
    final title = _openKey == _liveKey && _liveGameId != null
        ? _games.where((g) => g.id == _liveGameId).firstOrNull?.title ?? ''
        : _groups.where((g) => g.key == _openKey).firstOrNull?.title ?? '';
    final playing =
        (widget.current ?? context.watch<PlaybackService>().liveChannel)?.id;
    // Playlist names beside the tag only with 2+ playlists shown.
    Map<String, String>? names;
    if (widget.showConnections) {
      final shown = context.read<PlaylistManager>().shownProfiles;
      if (shown.length > 1) names = {for (final p in shown) p.id: p.name};
    }
    return _frame(
      key: const ValueKey('sports-live-guide'),
      title: title,
      alpha: .78,
      child: Focus(
        focusNode: _guideNode,
        onKeyEvent: _onGuideKey,
        child: _channels.isEmpty
            ? Center(
                child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    _openKey == _favoritesKey
                        ? tr(
                            'No favorite channels yet — press Down while watching one to add it.')
                        : tr('No channels found.'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
              ))
            : ListView.builder(
                key: ValueKey('sports-live-guide-$_openKey'),
                controller: _guideScroll,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                itemExtent: _channelExtent,
                itemCount: _channels.length,
                itemBuilder: (context, i) {
                  final channel = _channels[i];
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _guideNode.requestFocus();
                      setState(() => _channelIndex = i);
                      _play(i);
                    },
                    onLongPress: _liveSummary
                        ? () {
                            _guideNode.requestFocus();
                            _openLiveGame(i);
                          }
                        : null,
                    // A step redraws the highlight only ([_stepTick]), not
                    // the channel's logo, programme and progress.
                    child: ListenableBuilder(
                      listenable: _guideRepaint,
                      builder: (context, child) {
                        final focused = _guideNode.hasFocus;
                        final current = i == _channelIndex;
                        return _Row(
                          focused: focused && current,
                          marked: !focused && current,
                          scheme: scheme,
                          child: child!,
                        );
                      },
                      child: _ChannelRow(
                          channel: channel,
                          playing: channel.id == playing,
                          game: _openKey == _liveKey
                              ? _liveLabels[channel.id]
                              : null,
                          source: widget.showConnections
                              ? ConnectionSourceTag(
                                  playlistId: channel.playlistId,
                                  name: names?[channel.playlistId])
                              : null),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

/// A row's gold focus look (same sheen as the rail) or a quiet mark for the
/// column's current row while another column has the focus.
class _Row extends StatelessWidget {
  const _Row(
      {required this.focused,
      required this.marked,
      required this.scheme,
      required this.child});
  final bool focused;
  final bool marked;
  final ColorScheme scheme;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: focused ? sportsFocusSheen(scheme) : null,
          color: focused
              ? null
              : marked
                  ? scheme.primary.withValues(alpha: .12)
                  : Colors.transparent,
          border: Border.all(
              width: 2, color: focused ? scheme.primary : Colors.transparent),
        ),
        alignment: Alignment.centerLeft,
        child: child,
      );
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow(
      {required this.channel, required this.playing, this.game, this.source});
  final Channel channel;
  final bool playing;

  /// Multiview: the playlist + connections in use, after the name.
  final Widget? source;

  /// Live now: the game on this channel, shown instead of the programme.
  final String? game;

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final now = epg.getCurrentProgram(channel.epgId);
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final logo = channel.logoUrl;
    double? progress;
    if (now != null) {
      final total = now.stop.difference(now.start).inSeconds;
      if (total > 0) {
        progress = (DateTime.now().difference(now.start).inSeconds / total)
            .clamp(0.0, 1.0);
      }
    }
    return Row(children: [
      SizedBox(
        width: 44,
        height: 40,
        child: logo != null && logo.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: logo,
                fit: BoxFit.contain,
                memCacheWidth: (44 * dpr).round(),
                errorWidget: (_, __, ___) =>
                    const Icon(Icons.tv, color: Colors.white54))
            : const Icon(Icons.tv, color: Colors.white54),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (playing)
                const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child:
                        Icon(Icons.play_arrow, size: 16, color: Colors.amber)),
              Expanded(
                  child: Text(channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700))),
              if (channel.isFavorite)
                const Icon(Icons.star, size: 14, color: Colors.amber),
              if (source != null) ...[
                const SizedBox(width: 6),
                source!,
              ],
            ]),
            const SizedBox(height: 2),
            Text(
                game ??
                    (now == null
                        ? tr('No program data')
                        : '${TimeFormat.hm.format(now.start.toLocal())}  ${now.title}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    color: game != null ? Colors.redAccent : Colors.white70)),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      backgroundColor: Colors.white12),
                ),
              ),
          ],
        ),
      ),
    ]);
  }
}
