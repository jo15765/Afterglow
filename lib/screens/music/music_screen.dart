// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_log.dart';
import '../../services/app_exit.dart';
import '../../services/app_preferences.dart';
import '../../services/held_key_swallow.dart';
import '../../services/launch_update.dart';
import '../../services/music/music_look.dart';
import '../../services/music/music_player.dart';
import '../../services/profile_gate.dart';
import '../../services/storage_service.dart';
import '../../utils/constants.dart';
import '../../utils/refined_finish.dart';
import '../../widgets/phone_pill_bar.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../../widgets/tv_top_pill.dart';
import 'music_now_playing.dart';
import 'music_search.dart';
import 'music_settings_screen.dart';
import 'music_tabs.dart';
import 'music_widgets.dart';

enum MusicTab { home, explore, radio, library, search }

/// Opens V-Musik (the tabs column, the phone pill, Vesper "open music").
Future<void> openMusic(BuildContext context,
        {MusicTab tab = MusicTab.home, String? query}) =>
    Navigator.of(context).push(MaterialPageRoute(
        settings: const RouteSettings(name: 'music'),
        builder: (_) => MusicScreen(initialTab: tab, query: query)));

/// V-Musik (owner, 2026-12-04: "the music section", Square's look): Home
/// (quick picks from what this profile plays), New, Radio, Library, Search;
/// the mini player over the tabs. Music goes on after leaving the page
/// (the phone's notification has its controls).
class MusicScreen extends StatefulWidget {
  const MusicScreen(
      {super.key,
      this.initialTab = MusicTab.home,
      this.query,
      this.home = false});

  final MusicTab initialTab;
  final String? query;

  /// The app's root (V-Musik settings > App > Music only): Back from the
  /// tabs leaves the app (or opens Who's watching) instead of going back to
  /// the TV home, and the launch update check shows here.
  final bool home;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  late MusicTab _tab =
      widget.query != null ? MusicTab.search : widget.initialTab;
  final _pill = FocusScopeNode(debugLabel: 'music-pill');
  final _content = FocusScopeNode(debugLabel: 'music-content');
  final _mini = FocusScopeNode(debugLabel: 'music-mini');

  /// A TV's mini player pill: its own stop (opens Now playing).
  final _miniTile = FocusNode(debugLabel: 'music-mini-tile');

  /// Where the remote was before Down / a hold took it to a TV's mini
  /// player, for Up from there.
  FocusNode? _beforeMini;

  late final _holds = MusicHoldKeys(
    onDown: () => _focusMini(),
    onUp: () {
      if (_pill.hasFocus) return false;
      _focusPill();
      return true;
    },
    active: () =>
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false) &&
        (context.read<AppPreferences?>()?.isTelevision ?? false),
  );

  /// The tab on screen fills it: focus its first row (or the search field).
  final _firstRow = MusicFirstRow();

  /// Phones, V-Musik settings > Merge the bars when scrolling (owner,
  /// 2026-12-05, Square): the page is scrolled down ([_scrolled]: the mini
  /// player and the tabs are one bar), and its Home button showed the tabs
  /// ([_tabsShown], until the next scroll or the top of the page).
  bool _scrolled = false;
  bool _tabsShown = false;

  @override
  void initState() {
    super.initState();
    _holds.attach();
    MusicPlayer.instance.restore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<AppPreferences?>()?.isTelevision ?? false) {
        _pill.requestFocus();
      }
      if (widget.home) unawaited(_offerUpdate());
    });
  }

  /// Music only: the launch update check the TV home does otherwise, shown
  /// once nothing (V-Musik settings, Now playing) is over this page.
  Future<void> _offerUpdate() async {
    final storage = context.read<StorageService?>();
    if (storage == null) return;
    final update = await LaunchUpdate.find(storage);
    if (update == null) return;
    for (var i = 0; i < 90; i++) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        await LaunchUpdate.offer(context, storage, update);
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  bool _exitPromptOpen = false;

  /// Music only, Back at the root: like the TV home's tabs column (a warm
  /// exit on Android, a question on a computer; Who's watching first when
  /// the profiles selector is on).
  Future<void> _leaveApp() async {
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

  @override
  void dispose() {
    _holds.detach();
    _pill.dispose();
    _content.dispose();
    _mini.dispose();
    _miniTile.dispose();
    super.dispose();
  }

  void _select(MusicTab tab) {
    if (tab == _tab) {
      _focusContent();
      return;
    }
    setState(() {
      _tab = tab;
      // A tab starts at its top: both bars.
      _scrolled = false;
      _tabsShown = false;
    });
  }

  /// The page's own vertical list (not a shelf's row): scrolled down = one
  /// bar; scrolling again after Home showed the tabs = one bar again; the
  /// top of the page = both bars.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (!MusicPlayer.instance.mergeBars) return false;
    final top = n.metrics.pixels <= 8;
    final dragged = (n is ScrollUpdateNotification && n.dragDetails != null) ||
        (n is ScrollStartNotification && n.dragDetails != null);
    final scrolled = !top;
    final tabsShown = top ? false : (_tabsShown && !dragged);
    if (scrolled != _scrolled || tabsShown != _tabsShown) {
      setState(() {
        _scrolled = scrolled;
        _tabsShown = tabsShown;
      });
    }
    return false;
  }

  /// Down from the tabs / Up from the mini player: where the remote was in
  /// the content, else its first row (the scope alone has nothing focused).
  void _focusContent() {
    if (_content.focusedChild != null) {
      _content.requestFocus();
    } else if (!_firstRow.focus()) {
      _content.requestFocus();
    }
  }

  void _focusPill() => _pill.requestFocus();

  /// Down past the last row, or Down held: the mini player (a TV's pill
  /// opens into the bar).
  bool _focusMini() {
    if (!MusicPlayer.instance.active || _mini.hasFocus) return false;
    final from = FocusManager.instance.primaryFocus;
    final tv = context.read<AppPreferences?>()?.isTelevision ?? false;
    if (tv) {
      if (!MusicTvMiniBar.focus(_mini, _miniTile)) return false;
    } else {
      _mini.requestFocus();
    }
    _beforeMini = from;
    return true;
  }

  /// Up from the mini player: where the remote was, else the page.
  void _leaveMini() {
    final back = _beforeMini;
    _beforeMini = null;
    if (back != null &&
        (back.context?.mounted ?? false) &&
        back.ancestors.contains(_content)) {
      back.requestFocus();
    } else {
      _focusContent();
    }
  }

  /// Back on a TV: the content → the tabs → leave. Music only (the app's
  /// root): leave the app, on a phone too.
  void _back({required bool tv}) {
    if (tv && (_content.hasFocus || _mini.hasFocus)) {
      _focusPill();
      return;
    }
    if (widget.home) {
      unawaited(_leaveApp());
      return;
    }
    Navigator.of(context).pop();
  }

  KeyEventResult _mediaKeys(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final player = MusicPlayer.instance;
    if (!player.active) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      unawaited(player.toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(player.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(player.previous());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<(MusicTab, IconData, String)> get _tabs => [
        (MusicTab.home, Icons.home_rounded, tr('Home')),
        (MusicTab.explore, Icons.grid_view_rounded, tr('New')),
        (MusicTab.radio, Icons.radio, tr('Radio')),
        (MusicTab.library, Icons.library_music, tr('Library')),
        (MusicTab.search, Icons.search, tr('Search')),
      ];

  Widget _body({required bool tv}) {
    final key = ValueKey(_tab);
    return switch (_tab) {
      MusicTab.home => MusicHomeTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.explore => MusicExploreTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.radio => MusicRadioTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.library => MusicLibraryTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.search => MusicSearchTab(
          key: key,
          tv: tv,
          initialQuery: widget.query,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
    };
  }

  /// A TV's page with the mini player as a small pill floating over its
  /// bottom; the page's last row scrolls up above it ([PhonePillInset]).
  Widget _tvContent(Widget content, {required bool typing}) =>
      ListenableBuilder(
        listenable: MusicPlayer.instance,
        builder: (context, child) {
          final showing = !typing && MusicPlayer.instance.current != null;
          return Stack(children: [
            Positioned.fill(
              child: PhonePillInset(
                  height: showing ? _tvPillRoom : 0, child: child!),
            ),
            if (showing)
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: Center(
                  child: MusicTvMiniBar(
                      scope: _mini, tile: _miniTile, onUp: _leaveMini),
                ),
              ),
          ]);
        },
        child: content,
      );

  /// The phone's bottom: the mini player over the tabs (Square's two rows),
  /// or, with Merge the bars on and the page scrolled down, one bar of Home,
  /// the mini player and Search; its Home shows the whole tab row (no
  /// player) until the next scroll.
  Widget _phoneBars({required bool typing}) {
    final player = MusicPlayer.instance;
    final merged =
        player.mergeBars && _scrolled && player.current != null && !typing;
    final tabs = PhonePillBar(
      frosted: true,
      glass: MusicLook.instance.glass,
      items: [
        for (final (tab, icon, label) in _tabs)
          PhonePillItem(
            icon: icon,
            label: label,
            selected: _tab == tab,
            onTap: () => _select(tab),
          ),
      ],
    );
    final Widget bars;
    if (merged && !_tabsShown) {
      bars = _MergedBar(
        key: const ValueKey('music-bars-one'),
        onHome: () => setState(() => _tabsShown = true),
        onSearch: () => _select(MusicTab.search),
      );
    } else if (merged) {
      bars = KeyedSubtree(key: const ValueKey('music-bars-tabs'), child: tabs);
    } else {
      bars = Column(
        key: const ValueKey('music-bars-two'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!typing)
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: MusicMiniPlayer(),
            ),
          tabs,
        ],
      );
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.bottomCenter,
          children: [...previous, if (current != null) current],
        ),
        child: bars,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences?>();
    final tv = prefs?.isTelevision ?? false;
    final size = MediaQuery.sizeOf(context);
    final phone = !tv && size.width < 600;
    // Typing: the keyboard leaves little room, the mini player waits.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final content = FocusScope(node: _content, child: _body(tv: tv));
    final Widget page;
    if (phone) {
      page = PhonePillLayout(
        frosted: true,
        body: NotificationListener<ScrollNotification>(
            onNotification: _onScroll, child: content),
        pill: ListenableBuilder(
          listenable:
              Listenable.merge([MusicPlayer.instance, MusicLook.instance]),
          builder: (context, _) => _phoneBars(typing: typing),
        ),
      );
    } else {
      page = Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(children: [
            const _VMusikTitle(),
            Expanded(
              child: Center(
                child: TvTopPill(
                  scope: _pill,
                  slotWidth: 84,
                  onDown: _focusContent,
                  items: [
                    for (final (tab, icon, label) in _tabs)
                      TvPillItem(
                        id: 'music-${tab.name}',
                        icon: icon,
                        label: label,
                        selected: _tab == tab,
                        onTap: (_) => _select(tab),
                      ),
                    // V-Musik settings: the YouTube Music account, the sound.
                    TvPillItem(
                      id: 'music-settings',
                      icon: Icons.settings_outlined,
                      label: tr('Settings'),
                      onTap: (_) => unawaited(openMusicSettings(context)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: _titleWidth),
          ]),
        ),
        Expanded(
          child: tv ? _tvContent(content, typing: typing) : content,
        ),
        if (!typing && !tv)
          FocusScope(
            node: _mini,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, event) {
                if (event is KeyUpEvent) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                  _leaveMini();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: const Padding(
                padding: EdgeInsets.fromLTRB(24, 4, 24, 14),
                child: MusicMiniPlayer(bar: true),
              ),
            ),
          ),
      ]);
    }
    return PopScope(
      canPop: !tv && !widget.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(tv: tv);
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _mediaKeys,
        child: Scaffold(
          backgroundColor: MusicStyle.background,
          body: SafeArea(bottom: !phone, child: page),
        ),
      ),
    );
  }
}

const _titleWidth = 140.0;

/// A TV's floating pill and the gap under it: the page's bottom padding.
const _tvPillRoom = 90.0;

/// Square's one bar (owner's screenshot, 2026-12-05): a round Home, the
/// mini player, a round Search.
class _MergedBar extends StatelessWidget {
  const _MergedBar({super.key, required this.onHome, required this.onSearch});

  final VoidCallback onHome;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Row(children: [
            _RoundButton(
                icon: Icons.home_rounded, label: tr('Home'), onTap: onHome),
            const SizedBox(width: 8),
            const Expanded(child: MusicMiniPlayer(compact: true)),
            const SizedBox(width: 8),
            _RoundButton(
                icon: Icons.search, label: tr('Search'), onTap: onSearch),
          ]),
        ),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: SizedBox(
          width: 60,
          height: 60,
          child: PhonePillShell(
            frosted: true,
            glass: MusicLook.instance.glass,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                child: Center(child: Icon(icon, size: 28, color: Colors.white)),
              ),
            ),
          ),
        ),
      );
}

class _VMusikTitle extends StatelessWidget {
  const _VMusikTitle();

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    // Big text (accessibility) shrinks it before it pushes the tabs.
    return SizedBox(
      width: _titleWidth,
      child: Row(children: [
        Icon(Icons.graphic_eq, color: accent, size: 26),
        const SizedBox(width: 8),
        const Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('V-Musik',
                maxLines: 1,
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 0.5)),
          ),
        ),
      ]),
    );
  }
}

/// What's playing, small: a floating pill over the phone's tabs (Square),
/// a bar along a computer's bottom, a pill at a TV's bottom that opens into
/// the bar while the remote is on it ([MusicTvMiniBar]). Tap / OK opens Now
/// playing.
class MusicMiniPlayer extends StatelessWidget {
  const MusicMiniPlayer(
      {super.key,
      this.bar = false,
      this.compact = false,
      this.pill = false,
      this.focusNode});

  final bool bar;

  /// In the phone's one bar ([_MergedBar]): Play / Pause only.
  final bool compact;

  /// A TV's closed pill: what's playing and whether it plays, no buttons
  /// (the remote opens it first).
  final bool pill;

  /// The stop that opens Now playing (a TV's pill focuses it).
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final player = MusicPlayer.instance;
    // A phone's (not a TV's pill or a computer's bar): the bars' own glass
    // (V-Musik settings > Look).
    final phone = !bar && !pill;
    return ListenableBuilder(
      listenable:
          phone ? Listenable.merge([player, MusicLook.instance]) : player,
      builder: (context, _) {
        final song = player.current;
        if (song == null) return const SizedBox.shrink();
        final accent = Theme.of(context).colorScheme.primary;
        final controls = [
          if (pill)
            Padding(
              key: const ValueKey('mini-state'),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: player.buffering
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: Colors.white70))
                  // Playing: the equalizer mark; paused: Play, as the bar's
                  // own button would read (a pause sign read as "playing").
                  : Icon(
                      player.playWhenReady
                          ? Icons.graphic_eq
                          : Icons.play_arrow_rounded,
                      color: player.playWhenReady ? accent : Colors.white70,
                      size: 24),
            )
          else ...[
            if (bar)
              _MiniButton(
                  key: const ValueKey('mini-previous'),
                  icon: Icons.skip_previous,
                  label: tr('Previous'),
                  onTap: () => unawaited(player.previous())),
            _MiniButton(
                key: const ValueKey('mini-play'),
                icon: player.playWhenReady ? Icons.pause : Icons.play_arrow,
                label: player.playWhenReady ? tr('Pause') : tr('Play'),
                busy: player.buffering,
                onTap: () => unawaited(player.toggle())),
            if (!compact)
              _MiniButton(
                  key: const ValueKey('mini-next'),
                  icon: Icons.skip_next,
                  label: tr('Next'),
                  onTap: () => unawaited(player.next())),
          ],
        ];
        final radius = bar ? 18.0 : 30.0;
        final art = pill ? 40.0 : (bar ? 50.0 : 46.0);
        final shell = Container(
          decoration: phone
              ? null
              : BoxDecoration(
                  color: const Color(0xEE1C1C1C),
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: Colors.white12),
                  boxShadow: GlassBlur.shadows(const [
                    BoxShadow(
                        color: Colors.black54, blurRadius: 18, spreadRadius: 2)
                  ]),
                ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: MusicTile(
                    focusNode: focusNode,
                    radius: radius,
                    onTap: () => unawaited(openNowPlaying(context)),
                    padding: EdgeInsets.all(pill ? 6 : 8),
                    builder: (context, focused) => Row(children: [
                      MusicArt(
                          url: song.thumbnailAt(120),
                          size: art,
                          radius: bar ? 10 : art / 2),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 16.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500)),
                            Text(song.artistLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 14, color: MusicStyle.muted)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
                ...controls,
                const SizedBox(width: 6),
              ]),
              // The song's progress along the bottom edge.
              ValueListenableBuilder<int>(
                valueListenable: player.tick,
                builder: (context, _, __) {
                  final total = player.duration ?? song.duration;
                  final fraction = total == null || total.inMilliseconds <= 0
                      ? 0.0
                      : (player.position.inMilliseconds / total.inMilliseconds)
                          .clamp(0.0, 1.0);
                  return LinearProgressIndicator(
                    value: fraction,
                    minHeight: 2.5,
                    color: accent,
                    backgroundColor: Colors.transparent,
                  );
                },
              ),
            ]),
          ),
        );
        return phone
            ? PhonePillShell(glass: MusicLook.instance.glass, child: shell)
            : shell;
      },
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: MusicTile(
          onTap: onTap,
          radius: 24,
          padding: const EdgeInsets.all(8),
          builder: (context, focused) => SizedBox(
            width: 32,
            height: 32,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(5),
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: Colors.white))
                : Icon(icon, size: 30, color: Colors.white),
          ),
        ),
      );
}

/// A TV's mini player (owner, 2026-12-05: "should retract to a small pill
/// similar to the phone version to not take the whole screen width"): a
/// small pill at the bottom; with the remote on it, the whole bar (Previous,
/// Play / Pause, Next). Holding Down anywhere brings the remote to it
/// ([MusicHoldKeys]).
class MusicTvMiniBar extends StatefulWidget {
  const MusicTvMiniBar(
      {super.key, required this.scope, required this.tile, this.onUp});

  /// The bar's own zone, owned by the page.
  final FocusScopeNode scope;

  /// The pill's stop (opens Now playing): where the remote lands.
  final FocusNode tile;

  /// Up from the bar: back to the page.
  final VoidCallback? onUp;

  /// Puts the remote on the bar (its last stop, else the pill's own).
  static bool focus(FocusScopeNode scope, FocusNode tile) {
    if (MusicPlayer.instance.current == null) return false;
    final last = scope.focusedChild;
    if (last != null && (last.context?.mounted ?? false)) {
      last.requestFocus();
    } else if (tile.context?.mounted ?? false) {
      tile.requestFocus();
    } else {
      return false;
    }
    return true;
  }

  @override
  State<MusicTvMiniBar> createState() => _MusicTvMiniBarState();
}

class _MusicTvMiniBarState extends State<MusicTvMiniBar> {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    widget.scope.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(MusicTvMiniBar old) {
    super.didUpdateWidget(old);
    if (old.scope != widget.scope) {
      old.scope.removeListener(_onFocus);
      widget.scope.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    widget.scope.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    final open = widget.scope.hasFocus;
    if (open != _open && mounted) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final room = math.max(0.0, width - 48);
    return FocusScope(
      node: widget.scope,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is KeyUpEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
              widget.onUp != null) {
            widget.onUp!();
            return KeyEventResult.handled;
          }
          // Down at the bottom stays (nothing under the bar).
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          width: math.min(room, _open ? 860.0 : 400.0),
          child:
              MusicMiniPlayer(bar: _open, pill: !_open, focusNode: widget.tile),
        ),
      ),
    );
  }
}

/// TV: holding Down for two seconds brings the remote to the mini player,
/// holding Up to the top (owner, 2026-12-05: "Holding down for 2-3sec should
/// bring focus to that bar and expand it. Holding UP should bring you to the
/// top pill / menu"). Only listens: the press itself moves as usual until
/// then; once it acts, the rest of that press is swallowed.
///
/// A hold lasts while the key keeps coming without a real pause: its
/// repeats, and a press within [HeldKeySwallow.repeatGap] of a release. Some
/// remotes repeat a held key as new presses (Android gets a press with no
/// release between, and Flutter makes a release up before each one:
/// `synthesized`), others as press, release, press...: each release started
/// the two seconds over, so the list raced on and the hold never came
/// (owner's Fire Stick, 2026-12-05: "Hold up or hold down didn't jump to the
/// top menu or player pill. It simply rapids fire"). Send log: a `MusicHold:`
/// line for each hold of a second or more says what the remote sent.
class MusicHoldKeys {
  MusicHoldKeys({required this.onDown, required this.onUp, this.active});

  /// The hold happened: true when it moved the remote.
  final bool Function() onDown;
  final bool Function() onUp;

  /// The page is on top and no field is being typed in.
  final bool Function()? active;

  static const holdTime = Duration(seconds: 2);

  /// The key being held; whether it is down right now (not between a
  /// release and the remote's next press); whether the hold has acted (the
  /// rest of it then only waits for the key to be let go).
  LogicalKeyboardKey? _key;
  bool _down = false;
  bool _done = false;

  /// The two seconds ended between a release and the remote's next press:
  /// that press acts.
  bool _due = false;
  Timer? _timer;

  /// After a release: no press of the key within the gap = let go.
  Timer? _gap;
  bool _madeUpRelease = false;

  /// What the remote sent, for Send log.
  final _clock = Stopwatch();
  int _repeats = 0;
  int _madeUp = 0;
  int _quick = 0;
  String? _outcome;

  void attach() => HardwareKeyboard.instance.addHandler(_onKey);

  void detach() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _end();
  }

  /// Tests: a key event, as HardwareKeyboard hands it over.
  @visibleForTesting
  void handleKey(KeyEvent event) => _onKey(event);

  bool _onKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowUp) {
      return false;
    }
    if (event is KeyUpEvent) {
      if (key == _key) {
        _down = false;
        _madeUpRelease = event.synthesized;
        _gap?.cancel();
        _gap = Timer(HeldKeySwallow.repeatGap, _end);
      }
      return false;
    }
    final goesOn = key == _key && (_down || (_gap?.isActive ?? false));
    if (!goesOn) {
      _start(key);
      return false;
    }
    if (event is KeyRepeatEvent) {
      _repeats++;
    } else if (!_down) {
      _madeUpRelease ? _madeUp++ : _quick++;
    }
    _gap?.cancel();
    _gap = null;
    _down = true;
    if (_due) _act(key);
    return false;
  }

  void _start(LogicalKeyboardKey key) {
    _end();
    _key = key;
    _down = true;
    _clock.start();
    _timer = Timer(holdTime, () {
      if (_key != key || _done) return;
      if (_down) {
        _act(key);
      } else {
        _due = true;
      }
    });
  }

  void _act(LogicalKeyboardKey key) {
    _due = false;
    if (_done) return;
    _done = true;
    if (!(active?.call() ?? true)) {
      _outcome = 'not on screen';
    } else if (TvTextFieldGate.isEditing(FocusManager.instance.primaryFocus)) {
      _outcome = 'typing';
    } else if (key == LogicalKeyboardKey.arrowDown ? onDown() : onUp()) {
      _outcome = 'moved';
      HeldKeySwallow.restOfPress(key);
    } else {
      _outcome = 'nothing to move to';
    }
  }

  /// The key was let go (or the page left): a hold of a second or more goes
  /// to Send log with what the remote sent.
  void _end() {
    final key = _key;
    if (key != null &&
        (_done || _clock.elapsed >= const Duration(seconds: 1))) {
      final name = key == LogicalKeyboardKey.arrowDown ? 'Down' : 'Up';
      final secs = (_clock.elapsedMilliseconds / 1000).toStringAsFixed(1);
      AppLog.add('MusicHold: $name held $secs s (repeats $_repeats, '
          'made-up releases $_madeUp, quick re-presses $_quick): '
          '${_outcome ?? 'let go'}');
    }
    _timer?.cancel();
    _timer = null;
    _gap?.cancel();
    _gap = null;
    _key = null;
    _down = false;
    _done = false;
    _due = false;
    _repeats = 0;
    _madeUp = 0;
    _quick = 0;
    _outcome = null;
    _clock
      ..stop()
      ..reset();
  }
}
