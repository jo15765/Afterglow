// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import '../utils/desktop_platform.dart' show isAppleTv;

/// One mpv property of a player, as text ('' = none).
typedef RenderPropertyRead = Future<String> Function(String name);

/// One way to make mpv's drawing cheaper, and how to take it back.
class RenderStep {
  const RenderStep(this.name, this.apply, this.undo);
  final String name;
  final Future<void> Function() apply;
  final Future<void> Function() undo;
}

/// Apple TV / iPhone (libmpv through media_kit): a 4K stream the box can't
/// draw in time gets cheaper drawing, one [steps] at a time.
///
/// The owner's borrowed Apple TV 4K 1st gen (A1842), build 1050, LOG-B7D5U7:
/// ESPN 2 4K (3840x2160, 59.94 fps, HEVC HDR10) dropped 454-543 of ~600
/// frames every 10 s (`frame-drop-count`; the decoder dropped none, the
/// app's own frames took 1-3 ms), and its picture fell behind the sound;
/// Sky Sports F1 UHD (same size, codec and HDR at 50 fps) dropped 3-5 %.
/// mpv draws every 10-bit HDR frame as an SDR picture the size of the video
/// output for Flutter's texture: just under 20 ms a frame on that box, too
/// slow at 60 fps. The owner wants 4K at 60 fps kept where possible, so the
/// cheap steps come before a smaller picture: Apple TV players already start
/// with mpv's `fast` drawing (`appleTvFastDrawing`), then cheaper HDR
/// tone-mapping, and only then 1920x1080 (`VideoController.setSize`).
///
/// A 16:9 stream of 1440 lines or more that drops [dropShare] of its frames
/// for [windowsInARow] windows of [window] gets the next step. The steps
/// that made it stop are remembered on the device with the frame rate
/// ([AppConstants.keyAppleTvRender1080], `level@fps`) so later 4K streams at
/// that rate start with them. Send log: `RenderSize:`.
class RenderSizeGuard {
  RenderSizeGuard({
    required this.read,
    required this.steps,
    required this.remembered,
    required this.remember,
    this.startLevel,
    this.label = 'player',
    void Function(String line)? log,
  }) : _log = log ?? ((line) => debugPrint(line));

  final RenderPropertyRead read;
  final List<RenderStep> steps;

  /// The steps (count) this device needed at that frame rate, or 0.
  final int Function(double fps) remembered;
  final Future<void> Function(double fps, int level) remember;

  /// The steps a big stream at that frame rate starts with anyway (Apple
  /// TV: the decoder's, at 45 fps and more).
  final int Function(double fps)? startLevel;
  final String label;
  final void Function(String line) _log;

  static const window = Duration(seconds: 5);
  static const dropShare = 0.20;
  static const windowsInARow = 2;
  static const minHeight = 1440;

  int _level = 0;
  int? _cap;
  bool _covered = false;
  String? _path;
  int? _w;
  int? _h;
  double? _drops;
  double? _decoderDrops;
  int _bad = 0;
  int _good = 0;
  bool _reportAfter = false;

  /// How many [steps] are on now.
  int get level => _level;

  /// The most [steps] that can go on now (null = all). The native video
  /// plane (AppleTvVideoPlane) keeps the decoder's step only: cheaper HDR
  /// and the 1920x1080 texture belong to the texture path.
  int get cap => _cap == null ? steps.length : _cap!.clamp(0, steps.length);

  Future<void> setCap(int? cap) async {
    _cap = cap;
    _bad = 0;
    _good = 0;
    if (_level > this.cap) {
      final from = _now;
      await _setLevel(this.cap);
      _log('RenderSize: "$label" on the native video plane: $from off');
    }
  }

  bool get covered => _covered;

  /// A page covers the picture (drawn tiny meanwhile): no measuring, and
  /// the next window starts afresh.
  set covered(bool value) {
    _covered = value;
    _drops = null;
    _decoderDrops = null;
    _bad = 0;
    _good = 0;
  }

  Future<double?> _num(String name) async {
    try {
      return double.tryParse((await read(name)).trim());
    } catch (_) {
      return null;
    }
  }

  static bool _big(int w, int h) {
    if (h < minHeight) return false;
    final ratio = w / h;
    // 16:9 only: a fixed 1920x1080 output would letterbox other shapes.
    return ratio > 1.7 && ratio < 1.85;
  }

  static String _pct(double share) => '${(share * 100).round()}%';
  static String _fps(double fps) => fps.toStringAsFixed(1);

  String get _now => _level == 0
      ? 'the usual drawing'
      : steps.take(_level).map((s) => s.name).join(' + ');

  Future<void> _setLevel(int level) async {
    while (_level < level) {
      await steps[_level].apply();
      _level++;
    }
    while (_level > level) {
      _level--;
      await steps[_level].undo();
    }
  }

  /// One [window]: called by the timer.
  Future<void> tick() async {
    if (_covered) return;
    final w = (await _num('video-params/w'))?.round();
    final h = (await _num('video-params/h'))?.round();
    final drops = await _num('frame-drop-count');
    final decoderDrops = await _num('decoder-frame-drop-count');
    String path;
    try {
      path = (await read('path')).trim();
    } catch (_) {
      path = '';
    }
    // The stream's own rate first: mpv's estimate read 42.9 / 48.5 fps on
    // 50 fps channels just after they opened, under the remembered step's
    // rate, so their first start had none ("I always have to start a
    // channel twice", owner, 1058, LOG-RH94RB).
    var fps = await _num('container-fps');
    if (fps == null || fps <= 0) fps = await _num('estimated-vf-fps');
    if (w == null || h == null || w <= 0 || h <= 0 || drops == null) {
      _drops = null;
      _bad = 0;
      return;
    }
    final newStream = path != _path ||
        w != _w ||
        h != _h ||
        (_drops != null && drops < _drops!) ||
        _path == null;
    if (newStream) {
      _path = path;
      _w = w;
      _h = h;
      _drops = drops;
      _decoderDrops = decoderDrops;
      _bad = 0;
      _good = 0;
      _reportAfter = false;
      await _onStream(w, h, fps);
      return;
    }
    final before = _drops;
    final decoderBefore = _decoderDrops;
    _drops = drops;
    _decoderDrops = decoderDrops;
    if (before == null) return;
    if (fps == null || fps <= 0) return;
    final due = fps * window.inMilliseconds / 1000;
    final share = due <= 0 ? 0.0 : ((drops - before) / due).clamp(0.0, 1.0);
    if (_reportAfter) {
      _reportAfter = false;
      final skipped = decoderDrops != null && decoderBefore != null && due > 0
          ? ((decoderDrops - decoderBefore) / due).clamp(0.0, 1.0)
          : null;
      _log('RenderSize: "$label" with $_now: ${_pct(share)} of the '
          '${_fps(fps)} fps frames dropped after decoding'
          '${skipped == null ? '' : ', ${_pct(skipped)} skipped by the decoder'}');
    }
    if (!_big(w, h)) return;
    if (share < dropShare) {
      _bad = 0;
      // Kept up for 10 s with these steps: remembered for this frame rate.
      if (_level > 0 && ++_good == windowsInARow && remembered(fps) < _level) {
        await remember(fps, _level);
        _log('RenderSize: "$label" ${_fps(fps)} fps keeps up with $_now '
            '(remembered on this device)');
      }
      return;
    }
    _good = 0;
    if (++_bad < windowsInARow) return;
    _bad = 0;
    if (_level >= cap) {
      _log('RenderSize: "$label" still dropping ${_pct(share)} with $_now: '
          'nothing cheaper left');
      _bad = -1000; // once per stream
      return;
    }
    final from = _now;
    await _setLevel(_level + 1);
    _reportAfter = true;
    _log('RenderSize: "$label" dropped ${_pct(share)} of its ${w}x$h '
        '${_fps(fps)} fps frames for ${windowsInARow * window.inSeconds} s '
        'with $from: now $_now');
  }

  /// The stream's format, for Send log: ESPN 4K (HEVC 10-bit HDR) can't
  /// keep up where TSN 4K does (1055).
  Future<String> _details() async {
    Future<String> p(String name) async {
      try {
        return (await read(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final format = await p('video-format');
    final pixels = await p('video-params/pixelformat');
    final hwPixels = await p('video-params/hw-pixelformat');
    final hwdec = await p('hwdec-current');
    final gamma = await p('video-params/gamma');
    return [
      format,
      if (pixels.isNotEmpty)
        hwPixels.isNotEmpty && hwPixels != pixels
            ? '$hwPixels as $pixels'
            : pixels,
      if (hwdec.isNotEmpty) 'hwdec $hwdec',
      gamma,
    ].where((s) => s.isNotEmpty).join(', ');
  }

  Future<void> _onStream(int w, int h, double? fps) async {
    final known = _big(w, h) && fps != null ? remembered(fps) : 0;
    final first = _big(w, h) && fps != null ? (startLevel?.call(fps) ?? 0) : 0;
    final want = known > first ? known : first;
    final had = _level;
    await _setLevel(want.clamp(0, cap));
    final details = _big(w, h) ? await _details() : '';
    final size = '${w}x$h${fps == null ? '' : ' ${_fps(fps)} fps'}'
        '${details.isEmpty ? '' : ' ($details)'}';
    if (want > 0) {
      _log('RenderSize: "$label" $size: $_now from the start '
          '(${known >= first ? 'this device needed it at that frame rate before' : '4K at 50 / 60 fps starts with it'})');
    } else if (had > 0) {
      _log('RenderSize: "$label" $size: the usual drawing again');
    } else if (_big(w, h)) {
      _log('RenderSize: "$label" $size: the usual drawing, watching for '
          'dropped frames');
    }
  }
}

class _CoverObserver extends NavigatorObserver {
  final Set<Route<dynamic>> _pages = {};
  bool _covered = false;
  bool _pending = false;

  static bool _isPage(Route<dynamic> route) =>
      route is PageRoute && route.opaque && !route.isFirst;

  /// After the next frame: a page pushed now has built by then, so the
  /// full-screen player's own page is known ([AppleTvRenderSize
  /// .markVideoRoute]; 1056 shrank its picture for a moment).
  void _soon() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      _decide();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _decide() {
    final covered =
        _pages.any((r) => AppleTvRenderSize._videoRoutes[r] != true);
    if (covered == _covered) return;
    _covered = covered;
    AppleTvRenderSize.debugCoverChanged?.call(covered);
    if (!isAppleTv) return;
    unawaited(
        AppleTvRenderSize.setCovered(AppleTvRenderSize.miniPlayer(), covered));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!_isPage(route)) return;
    _pages.add(route);
    _soon();
  }

  void _gone(Route<dynamic> route) {
    if (_pages.remove(route)) _soon();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _gone(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _gone(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _pages.remove(oldRoute);
    if (newRoute != null && _isPage(newRoute)) _pages.add(newRoute);
    _soon();
  }
}

/// mpv's own `fast` profile plus bilinear chroma: Apple TV players start
/// with it. mpv 0.37+ (the Apple TV build has 0.41) draws with lanczos /
/// dither / linear and sigmoid scaling by default (the old `gpu-hq`), which a
/// 2017 Apple TV pays for on every 4K frame; at a 1:1 picture they change
/// little that can be seen.
const appleTvFastDrawing = {
  'scale': 'bilinear',
  'dscale': 'bilinear',
  'cscale': 'bilinear',
  'dither': 'no',
  'correct-downscaling': 'no',
  'linear-downscaling': 'no',
  'sigmoid-upscaling': 'no',
  'hdr-compute-peak': 'no',
  'deband': 'no',
};

/// The Apple TV / iPhone players' [RenderSizeGuard]s.
class AppleTvRenderSize {
  AppleTvRenderSize._();

  static final _guards = Expando<RenderSizeGuard>('renderSize');
  static final _sizers = Expando<VideoController>('renderSizeController');

  /// The [RenderStep] count from which the picture is drawn at 1920x1080.
  static const sizeLevel = 3;

  /// The small size a covered picture is drawn at.
  static const coveredWidth = 480;
  static const coveredHeight = 270;

  /// Apple TV: a page (Settings, Search, Sports Trak) opens over the
  /// guide's playing channel, which keeps playing with its sound. mpv kept
  /// drawing every frame at the stream's size behind the page, and the
  /// page's own frames waited for the graphics chip: Settings over Sky
  /// Sports F1 UHD drew 34 frames in 10 s at 29 ms each (LOG-B7D5U7; owner:
  /// "slow setting UI ... only when the player was playing in the
  /// background"). Covered, it's drawn at [coveredWidth]x[coveredHeight];
  /// back on screen, at the size its steps had.
  /// A page covers [player]'s picture now (Apple TV).
  static bool isCovered(Player player) => _guards[player]?.covered ?? false;

  /// The native video plane draws [player] ([on]) or the texture again:
  /// only the decoder's step on the plane ([RenderSizeGuard.setCap]).
  static Future<void> capForPlane(Player player, bool on) async {
    final guard = _guards[player];
    if (guard == null) return;
    try {
      await guard.setCap(on ? 1 : null);
    } catch (_) {}
  }

  static Future<void> setCovered(Player? player, bool covered) async {
    if (player == null || !isAppleTv) return;
    final guard = _guards[player];
    final controller = _sizers[player];
    if (guard == null || controller == null) return;
    guard.covered = covered;
    try {
      if (covered) {
        await controller.setSize(width: coveredWidth, height: coveredHeight);
      } else if (guard.level >= sizeLevel) {
        await controller.setSize(width: 1920, height: 1080);
      } else {
        await controller.setSize();
      }
      debugPrint('RenderSize: "${guard.label}" '
          '${covered ? 'covered by a page: drawn at ${coveredWidth}x$coveredHeight, its frames no longer redraw the screen' : 'on screen again: drawn at ${guard.level >= sizeLevel ? '1920x1080' : 'its own size'}'}');
    } catch (_) {}
    await _quiet(player, covered);
  }

  static const _videoChannel =
      MethodChannel('com.alexmercerind/media_kit_video');
  static bool _quietMissing = false;

  /// Apple TV: while a page covers the picture, its new frames don't ask
  /// Flutter to draw. The engine draws the whole last scene again for every
  /// texture frame, so a 60 fps channel behind Settings redrew Settings 60
  /// times a second, every panel and shadow: the page's own frames took
  /// 16-28 ms (Group Management's Countries "fairly slow", owner, 1055,
  /// LOG-4WVKHF). mpv keeps drawing the small picture; the vendored
  /// media_kit_video_tvos plugin's `VideoOutputManager.SetQuiet`.
  static Future<void> _quiet(Player player, bool quiet) async {
    if (_quietMissing) return;
    try {
      final handle = await (player.platform as NativePlayer).handle;
      await _videoChannel.invokeMethod(
          'VideoOutputManager.SetQuiet', {'handle': '$handle', 'quiet': quiet});
    } on MissingPluginException {
      _quietMissing = true;
    } catch (e) {
      debugPrint('RenderSize: SetQuiet failed: $e');
    }
  }

  /// The full-screen player's page shows the picture: never a cover
  /// ([coverObserver]). Set by `DesktopPlayerScreen`.
  /// Also every page that shows the guide's player itself: Home's mini
  /// player, Sports Trak's and its channels page's (1063: Sports Trak's
  /// mini player "very laggy and slow": it was drawn at 480x270 and no
  /// longer redrew the screen, LOG-NBEEZ8). Decided again if the page was
  /// already counted as a cover.
  static void markVideoRoute(Route<dynamic>? route) {
    if (route == null || _videoRoutes[route] == true) return;
    _videoRoutes[route] = true;
    (coverObserver as _CoverObserver)._soon();
  }

  static final _videoRoutes = Expando<bool>('videoRoute');

  /// Apple TV: every full page pushed over the guide covers its playing
  /// channel (Settings, Group Management, a movie page, ...); back on the
  /// guide it's shown again. Owner, 1053: Settings was fast, Group
  /// Management (opened inside Settings) "fairly slow"; only the pages the
  /// TV home pushed through `_pushOverLiveVideo` covered it. Non-opaque
  /// routes (menus, dialogs, floating panels) leave the picture visible
  /// and full size; the full-screen player takes it back
  /// (`DesktopMiniPlayer.take`).
  static final NavigatorObserver coverObserver = _CoverObserver();
  static Player? Function() miniPlayer = () => null;

  /// Tests: what [coverObserver] decided.
  @visibleForTesting
  static void Function(bool covered)? debugCoverChanged;

  static int _knownLevel = 0;
  static double _knownFps = 0;
  static bool _loaded = false;

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      // 'v2:' since 1057: step 1 became the decoder's; older levels
      // meant other steps.
      final raw = prefs.getString(AppConstants.keyAppleTvRender1080) ?? '';
      final saved = raw.startsWith('v2:') ? raw.substring(3) : '';
      final at = saved.indexOf('@');
      if (at > 0) {
        _knownLevel = int.tryParse(saved.substring(0, at)) ?? 0;
        _knownFps = double.tryParse(saved.substring(at + 1)) ?? 0;
      }
    } catch (_) {}
  }

  static int _remembered(double fps) =>
      _knownLevel > 0 && fps >= _knownFps - 1 ? _knownLevel : 0;

  static Future<void> _remember(double fps, int level) async {
    _knownLevel = level;
    _knownFps = fps;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.keyAppleTvRender1080,
          'v2:$level@${fps.toStringAsFixed(2)}');
    } catch (_) {}
  }

  /// Watches [player] for as long as it lives (iOS / tvOS only).
  static void attach(Player player, VideoController controller, String tag) {
    if (!Platform.isIOS) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    // Taken back to what mpv had before (read when the step goes on).
    final hdrBefore = <String, String>{};
    var framedropBefore = '';
    Future<void> setAll(Map<String, String> values) async {
      for (final e in values.entries) {
        await native.setProperty(e.key, e.value);
      }
    }

    final guard = RenderSizeGuard(
      read: native.getProperty,
      steps: [
        // 1055, LOG-4WVKHF: ESPN 4K (HEVC 10-bit HDR10, 59.94 fps) still
        // dropped 73 % with cheaper HDR and 1080p drawing, its picture
        // 8.5 s of video per 10 s of sound: decoding is what falls behind,
        // not drawing (TSN 4K: 0 drops). mpv dropped the late frames after
        // decoding them; with `decoder+vo` the decoder skips frames nothing
        // depends on while it's late (`vd-lavc-framedrop`, nonref) and is
        // left alone when it keeps up.
        RenderStep('the decoder skipping frames while late', () async {
          framedropBefore = await native.getProperty('framedrop');
          await native.setProperty('framedrop', 'decoder+vo');
        }, () async {
          await native.setProperty(
              'framedrop', framedropBefore.isEmpty ? 'vo' : framedropBefore);
        }),
        RenderStep('cheaper HDR tone-mapping', () async {
          for (final k in ['tone-mapping', 'gamut-mapping-mode']) {
            hdrBefore[k] = await native.getProperty(k);
          }
          await setAll({'tone-mapping': 'clip', 'gamut-mapping-mode': 'clip'});
        }, () async {
          await setAll({
            for (final e in hdrBefore.entries)
              if (e.value.isNotEmpty) e.key: e.value
          });
        }),
        RenderStep(
            'drawing at 1920x1080',
            () => controller.setSize(width: 1920, height: 1080),
            () => controller.setSize()),
      ],
      remembered: _remembered,
      remember: _remember,
      // 1058 (LOG-R2KF7F, LOG-DUWFSK): with the decoder's step ESPN 4K and
      // TNT 4K kept up (1-8 % dropped, decoder skips 0 once caught up);
      // without it every 4K 50 / 60 fps HDR channel dropped 40-80 % for its
      // first 10 s (the TV's frame-rate switch leaves it behind).
      startLevel: (fps) => fps >= 45 ? 1 : 0,
      label: tag,
    );
    _guards[player] = guard;
    _sizers[player] = controller;
    unawaited(_load());
    Timer.periodic(RenderSizeGuard.window, (timer) async {
      if (native.disposed) {
        timer.cancel();
        return;
      }
      try {
        await guard.tick();
      } catch (_) {
        timer.cancel();
      }
    });
  }
}
