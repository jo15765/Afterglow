// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../utils/app_store.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_engine.dart';
import '../../services/music/music_library.dart';
import '../../services/music/music_look.dart';
import '../../services/music/music_lyrics.dart';
import '../../services/music/music_models.dart';
import '../../services/music/music_player.dart';
import '../../widgets/top_notice_overlay.dart';
import 'music_menus.dart';
import 'music_page_screen.dart';
import 'music_video_screen.dart';
import 'music_widgets.dart';

enum _Panel { art, lyrics, queue, sound, info }

/// Opens what's playing (the mini player, the notification); already open
/// = nothing.
Future<void> openNowPlaying(BuildContext context) =>
    openNowPlayingOn(Navigator.of(context));

Future<void> openNowPlayingOn(NavigatorState nav) {
  var open = false;
  nav.popUntil((route) {
    open = route.settings.name == 'music-now-playing';
    return true;
  });
  if (open) return Future.value();
  return nav.push(PageRouteBuilder(
    settings: const RouteSettings(name: 'music-now-playing'),
    pageBuilder: (_, __, ___) => const MusicNowPlaying(),
    transitionsBuilder: (_, animation, __, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ));
}

/// What's playing (owner's Square screenshot): the artwork big, the song's
/// pill (like, add to a playlist, radio), the bar, the controls, and along
/// the bottom Now playing · Lyrics · Up next · Sound · Info.
class MusicNowPlaying extends StatefulWidget {
  const MusicNowPlaying({super.key});

  @override
  State<MusicNowPlaying> createState() => _MusicNowPlayingState();
}

class _MusicNowPlayingState extends State<MusicNowPlaying> {
  final _player = MusicPlayer.instance;
  var _panel = _Panel.art;
  final _playNode = FocusNode(debugLabel: 'music-play');
  final _panelNode = FocusScopeNode(debugLabel: 'music-panel');

  @override
  void initState() {
    super.initState();
    _player.addListener(_changed);
    MusicLibrary.instance?.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (context.read<AppPreferences?>()?.isTelevision ?? false)) {
        _playNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _player.removeListener(_changed);
    MusicLibrary.instance?.removeListener(_changed);
    _playNode.dispose();
    _panelNode.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// The remote's media keys anywhere on the page.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      unawaited(_player.toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(_player.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(_player.previous());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      unawaited(_player.seek(_player.position + const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      unawaited(_player.seek(_player.position - const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _show(_Panel panel) {
    setState(() => _panel = _panel == panel ? _Panel.art : panel);
  }

  @override
  Widget build(BuildContext context) {
    final song = _player.current;
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height && size.width >= 700;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: MusicStyle.background,
        body: Stack(children: [
          Positioned.fill(child: _Backdrop(url: song?.thumbnailAt(60))),
          SafeArea(
            child: song == null
                ? Center(
                    child: MusicEmpty(
                        icon: Icons.music_off, text: tr('Nothing is playing.')))
                : wide
                    ? _wide(song, tv: tv)
                    : _tall(song),
          ),
        ]),
      ),
    );
  }

  Widget _topBar(MusicTrack song) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Row(children: [
          _RoundButton(
            icon: Icons.keyboard_arrow_down,
            label: tr('Close'),
            onTap: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Column(children: [
              Text(tr('Playing from').toUpperCase(),
                  style: MusicStyle.kicker.copyWith(fontSize: 11)),
              Text(_player.from ?? song.album ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, color: Colors.white)),
            ]),
          ),
          // The song's music video, when it has one (owner, 2026-12-05).
          MusicVideoButton(song: song),
          _RoundButton(
            icon: Icons.more_horiz,
            label: tr('More'),
            onTap: () => showSongMenu(context, song, queueIndex: _player.index),
          ),
        ]),
      );

  /// Phones (portrait): Square's page.
  Widget _tall(MusicTrack song) {
    final width = MediaQuery.sizeOf(context).width;
    final art = math.min(width - 48, MediaQuery.sizeOf(context).height * 0.42);
    return Column(children: [
      _topBar(song),
      Expanded(
        child: _panel == _Panel.art
            ? Center(
                child: MusicArt(
                    url: song.thumbnailAt(900),
                    size: art,
                    radius: 18,
                    icon: Icons.music_note))
            : FocusScope(node: _panelNode, child: _panelView(song)),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: Column(children: [
          _songPill(song),
          const SizedBox(height: 14),
          _SeekBar(player: _player),
          const SizedBox(height: 10),
          _controls(),
          const SizedBox(height: 14),
          _panelPicker(),
          const SizedBox(height: 10),
        ]),
      ),
    ]);
  }

  /// TV / landscape: the artwork (or the chosen panel) on the left, the
  /// song and the controls on the right.
  Widget _wide(MusicTrack song, {required bool tv}) {
    final size = MediaQuery.sizeOf(context);
    final art = math.min(size.height - 120, size.width * 0.42);
    return Column(children: [
      _topBar(song),
      Expanded(
        child: Padding(
          padding: EdgeInsets.fromLTRB(tv ? 48 : 24, 8, tv ? 48 : 24, 16),
          child: Row(children: [
            SizedBox(
              width: art,
              child: _panel == _Panel.art
                  ? Center(
                      child: MusicArt(
                          url: song.thumbnailAt(900), size: art, radius: 18))
                  : FocusScope(node: _panelNode, child: _panelView(song)),
            ),
            SizedBox(width: tv ? 48 : 28),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _songPill(song),
                  const SizedBox(height: 22),
                  _SeekBar(player: _player),
                  const SizedBox(height: 14),
                  _controls(),
                  const SizedBox(height: 22),
                  _panelPicker(),
                ],
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _songPill(MusicTrack song) {
    final library = MusicLibrary.instance;
    final liked = library?.isLiked(song.videoId) ?? false;
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 10, 8, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 22,
                      color: Colors.white,
                      fontWeight: FontWeight.w600)),
              Text(song.artistLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, color: Colors.white70)),
            ],
          ),
        ),
        if (library != null) ...[
          _RoundButton(
            icon: liked ? Icons.favorite : Icons.favorite_border,
            label: liked ? tr('Remove from Liked songs') : tr('Like'),
            lit: liked,
            onTap: () => unawaited(library.setLiked(song, !liked)),
          ),
          _RoundButton(
            icon: Icons.add,
            label: tr('Add to playlist…'),
            onTap: () => unawaited(showAddToPlaylist(context, [song])),
          ),
        ],
        _RoundButton(
          icon: Icons.radio,
          label: tr('Start radio'),
          onTap: () {
            unawaited(_player.playSong(song,
                from: tr('{title} radio', {'title': song.title})));
            TopNotice.show(tr('{title} radio', {'title': song.title}),
                duration: const Duration(seconds: 3));
          },
        ),
      ]),
    );
  }

  Widget _controls() {
    final accent = Theme.of(context).colorScheme.primary;
    final repeatIcon = switch (_player.repeat) {
      MusicRepeat.one => Icons.repeat_one,
      _ => Icons.repeat,
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(
          icon: Icons.shuffle,
          label: tr('Shuffle'),
          lit: _player.shuffle,
          plain: true,
          onTap: () => unawaited(_player.setShuffle(!_player.shuffle)),
        ),
        _RoundButton(
          icon: Icons.skip_previous,
          label: tr('Previous'),
          size: 60,
          onTap: () => unawaited(_player.previous()),
        ),
        _RoundButton(
          focusNode: _playNode,
          icon: _player.playWhenReady ? Icons.pause : Icons.play_arrow,
          label: _player.playWhenReady ? tr('Pause') : tr('Play'),
          size: 78,
          busy: _player.buffering,
          onTap: () => unawaited(_player.toggle()),
        ),
        _RoundButton(
          icon: Icons.skip_next,
          label: tr('Next'),
          size: 60,
          onTap: () => unawaited(_player.next()),
        ),
        _RoundButton(
          icon: repeatIcon,
          label: switch (_player.repeat) {
            MusicRepeat.off => tr('Repeat'),
            MusicRepeat.all => tr('Repeat all'),
            MusicRepeat.one => tr('Repeat this song'),
          },
          lit: _player.repeat != MusicRepeat.off,
          plain: true,
          color: _player.repeat != MusicRepeat.off ? accent : null,
          onTap: () => unawaited(_player.cycleRepeat()),
        ),
      ],
    );
  }

  Widget _panelPicker() {
    Widget slot(_Panel panel, IconData icon, String label) => Expanded(
          child: _RoundButton(
            icon: icon,
            label: label,
            lit: _panel == panel ||
                (panel == _Panel.art && _panel == _Panel.art),
            plain: true,
            wideSlot: true,
            onTap: () => _show(panel),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(34),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(children: [
        slot(_Panel.art, Icons.album, tr('Now playing')),
        slot(_Panel.lyrics, Icons.lyrics_outlined, tr('Lyrics')),
        slot(_Panel.queue, Icons.queue_music, tr('Up next')),
        slot(_Panel.sound, Icons.tune, tr('Sound')),
        slot(_Panel.info, Icons.info_outline, tr('Info')),
      ]),
    );
  }

  Widget _panelView(MusicTrack song) => switch (_panel) {
        _Panel.lyrics => _LyricsPanel(song: song, player: _player),
        _Panel.queue => _QueuePanel(player: _player),
        _Panel.sound => _SoundPanel(player: _player),
        _Panel.info => _InfoPanel(song: song),
        _Panel.art => const SizedBox.shrink(),
      };
}

/// The artwork, tiny and stretched: a soft blur for nothing (one small
/// decode, no live blur: NOTES.md §10 (13)), darkened.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    // V-Musik settings > Look > Now playing: the cover's colours, lighter,
    // or plain black.
    final look = MusicLook.instance.backdrop;
    final link = look == MusicBackdrop.black ? null : url;
    return Stack(fit: StackFit.expand, children: [
      if (link != null)
        CachedNetworkImage(
          cacheManager: MusicCovers.cache,
          imageUrl: link,
          fit: BoxFit.cover,
          memCacheWidth: 24,
          filterQuality: FilterQuality.low,
          fadeInDuration: const Duration(milliseconds: 400),
          errorWidget: (_, __, ___) => const SizedBox.shrink(),
        ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: look == MusicBackdrop.bright
                ? const [
                    Color(0x40000000),
                    Color(0x8C000000),
                    Color(0xC8000000)
                  ]
                : const [
                    Color(0x99000000),
                    Color(0xDD000000),
                    Color(0xF5000000)
                  ],
          ),
        ),
      ),
    ]);
  }
}

/// A round button of the page (Square's look); [plain]: no disc behind.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 48,
    this.lit = false,
    this.plain = false,
    this.busy = false,
    this.wideSlot = false,
    this.focusNode,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;
  final bool lit;
  final bool plain;
  final bool busy;
  final bool wideSlot;
  final FocusNode? focusNode;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: MusicTile(
          focusNode: focusNode,
          onTap: onTap,
          radius: size,
          builder: (context, focused) => Container(
            width: wideSlot ? null : size,
            height: wideSlot ? 46 : size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: wideSlot ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: wideSlot ? BorderRadius.circular(30) : null,
              color: wideSlot
                  ? (lit ? Colors.white.withValues(alpha: 0.16) : null)
                  : plain
                      ? null
                      : Colors.white.withValues(alpha: size > 70 ? 0.18 : 0.1),
            ),
            child: busy
                ? SizedBox(
                    width: size * 0.42,
                    height: size * 0.42,
                    child: const CircularProgressIndicator(
                        strokeWidth: 2.5, color: Colors.white))
                : Icon(icon,
                    size: wideSlot ? 24 : size * 0.48,
                    color: color ?? (lit ? accent : Colors.white)),
          ),
        ),
      ),
    );
  }
}

/// The song's bar: tap / drag to a place; on a remote, Left / Right skip
/// 10 s while it has focus.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player});

  final MusicPlayer player;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool _focused = false;
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ValueListenableBuilder<int>(
      valueListenable: widget.player.tick,
      builder: (context, _, __) {
        final p = widget.player;
        final total = p.duration ?? p.current?.duration ?? Duration.zero;
        final at = p.position;
        final fraction = _dragging ??
            (total.inMilliseconds <= 0
                ? 0.0
                : (at.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0));
        return Focus(
          onFocusChange: (f) => setState(() => _focused = f),
          onKeyEvent: (_, event) {
            if (event is KeyUpEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              unawaited(p.seek(p.position - const Duration(seconds: 10)));
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              unawaited(p.seek(p.position + const Duration(seconds: 10)));
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Column(children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: _focused ? 6 : 4,
                activeTrackColor: _focused ? accent : Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: _focused ? accent : Colors.white,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape:
                    RoundSliderThumbShape(enabledThumbRadius: _focused ? 9 : 7),
              ),
              child: ExcludeFocus(
                child: Slider(
                  value: fraction,
                  onChanged: total == Duration.zero
                      ? null
                      : (v) => setState(() => _dragging = v),
                  onChangeEnd: (v) {
                    setState(() => _dragging = null);
                    unawaited(p.seek(total * v));
                  },
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Text(musicClock(_dragging == null ? at : total * _dragging!),
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
              const Spacer(),
              if (total > Duration.zero)
                Text(musicClock(total),
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 13)),
            ]),
          ]),
        );
      },
    );
  }
}

/// Lyrics: timed lines follow the song (the one sung bright), else the
/// text. LRCLIB, then YouTube Music's own.
class _LyricsPanel extends StatefulWidget {
  const _LyricsPanel({required this.song, required this.player});

  final MusicTrack song;
  final MusicPlayer player;

  @override
  State<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<_LyricsPanel> {
  MusicLyrics? _lyrics;
  bool _loading = true;
  int _line = -1;
  Timer? _follow;
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_LyricsPanel old) {
    super.didUpdateWidget(old);
    if (old.song.videoId != widget.song.videoId) unawaited(_load());
  }

  @override
  void dispose() {
    _follow?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final song = widget.song;
    _follow?.cancel();
    setState(() {
      _loading = true;
      _lyrics = null;
      _line = -1;
      _keys.clear();
    });
    final lyrics = await MusicLyricsService.instance.lyricsFor(song);
    // Quick skips: an older song's answer can come after the playing one's
    // (alpha 1195 review); only the song shown now may fill the panel.
    if (!mounted || widget.song.videoId != song.videoId) return;
    setState(() {
      _lyrics = lyrics;
      _loading = false;
    });
    _follow?.cancel();
    if (lyrics?.timed ?? false) {
      _follow = Timer.periodic(const Duration(milliseconds: 250), (_) {
        final line = lyrics!.lineAt(widget.player.position);
        if (line == _line || !mounted) return;
        setState(() => _line = line);
        final key = _keys[math.max(0, line)];
        final ctx = key?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.35, duration: Duration.zero);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = _lyrics;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (lyrics == null) {
      return Center(
          child: MusicEmpty(
              icon: Icons.lyrics_outlined,
              text: tr('No lyrics for this song.')));
    }
    final accent = Theme.of(context).colorScheme.primary;
    final children = <Widget>[
      if (lyrics.timed)
        for (final (i, line) in lyrics.lines.indexed)
          Padding(
            key: _keys.putIfAbsent(i, GlobalKey.new),
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Text(line.text.isEmpty ? '♪' : line.text,
                style: TextStyle(
                    fontSize: i == _line ? 26 : 22,
                    height: 1.25,
                    fontWeight: i == _line ? FontWeight.w700 : FontWeight.w500,
                    color: i == _line
                        ? Colors.white
                        : i < _line
                            ? Colors.white38
                            : Colors.white60)),
          )
      else
        Text(lyrics.plain ?? '',
            style: const TextStyle(
                fontSize: 20, height: 1.5, color: Colors.white70)),
      if (lyrics.source case final s?)
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 40),
          child: Text(s,
              style: TextStyle(fontSize: 12.5, color: accent.withAlpha(180))),
        ),
    ];
    // Focusable so a remote can scroll plain lyrics (Up / Down).
    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent || !_scroll.hasClients) {
          return KeyEventResult.ignored;
        }
        final step = event.logicalKey == LogicalKeyboardKey.arrowDown
            ? 120.0
            : event.logicalKey == LogicalKeyboardKey.arrowUp
                ? -120.0
                : 0.0;
        if (step == 0) return KeyEventResult.ignored;
        final to = (_scroll.offset + step)
            .clamp(0.0, _scroll.position.maxScrollExtent);
        if (to == _scroll.offset) return KeyEventResult.ignored;
        _scroll.jumpTo(to);
        return KeyEventResult.handled;
      },
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }
}

/// Up next: the queue, the song playing marked; OK plays one, hold its menu.
class _QueuePanel extends StatefulWidget {
  const _QueuePanel({required this.player});

  final MusicPlayer player;

  @override
  State<_QueuePanel> createState() => _QueuePanelState();
}

class _QueuePanelState extends State<_QueuePanel> {
  late final ScrollController _scroll;

  static const _rowHeight = 64.0;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController(
        initialScrollOffset: math.max(0, widget.player.index - 1) * _rowHeight);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final queue = p.queue;
    return ListView.builder(
      controller: _scroll,
      itemExtent: _rowHeight,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: queue.length,
      itemBuilder: (context, i) => SongRow(
        key: ValueKey('music-queue-${queue[i].videoId}'),
        song: queue[i],
        onTap: () => unawaited(p.skipTo(i)),
        onHold: () => showSongMenu(context, queue[i], queueIndex: i),
      ),
    );
  }
}

/// Sound: loudness levelling, autoplay, sleep timer.
class _SoundPanel extends StatelessWidget {
  const _SoundPanel({required this.player});

  final MusicPlayer player;

  @override
  Widget build(BuildContext context) {
    String? sleepLeft() {
      final at = player.sleepAt;
      if (at == null) return null;
      final left = at.difference(DateTime.now());
      return tr('Stops in {minutes} min',
          {'minutes': '${math.max(1, (left.inSeconds / 60).ceil())}'});
    }

    Widget option(String label, bool on, VoidCallback onTap) => MusicTile(
          onTap: onTap,
          radius: 12,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          builder: (context, focused) => Row(children: [
            Expanded(
                child: Text(label,
                    style: const TextStyle(fontSize: 17, color: Colors.white))),
            Icon(on ? Icons.radio_button_checked : Icons.radio_button_off,
                color: on
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white38),
          ]),
        );

    Widget toggle(String label, String help, bool on, VoidCallback onTap) =>
        MusicTile(
          onTap: onTap,
          radius: 12,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          builder: (context, focused) => Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style:
                            const TextStyle(fontSize: 17, color: Colors.white)),
                    Text(help,
                        style: const TextStyle(
                            fontSize: 13.5, color: MusicStyle.muted)),
                  ]),
            ),
            IgnorePointer(
                child:
                    ExcludeFocus(child: Switch(value: on, onChanged: (_) {}))),
          ]),
        );

    final sleepNone = player.sleepAt == null && !player.sleepAfterSong;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      children: [
        toggle(
            tr('Same loudness for every song'),
            kAppStoreBinary
                ? tr('Turns loud songs down to the same level.')
                : tr('Turns loud songs down to YouTube Music\'s level.'),
            player.levelling,
            () => unawaited(player.setLevelling(!player.levelling))),
        toggle(
            tr('Keep playing similar songs'),
            tr('When an album or playlist ends, a radio of its last song carries on.'),
            player.autoplay,
            () => player.setAutoplay(!player.autoplay)),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 6),
          child: Text(
              sleepLeft() ??
                  (player.sleepAfterSong
                      ? tr('Stops at the end of this song')
                      : tr('Stop the music')),
              style: MusicStyle.kicker),
        ),
        option(tr('Off'), sleepNone, () => unawaited(player.setSleep(null))),
        for (final minutes in const [15, 30, 45, 60, 90])
          option(tr('{minutes} minutes', {'minutes': '$minutes'}), false,
              () => unawaited(player.setSleep(Duration(minutes: minutes)))),
        option(tr('End of this song'), player.sleepAfterSong,
            () => unawaited(player.setSleepAfterSong())),
      ],
    );
  }
}

/// Info: the song's album and artists (they open), its length.
class _InfoPanel extends StatelessWidget {
  const _InfoPanel({required this.song});

  final MusicTrack song;

  @override
  Widget build(BuildContext context) {
    Widget link(IconData icon, String label, String? detail, VoidCallback onTap,
            {bool round = false, String? image}) =>
        MusicTile(
          onTap: onTap,
          radius: 12,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          builder: (context, focused) => Row(children: [
            if (image != null)
              MusicArt(url: image, size: 48, round: round, radius: 8)
            else
              Icon(icon, size: 30, color: Colors.white70),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 17, color: Colors.white)),
                  if (detail != null)
                    Text(detail,
                        style: const TextStyle(
                            fontSize: 13.5, color: MusicStyle.muted)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.white38),
          ]),
        );
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        if (song.albumId != null)
          link(
            Icons.album,
            song.album ?? tr('Album'),
            tr('Album'),
            image: song.thumbnailAt(120),
            () => unawaited(openMusicPage(
                context,
                MusicCollection(
                    id: song.albumId!,
                    kind: MusicCollectionKind.album,
                    title: song.album ?? ''))),
          ),
        for (final a in song.artists)
          if (a.id != null)
            link(
              Icons.person,
              a.name,
              tr('Artist'),
              () => unawaited(openMusicPage(
                  context,
                  MusicCollection(
                      id: a.id!,
                      kind: MusicCollectionKind.artist,
                      title: a.name))),
            ),
        if (song.duration case final d?)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
            child: Text(tr('Length {time}', {'time': musicClock(d)}),
                style: const TextStyle(color: MusicStyle.muted)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: Text(
              kAppStoreBinary
                  ? tr('From your V-Musik server.')
                  : tr('From YouTube Music.'),
              style: const TextStyle(color: MusicStyle.muted, fontSize: 13)),
        ),
      ],
    );
  }
}
