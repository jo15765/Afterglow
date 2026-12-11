import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../utils/focus_look.dart';
import '../models/channel.dart';
import '../services/app_preferences.dart';
import '../services/channel_copy_fallback.dart';
import '../services/playlist_edits.dart';
import '../services/stream_probe.dart';
import '../services/display_match.dart';
import '../services/epg_service.dart';
import '../services/multiview_presets.dart';
import '../services/multiview_sports.dart';
import '../services/playback_service.dart'
    show PlaybackService, learnHlsHost, streamController, unlearnHlsUrl;
import '../services/live_sources.dart';
import '../services/playlist_manager.dart';
import '../services/recording_service.dart';
import '../services/real_4k_channels.dart';
import '../services/storage_service.dart';
import '../services/subtitle_tracks.dart';
import '../services/vod_buffering.dart';
import '../widgets/auto_hide_overlay.dart';
import '../widgets/data_pool_overlay.dart';
import '../widgets/game_channel_chooser.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/multiview_presets_menu.dart';
import '../widgets/ink_layer.dart';
import '../widgets/multiview_bar_button.dart';
import '../widgets/native_video_hole.dart';
import '../widgets/live_source_drawer.dart';
import '../widgets/roll_down_menu.dart';
import '../widgets/subtitle_overlay.dart';
import '../utils/skip_step.dart';
import '../services/held_key_swallow.dart';
import '../services/live_timeshift.dart';
import '../widgets/top_notice_overlay.dart';
import '../widgets/sports_mode_live_panel.dart';
import '../widgets/tv_menu_tile.dart';
import '../widgets/tv_text_field_gate.dart';
import '../l10n/l10n.dart';
import '../widgets/glass_menu.dart';
import '../widgets/connection_badge.dart';
import '../utils/refined_finish.dart';
import '../services/connection_check.dart';
import '../services/playlist_dns.dart';
import '../services/playlist_wireguard.dart';
import '../widgets/wireguard_down_dialog.dart';
import '../services/music/music_player.dart';
import '../utils/app_store.dart';

class MultiviewReturn {
  const MultiviewReturn(this.channel, this.controller);
  final Channel channel;
  final VideoPlayerHdrController? controller;
}

class MultiviewScreen extends StatefulWidget {
  const MultiviewScreen(
      {super.key,
      this.initialChannel,
      this.initialChannels = const [],
      this.initialPosition,
      this.handover});

  final ({Channel channel, VideoPlayerHdrController controller})? handover;

  final Channel? initialChannel;

  final Duration? initialPosition;

  final List<Channel> initialChannels;

  @override
  State<MultiviewScreen> createState() => _MultiviewScreenState();
}

final _tileControllers = Expando<bool>();

Widget multiviewVideo(VideoPlayerHdrController controller,
        {bool overlay = false}) =>
    _tileControllers[controller] == true
        ? NativeTileHole(
            playerId: SubtitleTracks.playerIdOf(controller),
            overlay: overlay,
            key: ObjectKey(controller))
        : VideoPlayerHdr(controller, key: ObjectKey(controller));

class _MultiviewCell {
  Channel? channel;
  VideoPlayerHdrController? controller;

  String? error;
  final FocusNode focusNode = FocusNode(debugLabel: 'multiview-cell');
}

const multiviewMaxScreens = 9;

const multiviewLayoutScreens = 4;

int? nineGridMove(int index, int shown, LogicalKeyboardKey key) {
  if (index < 0 || index >= shown) return null;
  final col = index % 3, row = index ~/ 3;
  if (key == LogicalKeyboardKey.arrowLeft) {
    return col > 0 ? index - 1 : null;
  }
  if (key == LogicalKeyboardKey.arrowRight) {
    return col < 2 && index + 1 < shown ? index + 1 : null;
  }
  if (key == LogicalKeyboardKey.arrowUp) return row > 0 ? index - 3 : null;
  if (key == LogicalKeyboardKey.arrowDown) {
    if ((row + 1) * 3 >= shown) return null;
    return math.min(index + 3, shown - 1);
  }
  return null;
}

List<Rect?> multiviewSlotRects(Size area, int slots,
    {int? enlarged,
    int? fullscreen,
    bool portrait = false,
    bool main = false,
    List<int>? pip,
    bool nine = false}) {
  const m = 12.0, g = 10.0;
  final out = List<Rect?>.filled(multiviewMaxScreens, null);
  final w0 = area.width, h0 = area.height;
  if (fullscreen != null) {
    out[fullscreen] = Offset.zero & area;
    return out;
  }
  Rect at(double left, double top, double w) =>
      Rect.fromLTWH(left, top, w, w * 9 / 16);
  if (portrait) {
    final n = slots.clamp(1, 2);
    final w = math.min(w0 - 2 * m, ((h0 - 2 * m - (n - 1) * g) / n) * 16 / 9);
    final h = w * 9 / 16;
    var top = (h0 - (n * h + (n - 1) * g)) / 2;
    for (var i = 0; i < n; i++) {
      out[i] = at((w0 - w) / 2, top, w);
      top += h + g;
    }
    return out;
  }
  if (pip != null) {
    out[0] = Offset.zero & area;

    final w = math.min(w0 * 0.24, (h0 - 4 * m - 2 * g) / 3 * 16 / 9);
    final h = w * 9 / 16;
    var top = h0 - 2 * m - h;
    for (final i in pip.take(3)) {
      if (i < 1 || i > 3) continue;
      out[i] = Rect.fromLTWH(w0 - 2 * m - w, top, w, h);
      top -= h + g;
    }
    return out;
  }
  if (nine) {
    const seam = 6.0;
    final w = math.min(
        (w0 - 2 * m - 2 * seam) / 3, ((h0 - 2 * m - 2 * seam) / 3) * 16 / 9);
    final h = w * 9 / 16;
    final left = (w0 - (3 * w + 2 * seam)) / 2;
    final top = (h0 - (3 * h + 2 * seam)) / 2;
    for (var i = 0; i < slots.clamp(0, 9); i++) {
      out[i] = at(left + (i % 3) * (w + seam), top + (i ~/ 3) * (h + seam), w);
    }
    return out;
  }
  if (main) {
    const seam = 2.0;
    final bigBox = Size(w0 * 2 / 3 - seam * 2, h0 - seam * 2);
    final bigW = math.min(bigBox.width, bigBox.height * 16 / 9);
    out[0] =
        at(seam + (bigBox.width - bigW) / 2, (h0 - bigW * 9 / 16) / 2, bigW);
    final colLeft = w0 * 2 / 3, colW = w0 / 3 - seam;
    final rowH = (h0 - seam * 4) / 3;
    for (var i = 1; i < 4; i++) {
      out[i] =
          Rect.fromLTWH(colLeft, seam + (i - 1) * (rowH + seam), colW, rowH);
    }
    return out;
  }
  final n = slots.clamp(1, 4);
  if (n == 1) {
    final w = math.min(w0 - 2 * m, (h0 - 2 * m) * 16 / 9);
    out[0] = at((w0 - w) / 2, (h0 - w * 9 / 16) / 2, w);
    return out;
  }
  if (enlarged != null && enlarged < n) {
    final others = [
      for (var i = 0; i < n; i++)
        if (i != enlarged) i
    ];
    final k = others.length;

    final bigW = math.min(w0 - 2 * m, (h0 - 2 * m - g) * 16 / 9 * 3 / 4);
    final smallW = math.min(bigW / 3, (w0 - 2 * m - (k - 1) * g) / k);
    final bigH = bigW * 9 / 16, smallH = smallW * 9 / 16;
    final top = (h0 - (bigH + g + smallH)) / 2;
    out[enlarged] = at((w0 - bigW) / 2, top, bigW);
    var left = (w0 - (k * smallW + (k - 1) * g)) / 2;
    for (final i in others) {
      out[i] = at(left, top + bigH + g, smallW);
      left += smallW + g;
    }
    return out;
  }
  if (n == 2) {
    final w = math.min((w0 - 2 * m - g) / 2, (h0 - 2 * m) * 16 / 9);
    final top = (h0 - w * 9 / 16) / 2;
    final left = (w0 - (2 * w + g)) / 2;
    out[0] = at(left, top, w);
    out[1] = at(left + w + g, top, w);
    return out;
  }
  final w = math.min((w0 - 2 * m - g) / 2, ((h0 - 2 * m - g) / 2) * 16 / 9);
  final h = w * 9 / 16;
  final top = (h0 - (2 * h + g)) / 2;
  final left = (w0 - (2 * w + g)) / 2;
  out[0] = at(left, top, w);
  out[1] = at(left + w + g, top, w);
  out[2] = n == 3 ? at((w0 - w) / 2, top + h + g, w) : at(left, top + h + g, w);
  if (n == 4) out[3] = at(left + w + g, top + h + g, w);
  return out;
}

ButtonStyle multiviewHeaderButtonStyle(Color accent) => ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? accent.withValues(alpha: 0.3)
              : null),
      side: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? BorderSide(color: accent, width: 2)
              : null),
      overlayColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.focused) ? Colors.transparent : null),
    );

typedef MultiviewInfoLook = ({
  Set<String> items,
  String corner,
  int transparency,
  int size,
});

MultiviewInfoLook? watchMultiviewInfo(BuildContext context) =>
    context.select<AppPreferences?, MultiviewInfoLook?>((p) =>
        p != null && p.dataOverlayMultiview && p.dataOverlayItems.isNotEmpty
            ? (
                items: p.dataOverlayItems,
                corner: p.dataOverlayCorner,
                transparency: p.dataOverlayTransparency,
                size: p.dataOverlaySize,
              )
            : null);

Widget multiviewInfoButton(
        {required bool on,
        required VoidCallback onPressed,
        ButtonStyle? style}) =>
    TextButton.icon(
      style: style,
      onPressed: onPressed,
      icon: Icon(on ? Icons.analytics : Icons.analytics_outlined,
          color: on ? Colors.amber : Colors.white, size: 18),
      label: Text(tr('Stream info'),
          style: TextStyle(color: on ? Colors.amber : Colors.white)),
    );

RollDownMenuItem<String> multiviewInfoMenuItem(bool on) => RollDownMenuItem(
    value: 'info',
    icon: on ? Icons.analytics : Icons.analytics_outlined,
    label: on ? tr('Hide stream info') : tr('Show stream info'));

class MultiviewHeaderStrip extends StatelessWidget {
  const MultiviewHeaderStrip(
      {super.key, required this.buttons, required this.trailing});

  final List<Widget> buttons;
  final Widget trailing;

  static Widget hint(String text) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.volume_up, color: Colors.amber, size: 16),
        const SizedBox(width: 4),
        Text(text,
            maxLines: 1,
            style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ]);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: IntrinsicWidth(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: buttons),
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: trailing,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

Future<void> showMultiviewTips(BuildContext context) async {
  final storage = context.read<StorageService>();
  if (storage.getMultiviewHideTips()) return;
  var dontShow = false;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(

        scrollable: true,
        backgroundColor: const Color(0xFF1A1A1A),
        title: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.amber),
            const SizedBox(width: 8),
            Text(tr('Before you start'),
                style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Every screen in Multiview is its own connection to your provider. Your playlist must allow at least as many connections as screens you open (see Max connections in Playlist Manager).\n\nIf two screens share an account that allows only one connection, they keep kicking each other off and will freeze or buffer. Tip: use channels from different playlists, one per account.\n\nA screen that freezes restarts on its own. If it doesn\'t, press OK on it and choose Reload.'),
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 12),
              GlassFocusFrame(
                  child: CheckboxListTile(
                value: dontShow,
                onChanged: (v) => setDialogState(() => dontShow = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Don\'t show this again'),
                    style: const TextStyle(color: Colors.white)),
              )),
            ],
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('OK')),
          ),
        ],
      ),
    ),
  );
  if (dontShow) await storage.setMultiviewHideTips(true);
}

Future<void> showNineScreensNotice(BuildContext context) async {
  final storage = context.read<StorageService>();
  if (storage.getMultiviewNineTipHidden()) return;
  var dontShow = false;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF1A1A1A),
        title: Row(
          children: [
            const Icon(Icons.apps, color: Colors.amber),
            const SizedBox(width: 8),
            Text(tr('9 screens'), style: const TextStyle(color: Colors.white)),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('9 screens means 9 video decoders and 9 connections to your providers at once: your playlists must allow that many (see Max connections in Playlist Manager).\n\nChannels in 720p or 1080p work best. A weaker box may not keep up: screens can stutter, and some take a moment to reconnect.'),
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 12),
              GlassFocusFrame(
                  child: CheckboxListTile(
                value: dontShow,
                onChanged: (v) => setDialogState(() => dontShow = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Don\'t show this again'),
                    style: const TextStyle(color: Colors.white)),
              )),
            ],
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('OK')),
          ),
        ],
      ),
    ),
  );
  if (dontShow) await storage.setMultiviewNineTipHidden(true);
}

bool isDecoderShortageError(String raw) {
  final lower = raw.toLowerCase();
  return lower.contains('error_code_decoder_init_failed') ||
      lower.contains('error_code_decoder_query_failed') ||
      lower.contains('decoderinitializationexception') ||
      lower.contains('insufficient resource') ||
      lower.contains('error_insufficient_resource') ||
      lower.contains('resources_reclaimed') ||
      lower.contains('reclaimed');
}

String multiviewTileErrorText(String raw) => isDecoderShortageError(raw)
    ? tr(
        'No video decoder left for this screen. Close a screen, or pick a 720p channel.')
    : tr('This screen couldn\'t play. Press OK for Reload or Change channel.');

class MultiviewTileError extends StatelessWidget {
  const MultiviewTileError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFF1A1A1A),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline,
                        color: Colors.amber, size: 28),
                    const SizedBox(height: 6),
                    Text(message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 14, height: 1.3)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _MultiviewScreenState extends State<MultiviewScreen> {

  int get _cellCount => _nine ? multiviewMaxScreens : multiviewLayoutScreens;
  static const _anim = Duration(milliseconds: 280);
  final List<_MultiviewCell> _cells =
      List.generate(multiviewMaxScreens, (_) => _MultiviewCell());

  final _active = ValueNotifier<int>(0);
  int get _activeCell => _active.value;
  set _activeCell(int index) => _active.value = index;

  int _slots = 1;

  int? _enlarged;

  int? _fullscreen;

  bool _barShown = false;
  Timer? _barTimer;
  bool _barBusy = false;
  final _barFirst = FocusNode(debugLabel: 'multiview-bar-first');
  final _barScope = FocusScopeNode(debugLabel: 'multiview-bar');
  List<VideoAudioTrack> _barAudio = const [];
  List<SubtitleTrack> _barSubs = const [];
  static const _barIdle = Duration(seconds: 6);

  VideoPlayerHdrController? _shiftOn;
  TimeshiftState? _shift;
  Timer? _shiftTimer;

  bool _othersHidden = false;
  int? _shrinking;

  bool _main = false;

  bool _pip = false;

  bool _nine = false;

  int? _pipPicking;

  List<int> get _pipShown => [
        for (var i = 1; i < _cellCount; i++)
          if (_cells[i].channel != null || _pipPicking == i) i
      ];

  bool get _bigLayout => (_main || _pip) && !_portrait;

  List<Rect?> _rects = List.filled(multiviewMaxScreens, null);

  bool _headerShown = true;
  Timer? _headerTimer;
  final _headerScope = FocusScopeNode(debugLabel: 'multiview-header');
  final _headerFirst = FocusNode(debugLabel: 'multiview-header-first');

  void _revealHeader({bool focus = false}) {
    _headerTimer?.cancel();
    if (!_headerShown) setState(() => _headerShown = true);
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _headerFirst.requestFocus();
      });
    } else {
      _hideHeaderSoon(const Duration(seconds: 4));
    }
  }

  void _hideHeaderSoon([Duration after = const Duration(milliseconds: 1500)]) {
    _headerTimer?.cancel();
    _headerTimer = Timer(after, () {
      if (mounted && !_headerScope.hasFocus && _headerShown) {
        setState(() => _headerShown = false);
      }
    });
  }

  void _onHeaderFocus() {
    if (_headerScope.hasFocus) {
      _headerTimer?.cancel();
    } else {
      _hideHeaderSoon();
    }
  }

  KeyEventResult _onGridKey(FocusNode node, KeyEvent e) {
    if (_swapMode) return _onSwapKey(e);
    if (_pip &&
        !_portrait &&
        _fullscreen == null &&
        (e is KeyDownEvent || e is KeyRepeatEvent)) {
      final moved = _pipKey(e.logicalKey);
      if (moved != null) return moved;
    }
    final full = _fullscreen;
    if (full != null && e is KeyDownEvent) {
      final key = e.logicalKey;
      if (key == LogicalKeyboardKey.arrowDown) {
        _showBar();
        return KeyEventResult.handled;
      }
      if (_isPlayPauseKey(key)) {
        unawaited(_togglePause(full));
        return KeyEventResult.handled;
      }
      if (_skipKey(full, key)) return KeyEventResult.handled;
    }
    if (_nine &&
        !_portrait &&
        full == null &&
        (e is KeyDownEvent || e is KeyRepeatEvent)) {
      final moved = _nineKey(e.logicalKey, repeat: e is KeyRepeatEvent);
      if (moved != null) return moved;
    }
    if (e is! KeyDownEvent ||
        e.logicalKey != LogicalKeyboardKey.arrowUp ||
        _fullscreen != null) {
      return KeyEventResult.ignored;
    }
    final i = _cells.indexWhere((c) => c.focusNode.hasFocus);
    if (i < 0 || _rects[i] == null) return KeyEventResult.ignored;
    final top = _rects.whereType<Rect>().map((r) => r.top).reduce(math.min);
    if (_rects[i]!.top > top + 1) return KeyEventResult.ignored;
    _revealHeader(focus: true);
    return KeyEventResult.handled;
  }

  KeyEventResult? _nineKey(LogicalKeyboardKey key, {bool repeat = false}) {
    final arrows = {
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
    };
    if (!arrows.contains(key)) return null;
    final i = _cells.indexWhere((c) => c.focusNode.hasFocus);
    if (i < 0) return null;
    final to = nineGridMove(i, math.min(_slots, _maxSlots), key);
    if (to != null) {
      _cells[to].focusNode.requestFocus();
    } else if (key == LogicalKeyboardKey.arrowUp && !repeat) {
      _revealHeader(focus: true);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult? _pipKey(LogicalKeyboardKey key) {
    final i = _cells.indexWhere((c) => c.focusNode.hasFocus);
    if (i < 0) return null;
    final small = [
      for (final j in _pipShown)
        if (_rects[j] != null) j
    ];
    void focus(int j) => _cells[j].focusNode.requestFocus();
    if (i == 0) {
      if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowDown) {
        if (small.isNotEmpty) focus(small.first);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) return KeyEventResult.handled;
      return null;
    }
    final k = small.indexOf(i);
    if (k < 0) return null;
    if (key == LogicalKeyboardKey.arrowLeft) {
      focus(0);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      k + 1 < small.length ? focus(small[k + 1]) : _revealHeader(focus: true);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (k > 0) focus(small[k - 1]);
    } else if (key != LogicalKeyboardKey.arrowRight) {
      return null;
    }
    return KeyEventResult.handled;
  }

  bool _portrait = false;

  Future<void> _setPortrait(bool on) async {
    if (on == _portrait || !mounted) return;
    setState(() {
      _portrait = on;
      if (on) _enlarged = null;
    });
    if (on && _activeCell >= 2) {
      final i = _cells[0].channel != null ? 0 : 1;
      if (_cells[i].channel != null) await _setActive(i);
    }
    for (var i = 2; i < _cellCount; i++) {
      final c = _cells[i].controller;
      if (c == null) continue;
      await (on ? c.pause() : c.play());
    }
  }

  int get _maxSlots => _portrait ? 2 : _cellCount;

  void _nextLayout() {
    final main = !_main && !_pip && !_nine;
    final pip = _main;
    final nine = _pip;

    final closed = <VideoPlayerHdrController>[];
    if (_nine && !nine) {
      final playing = [
        for (var i = 0; i < multiviewMaxScreens; i++)
          if (_cells[i].channel != null) i
      ];
      if (playing.length > multiviewLayoutScreens) {
        final keep = playing.take(multiviewLayoutScreens).toList();
        if (!keep.contains(_activeCell) &&
            _cells[_activeCell].channel != null) {
          keep[multiviewLayoutScreens - 1] = _activeCell;
        }
        for (final i in playing) {
          if (keep.contains(i)) continue;
          if (_cells[i].controller case final c?) closed.add(c);
          _cells[i]
            ..channel = null
            ..controller = null
            ..error = null;
        }
      }
    }
    setState(() {
      _main = main;
      _pip = pip;
      _nine = nine;
      _fullscreen = null;
      _othersHidden = false;
      _pipPicking = null;
      _swapMode = false;
      _enlarged = null;
      if (main || pip) {
        _slots = _cellCount;
      } else {
        final active = _cells[_activeCell].controller;
        final activeChannel = _cells[_activeCell].channel;
        final playing = [
          for (final c in _cells)
            if (c.channel != null) (c.channel, c.controller, c.error)
        ];
        for (var i = 0; i < multiviewMaxScreens; i++) {
          _cells[i]
            ..channel = i < playing.length ? playing[i].$1 : null
            ..controller = i < playing.length ? playing[i].$2 : null
            ..error = i < playing.length ? playing[i].$3 : null;
        }
        _slots = math.max(1, playing.length);
        final a = active != null
            ? _cells.indexWhere((c) => c.controller == active)
            : _cells.indexWhere((c) => c.channel == activeChannel);
        _activeCell = a < 0 ? 0 : a;
      }
    });
    for (final c in closed) {
      unawaited(c.dispose());
    }
    final storage = context.read<StorageService>();
    unawaited(storage.setMultiviewMain(main));
    unawaited(storage.setMultiviewPip(pip));
    unawaited(storage.setMultiviewNine(nine));
    unawaited(storage.setMultiviewQuad(false));
    debugPrint('Multiview: layout '
        '${nine ? '9 screens' : pip ? 'picture in picture' : main ? '1 + 3' : 'equal'}'
        '${closed.isEmpty ? '' : ' (${closed.length} screen(s) closed)'}');
    if (closed.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 5),
          content: Text(
              tr('Only 4 screens fit this layout: the others were closed.'))));
    }
    _reportTiles();
    _applyFrameSaver();
    final focus = _cells[_activeCell].channel != null ? _activeCell : 0;
    _cells[focus].focusNode.requestFocus();
    if (nine) unawaited(showNineScreensNotice(context));
  }

  Future<void> _addPipScreen() async {
    final index = _cells.indexWhere((c) => c.channel == null);
    if (index < 0) return;
    setState(() => _pipPicking = index);
    _cells[index].focusNode.requestFocus();
    await _openPicker(index);
    if (!mounted) return;
    setState(() => _pipPicking = null);
    if (_cells[index].channel == null) _cells[0].focusNode.requestFocus();
  }

  void _moveToMain(int index) {
    if (index == 0) return;
    final a = _cells[0], b = _cells[index];
    final channel = a.channel, controller = a.controller, error = a.error;
    a
      ..channel = b.channel
      ..controller = b.controller
      ..error = b.error;
    b
      ..channel = channel
      ..controller = controller
      ..error = error;
    if (_activeCell == index) {
      _activeCell = 0;
    } else if (_activeCell == 0) {
      _activeCell = index;
    }
    setState(() {});
    a.focusNode.requestFocus();
  }

  bool _swapMode = false;

  int _swapCount = 0;

  bool get _canSwap =>
      _bigLayout &&
      _cells.where((c) => c.channel != null && c.controller != null).length >=
          2;

  void _enterSwapMode() {
    if (!_canSwap) return;

    if (_cells[0].channel == null || _cells[0].controller == null) {
      _moveToMain(
          _cells.indexWhere((c) => c.channel != null && c.controller != null));
    }
    setState(() => _swapMode = true);
    _setSwapAudio();
    _cells[0].focusNode.requestFocus();
    _hideHeaderSoon(Duration.zero);
  }

  void _exitSwapMode() {
    if (_swapMode) setState(() => _swapMode = false);
  }

  void _rotateSwap(int step) {
    final slots = [
      for (var i = 0; i < _cellCount; i++)
        if (_cells[i].channel != null && _cells[i].controller != null) i
    ];
    if (slots.length < 2) return;
    final order = swapRotation(slots, step);
    final moved = [
      for (final from in order) (_cells[from].channel, _cells[from].controller)
    ];
    for (var k = 0; k < slots.length; k++) {
      _cells[slots[k]]
        ..channel = moved[k].$1
        ..controller = moved[k].$2;
    }
    setState(() => _swapCount++);
    if (_swapMode) _setSwapAudio();
  }

  void _setSwapAudio() {
    _activeCell = 0;
    for (var i = 0; i < _cellCount; i++) {
      unawaited(_cells[i].controller?.setVolume(i == 0 ? 1.0 : 0.0));
    }
    _applyFrameSaver();
  }

  KeyEventResult _onSwapKey(KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight) {
      _rotateSwap(1);
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft) {
      _rotateSwap(-1);
    } else {
      return KeyEventResult.ignored;
    }
    _cells[0].focusNode.requestFocus();
    return KeyEventResult.handled;
  }

  static ButtonStyle _headerButtonStyle(Color accent) =>
      multiviewHeaderButtonStyle(accent);

  Future<void> _addScreen() async {
    if (_slots >= _maxSlots) return;
    final index = _slots;
    setState(() => _slots++);
    _cells[index].focusNode.requestFocus();
    await _openPicker(index);
    if (!mounted || _cells[index].channel != null) return;
    if (_slots == index + 1) setState(() => _slots--);
    _cells[math.max(0, index - 1)].focusNode.requestFocus();
  }

  Future<void> _openPresets() async {
    final preset = await showMultiviewPresets(context,
        now: (
          channels: [
            for (var i = 0; i < (_main || _pip ? _cellCount : _slots); i++)
              _cells[i].channel,
          ],
          main: _main,
          pip: _pip,
          audio: _activeCell,
        ),
        nine: _nine);
    if (preset == null || !mounted) return;
    await _openPreset(preset);
  }

  Future<void> _openPreset(MultiviewPreset preset) async {
    final found = MultiviewPresets.resolve(preset,
        context.read<PlaylistManager>().visibleChannels(category: 'tv'));
    tellMissingPresetChannels(context, found.missing, preset.count);

    final main = preset.main && !_portrait;
    final pip = preset.pip && !_portrait;

    final nine = preset.nine && !main && !pip;
    final places = nine ? multiviewMaxScreens : multiviewLayoutScreens;
    final soundChannel = preset.audio < found.channels.length
        ? found.channels[preset.audio]
        : null;
    final List<Channel?> wanted = main || pip
        ? found.channels.take(places).toList()
        : found.channels
            .whereType<Channel>()
            .take(_portrait && !nine ? 2 : places)
            .toList();
    if (wanted.every((c) => c == null)) return;
    var sound = soundChannel == null ? -1 : wanted.indexOf(soundChannel);
    if (sound < 0) sound = wanted.indexWhere((c) => c != null);
    debugPrint('MultiviewPresets: opening "${preset.name}" '
        '(${nine ? '9 screens' : pip ? 'picture in picture' : main ? '1 + 3' : 'equal'}, '
        '${wanted.whereType<Channel>().length} '
        'of ${preset.count} found)');
    final playing = <String, (Channel, VideoPlayerHdrController)>{
      for (final c in _cells)
        if (c.channel != null && c.controller != null)
          c.channel!.id: (c.channel!, c.controller!),
    };
    final placed = List<(Channel, VideoPlayerHdrController)?>.generate(
        multiviewMaxScreens,
        (i) => i < wanted.length && wanted[i] != null
            ? playing.remove(wanted[i]!.id)
            : null);
    setState(() {
      _swapMode = false;
      _enlarged = null;
      _fullscreen = null;
      _othersHidden = false;
      _main = main;
      _pip = pip;
      _nine = nine;
      _pipPicking = null;
      _slots = main || pip ? places : math.max(1, wanted.length);
      for (var i = 0; i < multiviewMaxScreens; i++) {
        _cells[i]
          ..channel = placed[i]?.$1
          ..controller = placed[i]?.$2
          ..error = null;
      }
      _activeCell = sound;
    });
    final storage = context.read<StorageService>();
    unawaited(storage.setMultiviewMain(main));
    unawaited(storage.setMultiviewPip(pip));
    unawaited(storage.setMultiviewNine(nine));
    unawaited(storage.setMultiviewQuad(false));

    for (final (_, controller) in playing.values) {
      await controller.dispose();
    }
    if (!mounted) return;
    for (var i = 0; i < multiviewMaxScreens; i++) {
      unawaited(_cells[i].controller?.setVolume(i == sound ? 1.0 : 0.0));
    }
    _cells[sound].focusNode.requestFocus();
    _reportTiles();
    _applyFrameSaver();
    if (nine) await showNineScreensNotice(context);
    if (!mounted) return;
    for (var i = 0; i < wanted.length; i++) {
      final channel = wanted[i];
      if (channel == null || _cells[i].controller != null) continue;
      if (!mounted) return;
      await _assign(i, channel);
    }
  }

  void _removeScreen(int index) {
    final old = _cells[index].controller;
    if (_main || _pip) {
      setState(() {
        _cells[index]
          ..channel = null
          ..controller = null
          ..error = null;
        _swapMode = false;
        if (_fullscreen == index) {
          _fullscreen = null;
          _othersHidden = false;
        }
      });
      unawaited(old?.dispose());

      if (_pip && index == 0) {
        if (_pipShown.firstOrNull case final next?) {
          _moveToMain(next);
          unawaited(_setActive(0));
        }
      } else if (_pip) {
        _cells[0].focusNode.requestFocus();
      }
      return;
    }
    final wasActive = index == _activeCell;
    setState(() {
      for (var j = index; j < _slots - 1; j++) {
        _cells[j]
          ..channel = _cells[j + 1].channel
          ..controller = _cells[j + 1].controller
          ..error = _cells[j + 1].error;
      }
      _cells[_slots - 1]
        ..channel = null
        ..controller = null
        ..error = null;
      if (_slots > 1) _slots--;
      if (_activeCell > index) _activeCell--;
      if (_activeCell >= _slots) _activeCell = _slots - 1;
      final e = _enlarged;
      _enlarged = e == null || e == index
          ? null
          : e > index
              ? e - 1
              : e;
      if (_fullscreen == index) {
        _fullscreen = null;
        _othersHidden = false;
      }
      if (_slots < 2) _enlarged = null;
    });
    unawaited(old?.dispose());
    final focus = math.min(index, _slots - 1);
    _cells[focus].focusNode.requestFocus();
    if (wasActive && _cells[focus].controller != null) {

      unawaited(_cells[focus].controller!.setVolume(1.0));
      _activeCell = focus;
    }
  }

  void _toggleEnlarge(int index) {
    if (_slots < 2 ||
        _portrait ||
        _fullscreen != null ||
        _main ||
        _pip ||
        _nine) {
      return;
    }
    setState(() => _enlarged = _enlarged == index ? null : index);
  }

  Future<void> _enterFullscreen(int index) async {
    if (_cells[index].channel == null) return;
    await _setActive(index);
    if (!mounted) return;
    _barTimer?.cancel();
    setState(() {
      _fullscreen = index;
      _othersHidden = true;
      _barShown = false;
    });
    unawaited(_armShift(index));
    _hideHeaderSoon(Duration.zero);
  }

  void _exitFullscreen() {
    final index = _fullscreen;
    if (index == null) return;
    _barTimer?.cancel();
    setState(() {
      _fullscreen = null;
      _shrinking = index;
      _barShown = false;
    });
    unawaited(_dropShift());

    Future<void>.delayed(_anim, () {
      if (mounted && _fullscreen == null) {
        setState(() => _othersHidden = false);
      }
    });
    _cells[index].focusNode.requestFocus();
  }

  static bool _isPlayPauseKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.mediaPlayPause ||
      key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.mediaPause;

  Future<void> _showBar() async {
    final index = _fullscreen;
    if (index == null) return;
    if (!_barShown) setState(() => _barShown = true);
    _armBarTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _barShown) _barFirst.requestFocus();
    });
    final c = _cells[index].controller;
    if (c == null) return;
    var audio = const <VideoAudioTrack>[];
    var subs = const <SubtitleTrack>[];
    try {
      audio = await c.getAudioTracks();
    } catch (_) {}
    try {
      subs = await SubtitleTracks.list(SubtitleTracks.playerIdOf(c));
    } catch (_) {}
    if (!mounted || _fullscreen != index || !_barShown) return;
    setState(() {
      _barAudio = audio;
      _barSubs = subs;
    });
  }

  void _armBarTimer() {
    _barTimer?.cancel();
    if (_barBusy) return;
    _barTimer = Timer(_barIdle, _hideBar);
  }

  void _hideBar() {
    _barTimer?.cancel();
    if (!_barShown || !mounted) return;
    setState(() => _barShown = false);
    final index = _fullscreen;
    if (index != null) _cells[index].focusNode.requestFocus();
  }

  KeyEventResult _onBarKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    _armBarTimer();
    final index = _fullscreen;
    if (e is KeyDownEvent && index != null) {
      if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
        HeldKeySwallow.restOfPress(e.logicalKey);
        _hideBar();
        return KeyEventResult.handled;
      }
      if (_isPlayPauseKey(e.logicalKey)) {
        unawaited(_togglePause(index));
        return KeyEventResult.handled;
      }
      if (_skipKey(index, e.logicalKey)) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _skipKey(int index, LogicalKeyboardKey key) {
    final back = key == LogicalKeyboardKey.mediaRewind;
    if (!back && key != LogicalKeyboardKey.mediaFastForward) return false;
    if (!_canSkip(index)) return false;
    unawaited(_skip(index, back ? -SkipStep.tap : SkipStep.tap));
    return true;
  }

  bool _canSkip(int index) {
    final cell = _cells[index];
    final c = cell.controller;
    if (c == null || cell.channel == null) return false;
    return !cell.channel!.isLive || (_shiftOn == c && _shift?.on == true);
  }

  Future<void> _skip(int index, Duration by) async {
    final cell = _cells[index];
    final c = cell.controller;
    if (c == null) return;
    if (cell.channel?.isLive != true) return _seekBy(index, by);
    final s = await LiveTimeshift.jump(c, by);
    if (mounted && s != null && _shiftOn == c) setState(() => _shift = s);
  }

  Future<void> _armShift(int index) async {
    final cell = _cells[index];
    final c = cell.controller;
    if (c == null || cell.channel?.isLive != true) return;
    if (!LiveTimeshift.supported || LiveTimeshift.minutes <= 0) return;
    if (_shiftOn == c) return;
    await _dropShift();
    if (!mounted || _fullscreen != index || cell.controller != c) return;
    final why = await LiveTimeshift.arm(c, tile: true);
    debugPrint('Multiview: screen ${index + 1} timeshift '
        '${why == null ? 'on, ${LiveTimeshift.minutes} min' : 'off ($why)'}');
    if (why != null || !mounted) return;
    if (_fullscreen != index || cell.controller != c) {
      unawaited(LiveTimeshift.switchOff(c));
      return;
    }
    _shiftOn = c;
    _shiftTimer?.cancel();

    _shiftTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_barShown || _shiftOn != c) return;
      final s = await LiveTimeshift.state(c);
      if (mounted && _shiftOn == c && s != _shift) setState(() => _shift = s);
    });
    final s = await LiveTimeshift.state(c);
    if (mounted && _shiftOn == c) setState(() => _shift = s);
  }

  Future<void> _dropShift() async {
    final c = _shiftOn;
    _shiftTimer?.cancel();
    _shiftTimer = null;
    _shiftOn = null;
    _shift = null;
    if (c == null) return;
    debugPrint('Multiview: timeshift off (left full screen)');
    await LiveTimeshift.switchOff(c);
  }

  Future<T?> _barMenu<T>(Future<T?> Function() open) async {
    _barBusy = true;
    _barTimer?.cancel();
    try {
      return await open();
    } finally {
      _barBusy = false;
      if (mounted) _armBarTimer();
    }
  }

  Future<void> _pickBarAudio(int index) async {
    final c = _cells[index].controller;
    if (c == null) return;
    final tracks = _barAudio;
    final picked = await _barMenu(() => showRollDownMenu<String>(
          context,
          anchor: null,
          title: tr('Audio track'),
          items: [
            for (final (i, t) in tracks.indexed)
              RollDownMenuItem(
                value: t.id,
                icon: t.isSelected ? Icons.check_circle : Icons.circle_outlined,
                label: () {
                  final name = audioTrackName(t.label, t.language);
                  return name.isNotEmpty ? name : tr('Audio {n}', {'n': i + 1});
                }(),
                selected: t.isSelected,
              ),
          ],
        ));
    if (picked == null || !mounted || _cells[index].controller != c) return;
    try {
      await c.selectAudioTrack(picked);
      final audio = await c.getAudioTracks();
      if (mounted) setState(() => _barAudio = audio);
    } catch (_) {}
  }

  Future<void> _pickBarSubtitles(int index) async {
    final c = _cells[index].controller;
    if (c == null) return;
    final id = SubtitleTracks.playerIdOf(c);
    final tracks = _barSubs;
    final none = !tracks.any((t) => t.selected);

    final picked = await _barMenu(() => showRollDownMenu<int>(
          context,
          anchor: null,
          title: tr('Subtitles'),
          items: [
            RollDownMenuItem(
                value: -1,
                icon: none ? Icons.check_circle : Icons.circle_outlined,
                label: tr('Off'),
                selected: none),
            for (final (i, t) in tracks.indexed)
              RollDownMenuItem(
                value: i,
                icon: t.selected ? Icons.check_circle : Icons.circle_outlined,
                label: () {
                  final name = audioTrackName(t.label, t.language);
                  final base = name.isNotEmpty ? name : '${i + 1}';
                  return t.closedCaptions ? '$base · CC' : base;
                }(),
                selected: t.selected,
              ),
          ],
        ));
    if (picked == null || !mounted || _cells[index].controller != c) return;
    try {
      await SubtitleTracks.select(id, picked < 0 ? null : tracks[picked]);
      final subs = await SubtitleTracks.list(id);
      if (mounted) setState(() => _barSubs = subs);
    } catch (_) {}
  }

  Widget _buildFullscreenBar(int index) {
    final cell = _cells[index];
    final channel = cell.channel;
    final c = cell.controller;
    if (channel == null) return const SizedBox.shrink();
    final live = channel.isLive;
    final now = live
        ? context.read<EpgService>().getCurrentProgram(channel.epgId)?.title
        : null;
    final playing = c?.value.isPlaying ?? false;
    final behind = live && _shiftOn == c && _shift?.on == true
        ? _shift!.behind
        : Duration.zero;
    final buttons = <Widget>[
      MultiviewBarButton(
        focusNode: _barFirst,
        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
        label: playing ? tr('Pause') : tr('Play'),
        onPressed: () => _togglePause(index),
      ),
      if (_canSkip(index)) ...[
        MultiviewBarButton(
          icon: const SkipIcon(forward: false),
          label: tr('Back {seconds} s', {'seconds': '${SkipStep.seconds}'}),
          onPressed: () => _skip(index, -SkipStep.tap),
        ),
        MultiviewBarButton(
          icon: const SkipIcon(forward: true),
          label: tr('Ahead {seconds} s', {'seconds': '${SkipStep.seconds}'}),
          onPressed: () => _skip(index, SkipStep.tap),
        ),
        if (behind > Duration.zero)
          MultiviewBarButton(
            icon: const Icon(Icons.skip_next),
            label: tr('LIVE'),

            onPressed: () => _skip(index, const Duration(hours: 24)),
          ),
      ],
      if (_barAudio.length > 1)
        MultiviewBarButton(
          icon: const Icon(Icons.multitrack_audio),
          label: tr('Audio track'),
          onPressed: () => _pickBarAudio(index),
        ),
      if (_barSubs.isNotEmpty)
        MultiviewBarButton(
          icon: const Icon(Icons.closed_caption_outlined),
          label: tr('Subtitles'),
          onPressed: () => _pickBarSubtitles(index),
        ),
      if (live)
        MultiviewBarButton(
          icon: const Icon(Icons.layers_outlined),
          label: tr('Stream sources'),
          onPressed: () {
            _hideBar();
            _openSources(index);
          },
        ),
      MultiviewBarButton(
        icon: const Icon(Icons.refresh),
        label: tr('Reload'),
        onPressed: () => _reload(index),
      ),
      MultiviewBarButton(
        icon: const Icon(Icons.fullscreen_exit),
        label: tr('Exit full screen'),
        onPressed: _exitFullscreen,
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xE6000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600)),
                if (behind >= const Duration(seconds: 1))
                  Text(LiveTimeshift.behindLabel(behind),
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                if (now != null)
                  Text(now,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13)),
                if (!live && c != null)
                  ValueListenableBuilder<VideoPlayerHdrValue>(
                    valueListenable: c,
                    builder: (context, v, _) => Text(
                        '${_clock(v.position)} / ${_clock(v.duration)}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          FocusScope(
            node: _barScope,
            child: Focus(

              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onBarKey,
              child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
            ),
          ),
        ],
      ),
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  Future<void> _togglePause(int index) async {
    final c = _cells[index].controller;
    if (c == null) return;
    await (c.value.isPlaying ? c.pause() : c.play());
    if (mounted) setState(() {});
  }

  List<RecordingEntry> _recordings() => RecordingService.supported
      ? [
          for (final r in RecordingService.instance.items)
            if (!r.isDownload && r.playable) r
        ]
      : const [];

  Future<void> _addRecording(int index) async {
    final list = _recordings();
    if (list.isEmpty) return;
    final rect = rollDownAnchorOf(_cells[index].focusNode.context);
    const width = 420.0;
    final anchor = rect == null
        ? null
        : Rect.fromLTWH(math.max(rect.left + 8, rect.right - width - 8),
            rect.top, width, 0);
    final picked = await showRollDownMenu<RecordingEntry>(
      context,
      anchor: anchor,
      centered: false,
      width: width,
      title: tr('Recordings'),
      items: [
        for (final r in list)
          RollDownMenuItem(
              value: r,
              icon: r.state == RecState.recording
                  ? Icons.fiber_manual_record
                  : Icons.play_circle_outline,
              label: r.title,
              subtitle: r.channelName),
      ],
    );
    if (picked == null || !mounted) return;
    final channel = RecordingService.instance.channelFor(picked);
    if (_slots >= _maxSlots) {
      await _assignPicked(index, channel);
      return;
    }
    final target = _slots;
    setState(() => _slots++);
    _cells[target].focusNode.requestFocus();
    await _assignPicked(target, channel);
    if (!mounted || _cells[target].channel != null) return;
    if (_slots == target + 1) setState(() => _slots--);
    _cells[index].focusNode.requestFocus();
  }

  Future<void> _seekBy(int index, Duration by) async {
    final c = _cells[index].controller;
    if (c == null) return;
    final end = c.value.duration;
    var to = c.value.position + by;
    if (to < Duration.zero) to = Duration.zero;
    if (end > Duration.zero && to > end) to = end;
    await c.seekTo(to);
  }

  Future<void> _showTips() => showMultiviewTips(context);

  Timer? _statsTimer;
  static const _stats = MethodChannel('vespertv/stats');
  final _lastRendered = <VideoPlayerHdrController, int>{};
  final _lastDropped = <VideoPlayerHdrController, int>{};

  final _lastCounters = <VideoPlayerHdrController, List<int>>{};

  int _overloadTicks = 0;
  final _overloadHistory = <bool>[];
  bool _overloadHinted = false;

  void _checkOverload(int playing, List<int> starvedCells) {
    final starved = starvedCells.length;

    final bad =
        playing >= 3 && (starved >= 2 || starvedCells.contains(_activeCell));
    _overloadHistory.add(bad);
    if (_overloadHistory.length > 3) _overloadHistory.removeAt(0);
    _overloadTicks = bad ? _overloadHistory.where((b) => b).length : 0;
    if (playing < 3 && _saverEngaged) {
      _saverEngaged = false;
      _applyFrameSaver();
    }
    if (_overloadTicks < 1 || !mounted) return;
    if (_frameSaver == 'auto' && !_saverEngaged) {

      _saverEngaged = true;
      _overloadTicks = 0;
      _overloadHistory.clear();
      debugPrint('Multiview: frame saver on ($starved of $playing screens '
          'dropping most frames with a full buffer)');
      _applyFrameSaver();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(tr('Frame saver on: silent screens skip every other '
            'frame so this box can keep up.')),
      ));
      return;
    }

    if (_overloadTicks < 2) return;
    if (_frameSaver != 'off' && !_lighterBusy) {
      final targets = [
        for (var i = 0; i < _cells.length; i++)
          if (i != _activeCell &&
              _cells[i].channel?.isLive == true &&
              (_heights[i] ?? 0) > 720 &&
              !_lighterTried.contains(_cells[i].channel!.id))
            i
      ]..sort((a, b) {

          final s = (starvedCells.contains(b) ? 1 : 0) -
              (starvedCells.contains(a) ? 1 : 0);
          if (s != 0) return s;
          return (_tickThinned[a] ?? 0).compareTo(_tickThinned[b] ?? 0);
        });
      if (targets.isNotEmpty) {
        _overloadTicks = 0;
        _overloadHistory.clear();
        unawaited(_lighterCopy(targets.first));
        return;
      }
    }
    if (_overloadHinted) return;
    _overloadHinted = true;
    debugPrint('Multiview: decoder overloaded ($starved of $playing screens '
        'dropping most frames with a full buffer)');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 10),
      content: Text(tr('This box can\'t decode this many full-HD screens at '
          'once. Close a screen, or pick an HD or SD version of a channel.')),
    ));
  }

  final _heights = <int, int>{};
  final _tickThinned = <int, int>{};

  final _lighterTried = <String>{};
  final _lighter = <String>{};
  bool _lighterBusy = false;
  bool _tipShown = false;

  final _measured = <VideoPlayerHdrController>{};

  Future<void> _lighterCopy(int index) async {
    final channel = _cells[index].channel;
    if (channel == null) return;
    _lighterBusy = true;
    _lighterTried.add(channel.id);
    try {
      final pm = context.read<PlaylistManager>();
      final copies = pm.measuredCopiesOf(channel);
      bool fits(ProbeResult? p) =>
          p != null &&
          p.ok &&
          p.height != null &&
          p.height! >= 340 &&
          p.height! <= 720;
      final known = [
        for (final (c, p) in copies)
          if (fits(p)) (c, p!.height!)
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      Channel? pick = known.firstOrNull?.$1;
      if (pick == null) {

        int order(Channel c) {
          final r = ChannelCopyFallback.qualityRank(c.sourceName);
          return r <= 3 ? 3 - r : r;
        }

        final unknown = [
          for (final (c, p) in copies)
            if (p == null) c
        ]..sort((a, b) => order(a).compareTo(order(b)));
        final probe = StreamProbe();
        for (final c in unknown.take(4)) {
          if (!mounted || _cells[index].channel?.id != channel.id) return;
          final r = await probe.probe(c);
          debugPrint('Multiview: copy test ${c.name}: ${r.label}');
          unawaited(pm.recordMeasured(c, r));
          if (StreamProbe.isRefusal(r)) break;
          if (fits(r)) {
            pick = c;
            break;
          }
        }
      }
      if (!mounted || _cells[index].channel?.id != channel.id) return;
      if (pick == null) {
        debugPrint('Multiview: no 720p copy of ${channel.name} '
            '(${copies.length} copies)');
        return;
      }
      debugPrint('Multiview: screen ${index + 1} ${channel.name} -> '
          'lighter copy ${pick.name}');
      _lighter.add(pick.id);
      _lighterTried.add(pick.id);
      await _assign(index, pick);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(tr('Screen {n} now plays a 720p copy: {name}',
            {'n': index + 1, 'name': pick.name})),
      ));
    } finally {
      _lighterBusy = false;
    }
  }

  late String _frameSaver =
      context.read<StorageService>().getMultiviewFrameSaver();
  bool _saverEngaged = false;

  final _thinned = <VideoPlayerHdrController, int>{};
  final _lastThinned = <VideoPlayerHdrController, int>{};

  bool get _thinSilent =>
      _frameSaver == 'always' || (_frameSaver == 'auto' && _saverEngaged);

  void _applyFrameSaver() {

    final playing = _cells.where((c) => c.controller != null).length;
    for (var i = 0; i < _cells.length; i++) {
      final c = _cells[i].controller;
      if (c == null) continue;
      final want = !_thinSilent || i == _activeCell
          ? 0
          : playing >= 3
              ? 2
              : 1;
      if (_thinned[c] == want) continue;
      _thinned[c] = want;
      unawaited(_stats.invokeMethod<bool>('setFrameThinning', {
        'playerId': SubtitleTracks.playerIdOf(c),
        'on': want > 0,
        'strong': want == 2,
      }).catchError((Object _) => false));
    }
  }

  MultiviewInfoLook? _info;

  void _toggleStreamInfo() {
    final prefs = context.read<AppPreferences>();
    final on = !prefs.dataOverlayMultiview;
    prefs.setDataOverlayMultiview(on);
    debugPrint('Multiview: stream info ${on ? 'on' : 'off'}'
        '${on && prefs.dataOverlayItems.isEmpty ? ' (no line ticked)' : ''}');
  }

  Widget? _streamInfo(int index, {bool full = false}) {
    final info = _info;
    final cell = _cells[index];
    final c = cell.controller;
    final channel = cell.channel;
    if (info == null ||
        c == null ||
        channel == null ||
        !c.value.isInitialized) {
      return null;
    }
    return MultiviewStreamInfo(
      corner: info.corner,

      bottomInset: full && _barShown ? MultiviewStreamInfo.barLift : 0,
      builder: (fontSize) => AndroidDataPoolOverlay(
          controller: c,
          items: info.items,
          transparency: info.transparency,
          size: info.size,
          fontSize: fontSize,
          onDemand: !channel.isLive),
    );
  }

  String _frameSaverLabel() => switch (_frameSaver) {
        'always' => tr('Always'),
        'off' => tr('Off'),
        _ => _saverEngaged ? tr('Auto (on)') : tr('Auto'),
      };

  void _cycleFrameSaver() {
    final next = switch (_frameSaver) {
      'auto' => 'always',
      'always' => 'off',
      _ => 'auto',
    };
    setState(() => _frameSaver = next);
    unawaited(context.read<StorageService>().setMultiviewFrameSaver(next));
    _applyFrameSaver();
  }

  VideoPlayerHdrController? _matchedFor;

  void _matchDisplay() {
    if (_activeCell >= _cells.length) return;
    final c = _cells[_activeCell].controller;
    if (c == null || c == _matchedFor || !c.value.isInitialized) return;
    _matchedFor = c;
    unawaited(DisplayMatch.start(context.read<StorageService>(), c,
        () => mounted && _cells[_activeCell].controller == c,
        rateOnly: true));
  }

  static String _codecName(Object? mime) => switch (mime) {
        'video/avc' => 'H.264',
        'video/hevc' => 'HEVC',
        'video/mpeg2' => 'MPEG-2',
        'video/av01' => 'AV1',
        'video/x-vnd.on2.vp9' => 'VP9',
        String m => m,
        _ => '?',
      };

  Future<void> _logTiles() async {
    if (NativeMultiviewTiles.enabled) {
      unawaited(NativeMultiviewTiles.logNotes());
    }
    _matchDisplay();
    _applyFrameSaver();
    var playing = 0;
    final starved = <int>[];
    for (var i = 0; i < _cells.length; i++) {
      final c = _cells[i].controller;
      if (c == null || !c.value.isInitialized) continue;
      try {
        final m = await _stats.invokeMapMethod<Object?, Object?>(
            'getStats', {'playerId': SubtitleTracks.playerIdOf(c)});
        if (m == null || !mounted) return;
        int n(String k) => (m[k] as num?)?.toInt() ?? 0;
        final rendered = n('rendered'), dropped = n('dropped');
        final fps = (rendered - (_lastRendered[c] ?? rendered)) / 10;
        final newDrops = dropped - (_lastDropped[c] ?? dropped);
        _lastRendered[c] = rendered;
        _lastDropped[c] = dropped;

        final now = [
          n('queued'),
          n('droppedInput'),
          n('offsetSumUs'),
          n('offsetCount')
        ];
        final before = _lastCounters[c] ?? now;
        _lastCounters[c] = now;
        final offsets = now[3] - before[3];
        final early = offsets > 0 ? (now[2] - before[2]) / offsets / 1000 : 0.0;

        playing++;
        if (newDrops >= 100 && n('bufferedMs') >= 3000) starved.add(i);
        final thinned = n('thinned');
        final newThinned = thinned - (_lastThinned[c] ?? thinned);
        _lastThinned[c] = thinned;
        _tickThinned[i] = newThinned;
        _heights[i] = n('height');
        final srcFps = (m['ptsFps'] as num?)?.toDouble() ??
            (m['frameRate'] as num?)?.toDouble() ??
            -1;
        final ch = _cells[i].channel;
        if (ch != null && ch.isLive && n('height') > 0 && _measured.add(c)) {
          unawaited(context.read<PlaylistManager>().recordMeasured(
              ch,
              ProbeResult(
                  ok: true,
                  at: DateTime.now(),
                  width: n('width'),
                  height: n('height'),
                  fps: srcFps > 0 ? srcFps : null,
                  codec: _codecName(m['mime']))));
        }
        debugPrint('Multiview: screen ${i + 1} ${_cells[i].channel?.name}: '
            'buffer ${(n('bufferedMs') / 1000).toStringAsFixed(1)} s, '
            'freezes ${n('stalls')} (last ${(n('lastStallMs') / 1000).toStringAsFixed(1)} s), '
            '${fps.toStringAsFixed(1)} fps, dropped +$newDrops, '
            '${n('height')}p${srcFps > 0 ? srcFps.round() : ''} ${_codecName(m['mime'])}'
            '${c.value.isBuffering ? ', buffering now' : ''}'
            ', ${_tileControllers[c] == true ? 'native' : 'texture'}'
            ', decoder in ${((now[0] - before[0]) / 10).toStringAsFixed(1)}/s'
            ', dropped before decode +${now[1] - before[1]}'
            ', avg ${early.toStringAsFixed(0)} ms early'
            ', max run ${n('maxConsecutiveDropped')}'
            '${m['thinning'] == true ? ', frame saver +$newThinned' : ''}');
      } on MissingPluginException {
        _statsTimer?.cancel();
        return;
      } on PlatformException {

      }
    }
    _checkOverload(playing, starved);
  }

  Future<void> _assign(int index, Channel channel, {Duration? startAt}) async {

    if (!kAppStoreBinary && MusicPlayer.supported) {
      unawaited(MusicPlayer.instance.pauseForVideo());
    }
    final cell = _cells[index];
    if (cell.error != null) setState(() => cell.error = null);

    if (_nine && !_portrait) channel = _nineCopy(channel);

    final picked = await ConnectionCheck.instance.pick(channel,
        replacingPlaylist:
            cell.controller != null ? cell.channel?.playlistId : null);
    if (!mounted) return;
    if (picked != null) channel = picked;

    final throughTunnel = await PlaylistWireGuard.instance.prepareToPlay(
        channel.playlistId, Uri.tryParse(channel.url),
        wanted: () => mounted,
        ask: (tunnel, reason) =>
            showWireGuardDownDialog(context, tunnel, reason));
    if (!mounted || !throughTunnel) return;
    if (cell.controller != null) {
      final old = cell.controller;
      setState(() => cell.controller = null);
      await old!.dispose();
    }

    final newController = streamController(
      channel.url,

      httpHeaders: PlaylistDns.instance.streamHeaders(channel),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      allowEncodedAudio: false,
      viewType: VideoViewType.textureView,
    );

    final started = Stopwatch()..start();
    try {

      final tile = NativeMultiviewTiles.enabled;
      if (tile) {

        await NativeMultiviewTiles.nextIsTile(
            overlay: _pip && !_portrait && index != 0);
        _tileControllers[newController] = true;
      }
      await newController.initialize();
      if (!mounted) {
        unawaited(newController.dispose());
        return;
      }
      debugPrint('Multiview: screen ${index + 1} ready in '
          '${started.elapsedMilliseconds} ms');

      unawaited(VodBuffering.configureTile(newController, channel));

      unawaited(Future<void>.delayed(const Duration(seconds: 6), () {
        if (cell.controller != newController || !channel.isLive) return;
        final size = newController.value.size;
        Real4kChannels.record(
            channel.id, size.width.round(), size.height.round());
      }));
      if (startAt != null && startAt > Duration.zero) {
        await newController.seekTo(startAt);
      }
      await newController.setVolume(index == _activeCell ? 1.0 : 0.0);
      await newController.play();
      setState(() {
        cell.channel = channel;
        cell.controller = newController;
      });
      _reportTiles();
      _watchTileError(index, newController);
      if (_fullscreen == index) unawaited(_armShift(index));
      if (index == _activeCell) _matchDisplay();
      _applyFrameSaver();
      if (mounted &&
          !_tipShown &&
          _cells.where((c) => c.controller != null).length >= 3) {
        _tipShown = true;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 5),
          content:
              Text(tr('For 3 or 4 screens, 720p channels play smoothest.')),
        ));
      }
    } catch (e) {
      unawaited(newController.dispose());

      if ((await learnHlsHost(channel.url, e) ||
              unlearnHlsUrl(channel.url, e)) &&
          mounted) {
        return _assign(index, channel);
      }
      if (mounted) {

        final raw = '$e';
        debugPrint('Multiview: screen ${index + 1} ${channel.name} failed '
            '(${isDecoderShortageError(raw) ? 'no decoder left' : 'error'}, '
            '${_cells.where((c) => c.controller != null).length} playing): '
            '${raw.length > 300 ? raw.substring(0, 300) : raw}');
        setState(() {
          cell.channel = channel;
          cell.controller = null;
          cell.error = multiviewTileErrorText(raw);
        });
        _reportTiles();
      }
    }
  }

  void _watchTileError(int index, VideoPlayerHdrController c) {
    void listener() {
      final cell = _cells[index];
      if (!mounted || cell.controller != c) {
        c.removeListener(listener);
        return;
      }
      if (!c.value.hasError) return;
      c.removeListener(listener);
      final raw = c.value.errorDescription ?? '';
      debugPrint('Multiview: screen ${index + 1} ${cell.channel?.name} '
          'stopped (${isDecoderShortageError(raw) ? 'no decoder left' : 'error'}): '
          '${raw.length > 300 ? raw.substring(0, 300) : raw}');
      setState(() {
        cell.controller = null;
        cell.error = multiviewTileErrorText(raw);
      });
      unawaited(c.dispose());
      _reportTiles();
      _applyFrameSaver();
    }

    c.addListener(listener);
  }

  Channel _nineCopy(Channel channel) {
    if (!channel.isLive || _lighterTried.contains(channel.id)) return channel;
    final pm = context.read<PlaylistManager>();
    final own = pm.measuredOf(channel)?.height;
    if (own != null && own <= 720) return channel;
    final known = [
      for (final (c, p) in pm.measuredCopiesOf(channel))
        if (p != null &&
            p.ok &&
            p.height != null &&
            p.height! >= 340 &&
            p.height! <= 720)
          (c, p.height!)
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final pick = known.firstOrNull?.$1;
    if (pick == null) return channel;
    debugPrint('Multiview: 9 screens, ${channel.name} -> lighter copy '
        '${pick.name} (${known.first.$2}p)');
    _lighterTried
      ..add(channel.id)
      ..add(pick.id);
    _lighter.add(pick.id);
    return pick;
  }

  Future<List<LivePanelGame>> _panelLiveGames() async {
    final games = await MultiviewSports.liveGames(
      storage: context.read<StorageService>(),
      playlist: context.read<PlaylistManager>(),
      epg: context.read<EpgService>(),
    );
    return [
      for (final g in games)
        (
          id: g.game.id,
          title: g.game.title,
          note: trSports(g.game.statusText),
          channels: [for (final m in g.matches) m.channel],
        ),
    ];
  }

  Future<void> _reload(int index) async {
    final channel = _cells[index].channel;
    if (channel != null) await _assign(index, channel);
  }

  Future<void> _setActive(int index) async {
    if (_cells[index].channel == null) return;
    final previousActive = _activeCell;
    if (previousActive == index) return;
    _activeCell = index;
    await Future.wait([
      if (_cells[previousActive].controller != null)
        _cells[previousActive].controller!.setVolume(0.0),
      if (_cells[index].controller != null)
        _cells[index].controller!.setVolume(1.0),
    ]);
    if (mounted) {
      _matchDisplay();
      _applyFrameSaver();
    }
  }

  bool _openingPicker = false;

  Future<void> _openPicker(int index) async {
    if (_openingPicker) return;
    _openingPicker = true;
    try {
      await _assignPicked(index, await _pickFromGuide(index));
    } finally {
      _openingPicker = false;
    }
  }

  Future<void> _assignPicked(int index, Channel? chosen) async {
    if (chosen == null || !mounted) return;
    await _assign(index, chosen);

    if (mounted && _cells[index].focusNode.hasFocus) {
      await _setActive(index);
    }
  }

  Future<void> _openSources(int index) async {
    final playing = _cells[index].channel;
    if (playing == null || !playing.isLive || _openingPicker) return;
    _openingPicker = true;
    try {
      final manager = context.read<PlaylistManager>();
      final (:rows, canAdd: _) = await liveSourceRows(manager, playing);
      if (!mounted || rows.isEmpty || _cells[index].channel != playing) {
        return;
      }
      final picked = await showLiveSourceDrawer(context,
          entries: [for (final r in rows) r.$2]);
      if (!mounted ||
          picked == null ||
          picked < 0 ||
          _cells[index].channel != playing) {
        return;
      }
      final source = rows[picked].$1;
      if (source.url == playing.url) return;
      _lighterTried.add(playing.id);
      debugPrint('Multiview: screen ${index + 1} source -> ${source.name}');
      final note = await playPickedLiveSource(
          playing,
          source,
          (s) => _assign(
              index, playing.copyWith(url: s.url, httpHeaders: s.httpHeaders)),
          playChannel: (c) => _assign(index, c),

          reconnect: (after, _, __) async {
            await Future<void>.delayed(after);
            if (mounted && _cells[index].channel?.id == playing.id) {
              await _reload(index);
            }
          });
      if (note != null && mounted) TopNotice.show(note);
    } finally {
      _openingPicker = false;
      if (mounted) _cells[index].focusNode.requestFocus();
    }
  }

  int? _panelFor;
  Completer<Channel?>? _panelPick;
  final _panelKey = GlobalKey<SportsModeLivePanelState>();

  Future<Channel?> _pickFromGuide(int index) {
    _panelPick?.complete(null);
    final done = Completer<Channel?>();
    _panelPick = done;
    setState(() => _panelFor = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final panel = _panelKey.currentState;
      if (!mounted || panel == null) return;
      panel.focusGroups();
      panel.openGuide();
    });
    return done.future;
  }

  void _closePanel([Channel? picked]) {
    final index = _panelFor;
    final done = _panelPick;
    _panelPick = null;
    setState(() => _panelFor = null);
    if (done != null && !done.isCompleted) done.complete(picked);
    if (index != null) _cells[index].focusNode.requestFocus();
  }

  Future<void> _searchAndAdd(int index) async {
    if (_openingPicker) return;
    _openingPicker = true;
    try {
      final playlist = context.read<PlaylistManager>();
      final channels = playlist.visibleChannels(category: 'tv');

      final favorites = playlist.orderedFavoriteLiveChannels(
          mixPlaylists: context.read<AppPreferences>().mixFavoritePlaylists);

      final chosen = await Navigator.of(context).push<Channel>(
        PageRouteBuilder(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (_, __, ___) => _ChannelPickerScreen(
                channels: channels,
                favorites: favorites,
                groupOrder: [for (final g in playlist.tvGroups) g.title])),
      );
      await _assignPicked(index, chosen);
    } finally {
      _openingPicker = false;
    }
  }

  Future<void> _showCellActions(int index) async {
    final cell = _cells[index];
    if (cell.channel == null || _menuOpen) return;

    _menuOpen = true;
    try {
      await _cellMenu(index);
    } finally {
      _menuOpen = false;
    }
  }

  bool _menuOpen = false;

  Future<void> _cellMenu(int index) async {
    final cell = _cells[index];
    final rect = rollDownAnchorOf(cell.focusNode.context);
    const width = 280.0;
    final anchor = rect == null
        ? null
        : Rect.fromLTWH(math.max(rect.left + 8, rect.right - width - 8),
            rect.top, width, 0);
    final playing = cell.controller?.value.isPlaying ?? false;
    final full = _fullscreen == index;
    final recordings = _recordings().isNotEmpty;
    final action = await showRollDownMenu<String>(
      context,
      anchor: anchor,
      centered: false,
      width: width,
      title: cell.channel!.name,
      items: [
        if ((_pip && !_portrait
                ? _cells.any((c) => c.channel == null)
                : _slots < _maxSlots) &&
            !full)
          RollDownMenuItem(
              value: 'add',
              icon: Icons.add_box_outlined,
              label: tr('Add screen')),
        RollDownMenuItem(
            value: 'search', icon: Icons.search, label: tr('Search and add')),
        if (recordings && !full)
          RollDownMenuItem(
              value: 'recording',
              icon: Icons.video_library_outlined,
              label: _slots < _maxSlots
                  ? tr('Add a recording')
                  : tr('Play a recording here')),
        RollDownMenuItem(
            value: 'change',
            icon: Icons.swap_horiz,
            label: tr('Change channel')),
        if (cell.channel!.isLive)
          RollDownMenuItem(
              value: 'sources',
              icon: Icons.layers_outlined,
              label: tr('Stream sources')),
        RollDownMenuItem(
            value: 'pause',
            icon: playing ? Icons.pause : Icons.play_arrow,
            label: playing ? tr('Pause') : tr('Play')),
        if (!cell.channel!.isLive) ...[
          RollDownMenuItem(
              value: 'back', icon: Icons.replay_30, label: tr('Back 30 s')),
          RollDownMenuItem(
              value: 'ahead',
              icon: Icons.forward_30,
              label: tr('Forward 30 s')),
        ],
        if (_bigLayout && index != 0 && !full)
          RollDownMenuItem(
              value: 'main',
              icon: Icons.open_in_full,
              label: tr('Move to the big screen')),
        if (_canSwap && !_swapMode && !full)
          RollDownMenuItem(
              value: 'swapMode', icon: Icons.swap_vert, label: tr('Swap mode')),
        if (_slots >= 2 && !_portrait && !full && !_main && !_pip && !_nine)
          RollDownMenuItem(
              value: 'enlarge',
              icon: _enlarged == index ? Icons.grid_view : Icons.open_in_full,
              label: _enlarged == index
                  ? tr('Equal screens')
                  : tr('Enlarge screen')),
        RollDownMenuItem(
            value: 'full',
            icon: full ? Icons.fullscreen_exit : Icons.fullscreen,
            label: full ? tr('Exit full screen') : tr('Full screen')),
        multiviewInfoMenuItem(_info != null),
        RollDownMenuItem(
            value: 'reload', icon: Icons.refresh, label: tr('Reload')),
        RollDownMenuItem(
            value: 'remove', icon: Icons.close, label: tr('Remove screen')),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'info':
        _toggleStreamInfo();
      case 'add':
        await (_pip && !_portrait ? _addPipScreen() : _addScreen());
      case 'search':
        await _searchAndAdd(index);
      case 'change':
        await _openPicker(index);
      case 'sources':
        await _openSources(index);
      case 'recording':
        await _addRecording(index);
      case 'pause':
        await _togglePause(index);
      case 'back':
        await _seekBy(index, const Duration(seconds: -30));
      case 'ahead':
        await _seekBy(index, const Duration(seconds: 30));
      case 'enlarge':
        _toggleEnlarge(index);
      case 'main':
        _moveToMain(index);
      case 'swapMode':
        _enterSwapMode();
      case 'full':
        full ? _exitFullscreen() : await _enterFullscreen(index);
      case 'reload':
        await _reload(index);
      case 'remove':
        _removeScreen(index);
    }
  }

  @override
  void initState() {
    super.initState();

    unawaited(WakelockPlus.enable());
    GlassBlur.videoScreenOpened();
    _statsTimer =
        Timer.periodic(const Duration(seconds: 10), (_) => _logTiles());
    _headerScope.addListener(_onHeaderFocus);
    _hideHeaderSoon(const Duration(seconds: 4));

    final handover = widget.handover;
    if (handover != null) {
      _handedOver = handover.controller;
      if (PlaybackService.drawsNativeSurface(handover.controller)) {
        _tileControllers[handover.controller] = true;
      }
      _cells[0]
        ..channel = handover.channel
        ..controller = handover.controller;

      if (_tileControllers[handover.controller] == true) {
        _fullscreen = 0;
        _othersHidden = true;
      }
    }
    final initial = [
      if (widget.initialChannel case final c?) c,
      ...widget.initialChannels,
    ].take(_cellCount).toList();
    final storage = context.read<StorageService>();
    if (initial.isEmpty && storage.getMultiviewMain()) {
      _main = true;
      _slots = _cellCount;
    } else if (initial.isEmpty && storage.getMultiviewPip()) {
      _pip = true;
      _slots = _cellCount;
    } else if (initial.isEmpty && storage.getMultiviewNine()) {
      _nine = true;
    }
    if (initial.length > 1) _slots = initial.length;

    if (initial.isNotEmpty) {
      unawaited(() async {
        for (final (i, channel) in initial.indexed) {
          if (!mounted) return;
          await _assign(i, channel,
              startAt: i == 0 ? widget.initialPosition : null);
        }
      }());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _cells[0].focusNode.requestFocus();
      if (handover != null && _fullscreen == 0) _exitFullscreen();
      await _showTips();
      if (mounted) _cells[0].focusNode.requestFocus();

      if (mounted &&
          initial.isEmpty &&
          handover == null &&
          MultiviewPresets.read(context.read<StorageService>()).isNotEmpty) {
        await _openPresets();
      }
    });
  }

  VideoPlayerHdrController? _handedOver;

  VideoPlayerHdrController? _kept;

  bool _leaving = false;

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    final index = _activeCell;
    final cell = _cells[index];
    final channel = cell.channel;
    final c = cell.controller;
    final keep = channel != null && c != null && c == _handedOver;
    if (keep && _tileControllers[c] == true) {
      if (_fullscreen != index) {
        await _enterFullscreen(index);
        await Future<void>.delayed(_anim);
        if (!mounted) return;
      }
      await context.read<PlaybackService>().adoptLive(channel, c);
      if (!mounted) return;
    }
    MultiviewReturn? back;
    if (channel != null) {
      if (keep) _kept = c;
      back = MultiviewReturn(channel, keep ? c : null);
    }
    for (final other in _cells) {
      final oc = other.controller;
      if (oc == null || oc == _kept) continue;
      other.controller = null;
      unawaited(oc.dispose());
    }
    if (mounted) Navigator.of(context).pop(back);
  }

  void _reportTiles() {
    if (!RecordingService.supported) return;
    RecordingService.instance.multiviewChanged([
      for (final c in _cells)
        if (c.controller != null && c.channel?.playlistId.isNotEmpty == true)
          c.channel!.playlistId,
    ]);
  }

  @override
  void dispose() {
    _active.dispose();
    _barTimer?.cancel();
    _shiftTimer?.cancel();
    _barFirst.dispose();
    _barScope.dispose();
    GlassBlur.videoScreenClosed();
    if (RecordingService.supported) {
      RecordingService.instance.multiviewChanged(const []);
    }
    _statsTimer?.cancel();
    _headerTimer?.cancel();
    _headerScope.removeListener(_onHeaderFocus);
    _headerScope.dispose();
    _headerFirst.dispose();
    for (final cell in _cells) {
      if (cell.controller != _kept) cell.controller?.dispose();
      cell.focusNode.dispose();
    }
    final kept = _kept;
    if (kept != null && _tileControllers[kept] == true) {

      final id = SubtitleTracks.playerIdOf(kept);
      unawaited(Future<void>.delayed(const Duration(milliseconds: 800),
          () => NativeMultiviewTiles.release(id)));
      _tileControllers[kept] = false;
    }

    if (kept == null) unawaited(WakelockPlus.disable());

    if (kept == null && _matchedFor != null) unawaited(DisplayMatch.reset());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(

      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_barShown) {
          _hideBar();
          return;
        }
        if (_swapMode) {
          _exitSwapMode();
          return;
        }
        if (_panelFor != null) {
          if (!(_panelKey.currentState?.back() ?? false)) _closePanel();
          return;
        }
        if (_fullscreen != null) {
          _exitFullscreen();
          return;
        }
        unawaited(_leave());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    _info = watchMultiviewInfo(context);
    final size = MediaQuery.sizeOf(context);
    final portrait = size.height > size.width;
    if (portrait != _portrait) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _setPortrait(portrait));
    }

    final inset = MediaQuery.paddingOf(context);
    final buttonStyle =
        _headerButtonStyle(Theme.of(context).colorScheme.primary);
    final header = Container(
      padding: EdgeInsets.fromLTRB(
          4 + inset.left, 4 + inset.top, 12 + inset.right, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0.92),
            Colors.black.withValues(alpha: 0.75),
            Colors.transparent,
          ],
          stops: const [0.0, 0.7, 1.0],
        ),
      ),
      child: Focus(

        canRequestFocus: false,
        skipTraversal: true,

        onKeyEvent: (_, e) {
          if (e is KeyDownEvent &&
              e.logicalKey == LogicalKeyboardKey.arrowDown) {
            _cells[0].focusNode.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Row(
          children: [
            IconButton(
              tooltip: tr('Back'),
              style: buttonStyle,
              focusNode: _headerFirst,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => unawaited(_leave()),
            ),
            Text(tr('Multiview'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
                child: MultiviewHeaderStrip(
              buttons: [
                if (!_portrait && _fullscreen == null)
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: _nextLayout,
                    icon: Icon(
                        _nine
                            ? Icons.apps
                            : _pip
                                ? Icons.picture_in_picture_alt
                                : _main
                                    ? Icons.view_quilt
                                    : Icons.grid_view,
                        color: Colors.white,
                        size: 18),
                    label: Text(
                        _nine
                            ? tr('9 screens')
                            : _pip
                                ? tr('Picture-in-picture')
                                : _main
                                    ? tr('1 + 3 screens')
                                    : tr('Equal screens'),
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_bigLayout && _canSwap && _fullscreen == null)
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: _enterSwapMode,
                    icon: const Icon(Icons.swap_vert,
                        color: Colors.white, size: 18),
                    label: Text(tr('Swap mode'),
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_pip &&
                    !_portrait &&
                    _fullscreen == null &&
                    _cells.any((c) => c.channel == null))
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: () => unawaited(_addPipScreen()),
                    icon: const Icon(Icons.add_box_outlined,
                        color: Colors.white, size: 18),
                    label: Text(tr('Add screen'),
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_slots < _maxSlots &&
                    _fullscreen == null &&
                    !_main &&
                    !_pip)
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: _addScreen,
                    icon: const Icon(Icons.add_box_outlined,
                        color: Colors.white, size: 18),
                    label: Text(tr('Add screen'),
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_fullscreen == null)
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: () => unawaited(_openPresets()),
                    icon: const Icon(Icons.bookmarks_outlined,
                        color: Colors.white, size: 18),
                    label: Text(tr('Presets'),
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_fullscreen == null)
                  TextButton.icon(
                    style: buttonStyle,
                    onPressed: _cycleFrameSaver,
                    icon:
                        const Icon(Icons.speed, color: Colors.white, size: 18),
                    label: Text('${tr('Frame saver')}: ${_frameSaverLabel()}',
                        style: const TextStyle(color: Colors.white)),
                  ),
                if (_fullscreen == null && !_portrait)
                  multiviewInfoButton(
                      on: _info != null,
                      onPressed: _toggleStreamInfo,
                      style: buttonStyle),
              ],
              trailing: MultiviewHeaderStrip.hint(tr(
                  '= audio follows the selected screen · OK for options · hold OK to enlarge')),
            )),
          ],
        ),
      ),
    );
    final isTv = context.read<AppPreferences>().isTelevision;
    return Stack(
      children: [

        Positioned.fill(
          child: Focus(

            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onGridKey,
            child: LayoutBuilder(builder: (context, box) {
              final area = box.biggest;
              _rects = multiviewSlotRects(area, math.min(_slots, _maxSlots),
                  enlarged: _enlarged,
                  fullscreen: _fullscreen,
                  portrait: _portrait,
                  main: _main && !_portrait,
                  pip: _pip && !_portrait ? _pipShown : null,
                  nine: _nine && !_portrait);
              if (_othersHidden && _fullscreen == null) {

                final keep = _shrinking;
                for (var i = 0; i < _cellCount; i++) {
                  if (i != keep) _rects[i] = null;
                }
              }

              final order = [
                for (var i = 0; i < _cellCount; i++)
                  if (i != (_fullscreen ?? _enlarged)) i,
                if ((_fullscreen ?? _enlarged) != null)
                  _fullscreen ?? _enlarged!,
              ];
              return Stack(
                children: [
                  for (final i in order)
                    if (_rects[i] != null)
                      AnimatedPositioned.fromRect(
                        key: ValueKey(i),
                        rect: _rects[i]!,
                        duration: _anim,
                        curve: Curves.easeInOutCubic,
                        child: _buildCell(i, full: i == _fullscreen),
                      ),
                ],
              );
            }),
          ),
        ),

        if (_fullscreen case final full?)
          if (_cells[full].controller case final c?)
            Positioned.fill(
                child: IgnorePointer(child: SubtitleOverlay(controller: c))),
        if (_fullscreen case final full? when _barShown)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildFullscreenBar(full),
          ),
        if (_swapMode && _rects[0] != null)
          Positioned(
            left: _rects[0]!.left,
            width: _rects[0]!.width,
            top: math.min(_rects[0]!.bottom + 8, size.height - 48),
            child: const Center(child: MultiviewSwapModePill()),
          ),
        if (_panelFor != null)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: FocusScope(
              child: SportsModeLivePanel(
                key: _panelKey,
                current: _cells[_panelFor!].channel,
                onPlay: (channel, _) async => _closePanel(channel),
                onRight: () => _panelKey.currentState?.focusGroups(),
                liveGames: _panelLiveGames,
                showConnections: true,
              ),
            ),
          ),

        if (!isTv && !_headerShown)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: _revealHeader,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    borderRadius:
                        BorderRadius.vertical(bottom: Radius.circular(12)),
                  ),
                  child: const Icon(Icons.expand_more,
                      color: Colors.white70, size: 20),
                ),
              ),
            ),
          ),

        if (isTv && !_headerShown && _fullscreen == null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    borderRadius:
                        BorderRadius.vertical(bottom: Radius.circular(12)),
                  ),
                  child: const Icon(Icons.keyboard_arrow_up,
                      color: Colors.white70, size: 20),
                ),
              ),
            ),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !_headerShown,
            child: AnimatedSlide(
              offset: _headerShown ? Offset.zero : const Offset(0, -1),
              duration: const Duration(milliseconds: 220),
              child: ExcludeFocus(
                excluding: !_headerShown,
                child: FocusScope(node: _headerScope, child: header),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCell(int index, {bool full = false}) {
    final cell = _cells[index];

    void onTap() {
      if (_swapMode) {

        if (index == 0) {
          _exitSwapMode();
        } else if (cell.channel != null && cell.controller != null) {
          _moveToMain(index);
          _setSwapAudio();
          setState(() => _swapCount++);
        }
        return;
      }
      if (cell.channel == null) {
        _openPicker(index);
        return;
      }
      _setActive(index);
      _showCellActions(index);
    }

    void onHold() {
      if (cell.channel == null || _swapMode) return;
      if (_bigLayout) {

        index == 0
            ? (full ? _exitFullscreen() : _enterFullscreen(index))
            : _moveToMain(index);
        return;
      }
      _slots < 2 || _portrait || _nine
          ? (full ? _exitFullscreen() : _enterFullscreen(index))
          : _toggleEnlarge(index);
    }

    return HoldToActivate(
      onTap: onTap,
      onHold: cell.channel == null ? null : onHold,
      child: ValueListenableBuilder<int>(
        valueListenable: _active,
        builder: (context, activeCell, _) => MultiviewCellTile(
          focusNode: cell.focusNode,
          channel: cell.channel,
          video: cell.error != null
              ? MultiviewTileError(cell.error!)
              : cell.controller != null && cell.controller!.value.isInitialized
                  ? multiviewVideo(cell.controller!,
                      overlay: _pip && !_portrait && index != 0 && !full)
                  : null,
          aspectRatio: cell.controller?.value.aspectRatio,
          active: index == activeCell && cell.channel != null,
          onTap: onTap,
          onLongPress: cell.channel == null ? null : onHold,

          onFocused: () => _setActive(index),
          widthBoost: 1,
          fill: true,
          bare: full,
          alignment: Alignment.center,
          badge: _swapMode && index == 0
              ? MultiviewSwapModeBadge(swaps: _swapCount)
              : _lighter.contains(cell.channel?.id)
                  ? const _LighterBadge()
                  : null,
          info: _streamInfo(index, full: full),
        ),
      ),
    );
  }
}

class _ResolutionTag extends StatelessWidget {
  const _ResolutionTag(this.measured);

  final ProbeResult? measured;

  @override
  Widget build(BuildContext context) {
    final h = measured?.height;
    if (h == null) return const SizedBox.shrink();
    final w = measured?.width ?? 0;
    final label = h >= 1500 || w >= 3000
        ? '4K'
        : h > 720
            ? '1080p'
            : h >= 600
                ? '720p'
                : 'SD';
    final light = h <= 720;
    final color =
        light ? Theme.of(context).colorScheme.primary : Colors.white60;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _LighterBadge extends StatelessWidget {
  const _LighterBadge();

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topRight,
        child: Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Text('720p',
              style: TextStyle(
                  color: Colors.amber,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ),
      );
}

List<int> swapRotation(List<int> slots, int step) {
  final n = slots.length;
  return [for (var k = 0; k < n; k++) slots[((k + step) % n + n) % n]];
}

class MultiviewSwapModeBadge extends StatefulWidget {
  const MultiviewSwapModeBadge({super.key, required this.swaps});

  final int swaps;

  @override
  State<MultiviewSwapModeBadge> createState() => _SwapModeBadgeState();
}

class _SwapModeBadgeState extends State<MultiviewSwapModeBadge>
    with SingleTickerProviderStateMixin {
  late final _flash = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 450));

  @override
  void didUpdateWidget(MultiviewSwapModeBadge old) {
    super.didUpdateWidget(old);
    if (widget.swaps != old.swaps) _flash.forward(from: 0);
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _flash,
            builder: (_, __) => _flash.isAnimating
                ? ColoredBox(
                    color: Colors.amber
                        .withValues(alpha: 0.35 * (1 - _flash.value)))
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class MultiviewSwapModePill extends StatefulWidget {
  const MultiviewSwapModePill({super.key});

  @override
  State<MultiviewSwapModePill> createState() => _SwapModePillState();
}

class _SwapModePillState extends State<MultiviewSwapModePill>
    with SingleTickerProviderStateMixin {

  late final _blink = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1300), value: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (FocusLook.of(context)) {
      _blink
        ..stop()
        ..value = 1;
    } else if (!_blink.isAnimating) {
      _blink.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(_blink),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            border: Border.all(color: Colors.amber, width: 2),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.swap_vert, color: Colors.amber, size: 20),
              const SizedBox(width: 6),
              Text(tr('SWAP'),
                  style: const TextStyle(
                      color: Colors.amber,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2)),
              const SizedBox(width: 10),
              Text(tr('Arrows swap · OK or Back to finish'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

class MultiviewCellTile extends StatefulWidget {
  const MultiviewCellTile({
    super.key,
    required this.focusNode,
    required this.channel,
    required this.video,
    this.aspectRatio,
    required this.active,
    required this.onTap,
    required this.onLongPress,
    required this.widthBoost,
    this.alignment = Alignment.center,
    this.fill = false,
    this.bare = false,
    this.onFocused,
    this.badge,
    this.info,
  });

  final Widget? badge;

  final Widget? info;

  final bool bare;

  final VoidCallback? onFocused;

  final bool fill;

  final Alignment alignment;
  final FocusNode focusNode;
  final Channel? channel;

  final Widget? video;

  final double? aspectRatio;
  final bool active;

  final double widthBoost;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<MultiviewCellTile> createState() => _MultiviewCellTileState();
}

class _MultiviewCellTileState extends State<MultiviewCellTile> {
  bool _focused = false;

  Widget _withBadge(Widget tile) => Stack(fit: StackFit.expand, children: [
        tile,
        if (widget.info case final info?) info,
        if (widget.badge case final badge?) badge,
      ]);

  @override
  Widget build(BuildContext context) {

    final shape = widget.aspectRatio;
    final ratio =
        (shape != null && shape != 0 ? shape : 16 / 9) * widget.widthBoost;
    final accent = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: widget.alignment,
      child: _MaybeAspect(
        ratio: widget.fill ? null : ratio,

        child: InkLayer(
          child: InkWell(
            focusNode: widget.focusNode,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (f) widget.onFocused?.call();
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.bare ? 0 : 8),
              ),

              foregroundDecoration: widget.bare
                  ? null
                  : BoxDecoration(
                      border: Border.all(
                        color: _focused
                            ? accent
                            : (widget.active ? Colors.amber : Colors.white24),
                        width: _focused ? 3 : (widget.active ? 2 : 1),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
              clipBehavior: Clip.antiAlias,

              child: _withBadge(AutoHideOverlay(
                flashKey: (widget.channel?.id, widget.active, _focused),
                hidden: widget.active ? const MultiviewAudioBadge() : null,
                video: widget.video ??
                    ColoredBox(
                      color: const Color(0xFF1A1A1A),
                      child: Center(
                        child: Icon(
                            widget.channel == null
                                ? Icons.add_circle_outline
                                : Icons.hourglass_empty,
                            color: Colors.white38,
                            size: 36),
                      ),
                    ),
                overlay: widget.channel == null
                    ? const SizedBox.shrink()
                    : Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),

                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.6, 1.0],
                              colors: [
                                Colors.black.withValues(alpha: 0.92),
                                Colors.black.withValues(alpha: 0.92),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Row(
                            children: [
                              if (widget.active) ...[
                                Icon(Icons.volume_up,
                                    color: Colors.amber,
                                    size: 15,
                                    shadows: GlassBlur.shadows([
                                      const Shadow(
                                          color: Colors.black, blurRadius: 4)
                                    ])),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Text(
                                  widget.channel!.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      shadows: GlassBlur.shadows([
                                        const Shadow(
                                            color: Colors.black, blurRadius: 4)
                                      ])),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              )),
            ),
          ),
        ),
      ),
    );
  }
}

class _MaybeAspect extends StatelessWidget {
  const _MaybeAspect({required this.ratio, required this.child});

  final double? ratio;
  final Widget child;

  @override
  Widget build(BuildContext context) => ratio == null
      ? SizedBox.expand(child: child)
      : AspectRatio(aspectRatio: ratio!, child: child);
}

class _ChannelPickerScreen extends StatefulWidget {
  const _ChannelPickerScreen(
      {required this.channels,
      required this.favorites,
      this.groupOrder = const []});

  final List<Channel> channels;

  final List<Channel> favorites;

  final List<String> groupOrder;

  @override
  State<_ChannelPickerScreen> createState() => _ChannelPickerScreenState();
}

class _ChannelPickerScreenState extends State<_ChannelPickerScreen> {

  late final Map<String, String>? _playlistNames = () {
    final shown = context.read<PlaylistManager>().shownProfiles;
    return shown.length > 1 ? {for (final p in shown) p.id: p.name} : null;
  }();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _firstResultFocus = FocusNode();
  final _resultsScroll = ScrollController();

  final _groupScope = FocusScopeNode(debugLabel: 'picker-groups');
  final _contentScope = FocusScopeNode(debugLabel: 'picker-content');

  late final List<String> _groupEntries;
  late final List<FocusNode> _groupFocusNodes;
  int _selectedGroupIndex = 0;

  static const _liveEntry = '\u0001live';
  static const _sportsEntry = '\u0001sports';

  List<LiveGameChannel>? _live;
  bool _liveLoading = false;

  Future<void> _loadLive() async {
    if (_live != null || _liveLoading) return;
    setState(() => _liveLoading = true);
    List<LiveGameChannel> live;
    try {
      live = await MultiviewSports.liveGames(
        storage: context.read<StorageService>(),
        playlist: context.read<PlaylistManager>(),
        epg: context.read<EpgService>(),
      );
    } catch (_) {
      live = const [];
    }
    if (!mounted) return;
    setState(() {
      _live = live;
      _liveLoading = false;
    });
  }

  List<LiveGameChannel> get _liveRows =>
      MultiviewSports.search(_live ?? const [], _query);

  static String _entryTitle(String entry) => switch (entry) {
        'All' || 'Favorites' => tr(entry),
        _liveEntry => tr('Live now'),
        _sportsEntry => tr('Sports'),
        _ => entry,
      };

  static IconData _entryIcon(String entry) => switch (entry) {
        'All' => Icons.apps,
        'Favorites' => Icons.star,
        _liveEntry => Icons.sports_score,
        _sportsEntry => Icons.sports,
        _ => Icons.live_tv,
      };

  String _query = '';

  bool _narrowShowChannels = false;

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    final groups = <String>[];
    for (final c in widget.channels) {
      if (c.group.isNotEmpty && seen.add(c.group)) groups.add(c.group);
    }
    final rank = <String, int>{};
    for (final t in widget.groupOrder) {
      rank.putIfAbsent(t, () => rank.length);
    }
    final firstSeen = {for (var i = 0; i < groups.length; i++) groups[i]: i};
    groups.sort((a, b) {
      final ra = rank[a], rb = rank[b];
      if (ra != null && rb != null) return ra.compareTo(rb);
      if (ra != null) return -1;
      if (rb != null) return 1;
      return firstSeen[a]!.compareTo(firstSeen[b]!);
    });
    final hasFavorites = widget.favorites.isNotEmpty;
    final hasSports = widget.channels.any(MultiviewSports.isSports);
    _groupEntries = [
      'All',
      if (hasFavorites) 'Favorites',
      _liveEntry,
      if (hasSports) _sportsEntry,
      ...groups,
    ];
    _groupFocusNodes = List.generate(_groupEntries.length, (_) => FocusNode());
    HardwareKeyboard.instance.addHandler(_handleSearchFieldEscapeKey);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _groupFocusNodes.first.requestFocus());
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleSearchFieldEscapeKey);
    _searchController.dispose();
    _searchFocus.dispose();
    _firstResultFocus.dispose();
    _resultsScroll.dispose();
    _groupScope.dispose();
    _contentScope.dispose();
    for (final node in _groupFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  bool _handleSearchFieldEscapeKey(KeyEvent event) {
    if (TvTextFieldGate.isEditing(_searchFocus)) return false;
    if (event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) return false;
    if (FocusManager.instance.primaryFocus != _searchFocus) return false;
    _firstResultFocus.requestFocus();
    return true;
  }

  (int, String, Object?)? _filteredFor;
  List<Channel> _filtered = const [];

  List<Channel> get _filteredChannels {
    final key = (_selectedGroupIndex, _query, _live);
    if (key == _filteredFor) return _filtered;
    _filteredFor = key;
    return _filtered = _filter();
  }

  List<Channel> _filter() {
    Iterable<Channel> base = widget.channels;
    final entry = _groupEntries[_selectedGroupIndex];
    if (entry == 'Favorites') {
      base = widget.favorites;
    } else if (entry == _liveEntry) {

      return [for (final l in _liveRows) l.channel];
    } else if (entry == _sportsEntry) {
      base = base.where(MultiviewSports.isSports);
    } else if (entry != 'All') {
      base = base.where((c) => c.group == entry);
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      base = base.where((c) => c.name.toLowerCase().contains(q));
    }
    return base.toList();
  }

  static String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filtered = _filteredChannels;

    final epg = context.watch<EpgService>();

    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 600 && size.height > size.width;
    final showChannels = narrow && _narrowShowChannels;
    final entry = _groupEntries[_selectedGroupIndex];
    return PopScope(
      canPop: !showChannels,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _narrowShowChannels = false);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: Text(showChannels ? _entryTitle(entry) : tr('Pick a channel')),
        ),
        body: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const TvNavigationActivator(LogicalKeyboardKey.arrowLeft): () {

              if (!_groupScope.hasFocus) {
                _groupFocusNodes[_selectedGroupIndex].requestFocus();
              }
            },
            const TvNavigationActivator(LogicalKeyboardKey.arrowRight): () {

              if (_contentScope.hasFocus) return;
              if (_filteredChannels.isNotEmpty &&
                  _firstResultFocus.context != null) {
                _firstResultFocus.requestFocus();
              } else {
                _searchFocus.requestFocus();
              }
            },
          },
          child: _panes(
            narrow: narrow,
            showChannels: showChannels,
            groups: FocusScope(
              node: _groupScope,
              child: ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: _groupEntries.length,
                itemBuilder: (context, i) {
                  final entry = _groupEntries[i];
                  final selected = i == _selectedGroupIndex;
                  return TvMenuTile(
                    focusNode: _groupFocusNodes[i],
                    icon: _entryIcon(entry),
                    title: _entryTitle(entry),
                    trailing: selected
                        ? Icon(Icons.check, color: scheme.primary)
                        : const SizedBox.shrink(),

                    onTap: () {
                      setState(() {
                        _selectedGroupIndex = i;
                        if (narrow) _narrowShowChannels = true;
                      });
                      if (entry == _liveEntry) _loadLive();

                      if (_resultsScroll.hasClients) {
                        _resultsScroll.jumpTo(0);
                      }
                    },
                  );
                },
              ),
            ),
            channels: FocusScope(
              node: _contentScope,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TvTextFieldGate(
                      focusNode: _searchFocus,
                      builder: (context, readOnly) => TextField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        readOnly: readOnly,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: tr('Search channels...'),
                          hintStyle: const TextStyle(color: Colors.white54),
                          prefixIcon:
                              const Icon(Icons.search, color: Colors.white54),
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: entry == _liveEntry && _live == null
                                ? const CircularProgressIndicator()
                                : Text(
                                    entry == _liveEntry
                                        ? tr(
                                            'No live games on your channels right now')
                                        : tr('No channels found'),
                                    textAlign: TextAlign.center,
                                    style:
                                        const TextStyle(color: Colors.white54)),
                          )
                        : ListView.builder(
                            controller: _resultsScroll,
                            itemCount: filtered.length,
                            itemBuilder: (context, i) {
                              final c = filtered[i];
                              final now = epg.getCurrentProgram(c.epgId);

                              final rows =
                                  entry == _liveEntry ? _liveRows : null;
                              final live = rows != null && i < rows.length
                                  ? rows[i]
                                  : null;
                              if (live != null) {
                                final n = live.matches.length;
                                return TvMenuTile(
                                  focusNode: i == 0 ? _firstResultFocus : null,
                                  icon: Icons.sports_score,
                                  title: MultiviewSports.label(live.game),
                                  subtitle: n > 1
                                      ? '${c.name} · ${tr('{n} channels', {
                                              'n': n
                                            })}'
                                      : c.name,
                                  trailing: n > 1
                                      ? const Icon(Icons.chevron_right,
                                          color: Colors.white54)
                                      : const SizedBox.shrink(),
                                  onTap: () async {
                                    final navigator = Navigator.of(context);
                                    final picked =
                                        await chooseGameChannel(context, live);
                                    if (picked != null && mounted) {
                                      navigator.pop(picked);
                                    }
                                  },
                                );
                              }
                              return TvMenuTile(
                                subtitle: now == null
                                    ? null
                                    : '${_hhmm(now.start)}–${_hhmm(now.stop)}  ${now.title}',
                                focusNode: i == 0 ? _firstResultFocus : null,
                                leading: (c.logoUrl != null &&
                                        c.logoUrl!.isNotEmpty)
                                    ? Image.network(c.logoUrl!,
                                        width: 32,
                                        height: 32,

                                        cacheWidth: (32 *
                                                MediaQuery.devicePixelRatioOf(
                                                    context))
                                            .round(),
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.tv,
                                                color: Colors.white54))
                                    : const Icon(Icons.tv,
                                        color: Colors.white54),
                                title: c.name,

                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ConnectionSourceTag(
                                          playlistId: c.playlistId,
                                          name: _playlistNames?[c.playlistId]),
                                      const SizedBox(width: 8),
                                      _ResolutionTag(context
                                          .read<PlaylistManager>()
                                          .measuredOf(c)),
                                    ]),
                                onTap: () => Navigator.of(context).pop(c),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panes({
    required bool narrow,
    required bool showChannels,
    required Widget groups,
    required Widget channels,
  }) {
    if (narrow) return showChannels ? channels : groups;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 260, child: groups),
        const VerticalDivider(color: Colors.white24, width: 1),
        Expanded(child: channels),
      ],
    );
  }
}
