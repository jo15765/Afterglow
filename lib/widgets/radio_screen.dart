// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/aether/player_engine.dart' show aetherOf;
import '../services/desktop_stream_setup.dart' show desktopChannelOf;
import '../services/display_match.dart';
import '../services/epg_service.dart';
import '../services/radio_detect.dart';
import '../utils/time_format.dart';

/// What shows instead of the picture while an audio-only (radio) channel
/// plays (owner, 2026-12-02: "a *radio screen saver* for when people just
/// listen to radio channels without image. Right now it's just the previous
/// video that just freezes"): black, the channel's logo, name and guide
/// (now / next), a few moving bars and the clock.
///
/// [full] (the full-screen players): the card drifts to a new place every
/// [driftEvery] so nothing stays lit in one spot (OLED / plasma burn-in),
/// and after [dimAfter] without a button, a tap or the mouse it dims to
/// [dimmedOpacity]; any of them wakes it. The small previews (guide, Home,
/// Sports Trak) get a still, compact card.
class RadioScreen extends StatefulWidget {
  const RadioScreen({
    super.key,
    required this.channel,
    this.full = false,
    this.showGuide = true,
  });

  final Channel channel;
  final bool full;

  /// Now / next from the guide (off for a catch-up replay: "now" isn't what
  /// plays).
  final bool showGuide;

  static const driftEvery = Duration(seconds: 30);
  static const dimAfter = Duration(minutes: 2);
  static const dimmedOpacity = 0.15;

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  final _random = math.Random();
  Timer? _tick;
  Timer? _idle;
  int _ticks = 0;
  Alignment _at = Alignment.center;
  bool _dim = false;
  bool _ticking = true;

  @override
  void initState() {
    super.initState();
    // The clock and the guide every 15 s; a new place every other tick.
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => _onTick());
    if (widget.full) {
      HardwareKeyboard.instance.addHandler(_onKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
      _wake();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _idle?.cancel();
    if (widget.full) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    }
    super.dispose();
  }

  void _onTick() {
    if (!mounted || !_ticking) return;
    _ticks++;
    setState(() {
      if (widget.full && _ticks.isEven) {
        _at = Alignment(_random.nextDouble() * 1.1 - 0.55,
            _random.nextDouble() * 0.9 - 0.45);
      }
    });
  }

  /// Only looks: the key goes on to the player.
  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) _wake();
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerHoverEvent ||
        event is PointerMoveEvent) {
      _wake();
    }
  }

  void _wake() {
    _idle?.cancel();
    _idle = Timer(RadioScreen.dimAfter, () {
      if (mounted) setState(() => _dim = true);
    });
    if (_dim && mounted) setState(() => _dim = false);
  }

  ({EpgProgram? now, EpgProgram? next}) _guide() {
    if (!widget.showGuide) return (now: null, next: null);
    EpgService? epg;
    try {
      epg = context.read<EpgService>();
    } catch (_) {
      return (now: null, next: null);
    }
    final id = widget.channel.epgId;
    return (now: epg.getCurrentProgram(id), next: epg.getNextProgram(id));
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return IgnorePointer(
      child: ExcludeFocus(
        child: ColoredBox(
          color: Colors.black,
          child: LayoutBuilder(builder: (context, c) {
            final compact = !widget.full || c.maxWidth < 640;
            final card = _card(context, compact, accent, c.biggest);
            if (!widget.full) return Center(child: card);
            return AnimatedOpacity(
              opacity: _dim ? RadioScreen.dimmedOpacity : 1,
              duration: const Duration(seconds: 2),
              child: AnimatedAlign(
                alignment: _at,
                duration: const Duration(seconds: 6),
                curve: Curves.easeInOut,
                child: card,
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, bool compact, Color accent, Size area) {
    final guide = _guide();
    final logoHeight = compact
        ? math.min(56.0, area.height * 0.3)
        : math.min(140.0, area.height * 0.22);
    final logoWidth = logoHeight * 2.2;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final url = widget.channel.logoUrl;
    final fallback = Icon(Icons.radio, size: logoHeight * 0.8, color: accent);
    final logo = url == null || url.isEmpty
        ? fallback
        : CachedNetworkImage(
            imageUrl: url,
            height: logoHeight,
            width: logoWidth,
            fit: BoxFit.contain,
            memCacheWidth: (logoWidth * dpr).round(),
            placeholder: (_, __) => fallback,
            errorWidget: (_, __, ___) => fallback,
          );
    final nameSize = compact ? 14.0 : 30.0;
    final lineSize = compact ? 12.0 : 18.0;
    return Padding(
      padding: EdgeInsets.all(compact ? 8 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: logoHeight, width: logoWidth, child: logo),
          SizedBox(height: compact ? 6 : 16),
          Text(widget.channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: nameSize,
                  fontWeight: FontWeight.w600)),
          if (!compact && guide.now != null) ...[
            const SizedBox(height: 10),
            _line(tr('Now'), guide.now!.title, lineSize, accent, Colors.white),
          ],
          if (!compact && guide.next != null) ...[
            const SizedBox(height: 4),
            _line(
                tr('Next'),
                '${guide.next!.title} · '
                '${TimeFormat.hm.format(guide.next!.start.toLocal())}',
                lineSize * 0.85,
                accent.withValues(alpha: 0.8),
                Colors.white70),
          ],
          SizedBox(height: compact ? 6 : 18),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioBars(
                  height: compact ? 12 : 22,
                  moving: _ticking && !_dim,
                  color: accent),
              const SizedBox(width: 10),
              Text(compact ? tr('Radio') : TimeFormat.hm.format(DateTime.now()),
                  style: TextStyle(
                      color: Colors.white60,
                      fontSize: compact ? 11 : 16,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String text, double size, Color labelColor,
          Color textColor) =>
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: '$label  ',
                style:
                    TextStyle(color: labelColor, fontWeight: FontWeight.w600)),
            TextSpan(text: text, style: TextStyle(color: textColor)),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: size),
        ),
      );
}

/// A few bars that move like a level meter, 4 times a second (not tied to
/// the sound: neither player hands the app its audio). Cheap on purpose: a
/// moving frame redraws the whole screen on weak boxes.
class RadioBars extends StatefulWidget {
  const RadioBars(
      {super.key,
      required this.height,
      required this.moving,
      required this.color});

  final double height;
  final bool moving;
  final Color color;

  @override
  State<RadioBars> createState() => _RadioBarsState();
}

class _RadioBarsState extends State<RadioBars> {
  static const _count = 5;
  final _random = math.Random();
  final _levels = List<double>.filled(_count, 0.5);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(RadioBars old) {
    super.didUpdateWidget(old);
    if (old.moving != widget.moving) _follow();
  }

  void _follow() {
    _timer?.cancel();
    _timer = null;
    if (!widget.moving) return;
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _count; i++) {
          _levels[i] = 0.25 + _random.nextDouble() * 0.75;
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final l in _levels)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Container(
                    width: widget.height / 4,
                    height: widget.height * l,
                    decoration: BoxDecoration(
                      color: widget.color.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// Android (ExoPlayer): over the picture in [VideoPlayerPane] (full screen,
/// guide preview, Home's and Sports Trak's mini players). Reads the player's
/// stats once a second; three audio-only readings in a row show the radio
/// screen, a picture hides it at once.
class RadioLayer extends StatefulWidget {
  const RadioLayer({
    super.key,
    required this.controller,
    required this.channel,
    this.full = false,
    this.showGuide = true,
    this.statsOf = DisplayMatch.statsOf,
  });

  final VideoPlayerHdrController controller;

  /// What the screen names (the live channel during its catch-up).
  final Channel channel;
  final bool full;
  final bool showGuide;
  final Future<Map<Object?, Object?>?> Function(VideoPlayerHdrController c)
      statsOf;

  @override
  State<RadioLayer> createState() => _RadioLayerState();
}

class _RadioLayerState extends State<RadioLayer> {
  final _watch = RadioWatch();
  Timer? _timer;
  bool _ticking = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
  }

  @override
  void didUpdateWidget(RadioLayer old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller) ||
        old.channel.id != widget.channel.id) {
      _watch.reset();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_busy || !_ticking || !mounted) return;
    final c = widget.controller;
    final v = c.value;
    if (!v.isInitialized || !v.isPlaying) return;
    _busy = true;
    try {
      final stats = await widget.statsOf(c);
      if (!mounted || !identical(c, widget.controller) || stats == null) {
        return;
      }
      if (_watch.add(RadioDetect.androidAudioOnly(stats))) {
        debugPrint(_watch.on
            ? 'Radio: "${widget.channel.name}" plays without a picture: '
                'radio screen'
            : 'Radio: "${widget.channel.name}" shows a picture again');
        setState(() {});
      }
    } catch (_) {
      // The player went away between the check and the call.
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => _watch.on
      ? RadioScreen(
          channel: widget.channel,
          full: widget.full,
          showGuide: widget.showGuide)
      : const SizedBox.shrink();
}

/// Computers, iPhone, Apple TV (mpv): over [PlaneVideo] (full screen,
/// guide preview, Home's and Sports Trak's mini players). Asks mpv once a
/// second whether the stream has a video track; the channel is the one
/// `openDesktopStream` last opened on [player]. AetherEngine's full screen
/// (iOS / tvOS 18+) has it over `AetherVideo`, read from the engine's own
/// facts ([RadioDetect.aetherAudioOnly]).
class DesktopRadioLayer extends StatefulWidget {
  const DesktopRadioLayer({super.key, required this.player, this.full = false});

  final Player player;
  final bool full;

  @override
  State<DesktopRadioLayer> createState() => _DesktopRadioLayerState();
}

class _DesktopRadioLayerState extends State<DesktopRadioLayer> {
  final _watch = RadioWatch();
  Timer? _timer;
  bool _ticking = true;
  bool _busy = false;
  Channel? _channel;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
  }

  @override
  void didUpdateWidget(DesktopRadioLayer old) {
    super.didUpdateWidget(old);
    if (!identical(old.player, widget.player)) _watch.reset();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static Future<String> _read(NativePlayer native, String name) async {
    try {
      return (await native.getProperty(name)).trim();
    } catch (_) {
      return ''; // not there (no such track)
    }
  }

  Future<void> _poll() async {
    if (_busy || !_ticking || !mounted) return;
    final player = widget.player;
    if (!player.state.playing) return;
    final channel = desktopChannelOf(player);
    if (channel == null) return;
    if (channel.id != _channel?.id) {
      _watch.reset();
      _channel = channel;
    }
    if (aetherOf(player) case final aether?) {
      _show(
          channel,
          RadioDetect.aetherAudioOnly(
              firstFrame: aether.firstFrame.value,
              videoCodec: aether.info.value?.codec,
              videoHeight: aether.info.value?.height,
              audioTracks: player.state.tracks.audio
                  .where((t) => t.id != 'auto' && t.id != 'no')
                  .length));
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) return;
    _busy = true;
    try {
      // Apple TV turns the picture off (`vid=no`) while the TV switches
      // its mode: no track then, but not a radio channel.
      if (await _read(native, 'vid') == 'no') return;
      final video = await _read(native, 'current-tracks/video/id');
      final audio = await _read(native, 'audio-params/channel-count');
      if (!mounted || !identical(player, widget.player)) return;
      _show(channel, RadioDetect.mpvAudioOnly(video, audio));
    } finally {
      _busy = false;
    }
  }

  void _show(Channel channel, bool audioOnly) {
    if (!_watch.add(audioOnly)) return;
    debugPrint(_watch.on
        ? 'Radio: "${channel.name}" plays without a picture: radio screen'
        : 'Radio: "${channel.name}" shows a picture again');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final channel = _channel;
    return _watch.on && channel != null
        ? RadioScreen(channel: channel, full: widget.full)
        : const SizedBox.shrink();
  }
}
