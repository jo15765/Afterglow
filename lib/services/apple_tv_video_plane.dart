// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/desktop_platform.dart' show isAppleTv;
import '../widgets/plane_video.dart';
import '../utils/video_fit.dart';
import 'app_log.dart';
import 'apple_tv_display.dart';
import 'apple_tv_render_size.dart';
import 'radio_detect.dart';

const appleTvPlaneDrawing = <String, String>{
  'hwdec-image-format': 'no',
  'scale': 'catmull_rom',
  'dscale': 'catmull_rom',
  'cscale': 'bilinear',
  'sigmoid-upscaling': 'no',
  'linear-downscaling': 'no',
  'correct-downscaling': 'yes',
  'deband': 'no',
  'dither': 'fruit',
  'hdr-compute-peak': 'no',
  'tone-mapping': 'auto',
  'target-colorspace-hint': 'yes',
  'target-prim': 'auto',
  'target-trc': 'auto',
  'keepaspect': 'yes',
  'video-zoom': '0',
  'panscan': '0',
  'video-scale-x': '1',
  'video-scale-y': '1',
  'gpu-api': 'vulkan',
  'gpu-context': 'moltenvk',
};

const _keptOnDetach = {'vo', 'wid', 'gpu-api', 'gpu-context', 'hwdec'};

List<(String, String)> planeDetachSteps(Map<String, String> before) {
  final format = before['hwdec-image-format'] ?? '';
  final vo = before['vo'] ?? '';
  return [
    if (format.isNotEmpty) ('hwdec-image-format', format),
    ('vo', vo.isEmpty ? 'libmpv' : vo),
    for (final e in before.entries)
      if (!_keptOnDetach.contains(e.key) &&
          e.key != 'hwdec-image-format' &&
          e.value.isNotEmpty)
        (e.key, e.value),
  ];
}

Map<String, String> planeFitProps(VideoFit fit, Size pane, double? ratio) {
  String f(double v) => v.toStringAsFixed(4);
  if (ratio == null ||
      !ratio.isFinite ||
      ratio <= 0 ||
      !pane.isFinite ||
      pane.isEmpty) {
    return {'video-scale-x': f(1), 'video-scale-y': f(1)};
  }
  final box = fit.sizeIn(pane, ratio);
  final fitted = VideoFit.fit.sizeIn(pane, ratio);
  return {
    'video-scale-x': f(box.width / fitted.width),
    'video-scale-y': f(box.height / fitted.height),
  };
}

String dynamicRangeOf(String gamma) => switch (gamma.trim().toLowerCase()) {
      'pq' => 'pq',
      'hlg' => 'hlg',
      _ => 'sdr',
    };

class AppleTvVideoPlane {
  AppleTvVideoPlane._();

  static const _channel = MethodChannel('com.alexmercerind/media_kit_video');

  static const startingKey = 'vesper_atv_plane_starting';

  static const startTimeout = Duration(seconds: 4);

  static const movingTimeout = Duration(seconds: 12);

  static const openTimeout = Duration(seconds: 60);

  static final ValueNotifier<Player?> showing = ValueNotifier(null);

  static Player? _attached;
  static final _failed = Expando<bool>('planeFailed');

  static Player? _aspectOf;
  static double? _aspect;
  static DateTime _aspectAt = DateTime(0);

  static (VideoFit, Size)? _lastFit;
  static final Map<String, String> _before = {};
  static String _vidBefore = '';
  static Timer? _watch;
  static Map<String, String> _fitApplied = const {};
  static bool _off = false;
  static bool _checked = false;
  static Future<void> _queue = Future.value();

  static bool get available => isAppleTv && !_off;

  static bool isOn(Player? player) =>
      player != null && identical(_attached, player);

  static Future<T> _serial<T>(Future<T> Function() job) {
    final done = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await job());
      } catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done.future;
  }

  static Future<String> _get(NativePlayer native, String name) async {
    try {
      return (await native.getProperty(name)).trim();
    } catch (_) {
      return '';
    }
  }

  static Future<void> _set(NativePlayer native, String name, String value) =>
      native.setProperty(name, value).catchError((Object e) {
        debugPrint('VideoPlane: $name=$value failed: $e');
      });

  static Future<bool> _firstStartAllowed() async {
    if (_checked) return !_off;
    _checked = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(startingKey) ?? false) {
        _off = true;
        await prefs.remove(startingKey);
        debugPrint('VideoPlane: off for this run: the app ended while mpv '
            'was starting on the plane last time');
      }
    } catch (_) {}
    return !_off;
  }

  static Future<void> _flagStarting(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (on) {
        await prefs.setBool(startingKey, true);
      } else {
        await prefs.remove(startingKey);
      }
    } catch (_) {}
  }

  static void want(Player player, {required String why}) {
    if (!available || identical(_attached, player) || _failed[player] == true) {
      return;
    }
    unawaited(attach(player, why: why));
  }

  static Future<bool> attach(Player player, {required String why}) =>
      _serial(() => _attach(player, why));

  static Future<bool> _attach(Player player, String why) async {
    if (!isAppleTv || _off) return false;
    if (identical(_attached, player)) return true;
    if (_failed[player] == true) return false;
    final native = player.platform;
    if (native is! NativePlayer || native.disposed) return false;
    if (!await _firstStartAllowed()) return false;

    await AppleTvDisplayMatch.settled();
    if (native.disposed) return false;
    final other = _attached;
    if (other != null) await _detach(other, 'another picture takes the plane');
    Map<String, Object?>? shown;
    try {
      shown =
          await _channel.invokeMapMethod<String, Object?>('VesperPlane.Show');
    } on MissingPluginException {
      _off = true;
      return false;
    } catch (e) {
      debugPrint('VideoPlane: no plane ($e)');
      return false;
    }
    final layer = shown?['layer'];
    if (layer is! int || layer == 0) {
      debugPrint('VideoPlane: no plane (no window yet)');
      return false;
    }

    await AppleTvRenderSize.capForPlane(player, true);
    _before.clear();
    for (final k in [...appleTvPlaneDrawing.keys, 'wid', 'vo']) {
      _before[k] = await _get(native, k);
    }
    _vidBefore = await _get(native, 'vid');
    final playing = (await _get(native, 'time-pos')).isNotEmpty;
    await _flagStarting(true);
    final step = AppLog.step('VideoPlane: mpv starting on the plane ($why)');
    _attached = player;
    _fitApplied = const {};
    _lastFit = null;
    for (final e in appleTvPlaneDrawing.entries) {
      await _set(native, e.key, e.value);
    }
    await _set(native, 'wid', '$layer');

    await _set(native, 'vo', 'gpu-next');
    debugPrint('VideoPlane: mpv switched to the plane for $why '
        '(${playing ? 'while playing' : 'before its stream'})');
    unawaited(_confirm(player, native, why, step, '${shown?['info'] ?? ''}'));
    return true;
  }

  static Future<void> _confirm(Player player, NativePlayer native, String why,
      int firstStep, String info) async {
    var step = firstStep;
    var began = DateTime.now();
    DateTime? decodedSince;
    DateTime? movingSince;
    var radio = false;
    while (identical(_attached, player) && !native.disposed) {

      final noPicture = await _get(native, 'vid') != 'no' &&
          RadioDetect.mpvAudioOnly(
              await _get(native, 'current-tracks/video/id'),
              await _get(native, 'audio-params/channel-count'));
      if (noPicture != radio) {
        radio = noPicture;
        if (radio) {
          AppLog.stepDone(step);
          await _flagStarting(false);
          debugPrint('VideoPlane: $why plays sound with no picture (radio): '
              'the plane waits for a picture');
        } else {
          await _flagStarting(true);
          step = AppLog.step('VideoPlane: mpv starting on the plane ($why, '
              'after a stream with no picture)');
          debugPrint('VideoPlane: $why has a picture again: checking the '
              'plane');
        }
      }
      if (radio) {
        began = DateTime.now();
        decodedSince = null;
        movingSince = null;
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      if (await _get(native, 'vo-configured') == 'yes' &&
          await _get(native, 'current-vo') == 'gpu-next') {
        AppLog.stepDone(step);
        showing.value = player;
        debugPrint('VideoPlane: on for $why after '
            '${DateTime.now().difference(began).inMilliseconds} ms '
            '($info; ${await _describe(native)})');
        _startWatch(player, native);

        Timer(const Duration(seconds: 8), () {
          if (identical(_attached, player)) unawaited(_flagStarting(false));
        });
        return;
      }
      final now = DateTime.now();
      final width = int.tryParse(await _get(native, 'video-params/w')) ?? 0;
      if (width > 0) decodedSince ??= now;
      final moving = (await _get(native, 'time-pos')).isNotEmpty &&
          await _get(native, 'core-idle') == 'no' &&
          await _get(native, 'paused-for-cache') != 'yes';
      if (moving) {
        movingSince ??= now;
      } else {
        movingSince = null;
      }
      final verdict = planeVerdict(
          since: now.difference(began),
          decodedFor:
              decodedSince == null ? null : now.difference(decodedSince),
          movingFor: movingSince == null ? null : now.difference(movingSince));
      if (verdict != PlaneVerdict.wait) {
        AppLog.stepDone(step);
        final failed = verdict != PlaneVerdict.gaveUpOpening;
        if (failed) _failed[player] = true;
        final reason = switch (verdict) {
          PlaneVerdict.noFrameShown =>
            'a picture decoded ${startTimeout.inSeconds} s ago, none shown',
          PlaneVerdict.nothingDecoded =>
            'playing ${movingTimeout.inSeconds} s, no picture decoded',
          _ => 'nothing played for ${openTimeout.inSeconds} s',
        };
        debugPrint('VideoPlane: no picture on the plane ($reason; '
            '${await _describe(native)}): back to the texture'
            '${failed ? ' for this player' : ''}');
        await detach(player, why: 'no picture on the plane');
        await _flagStarting(false);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    AppLog.stepDone(step);
  }

  static Future<String> _output(NativePlayer native) async {
    Future<String> g(String k) => _get(native, k);
    final w = await g('osd-dimensions/w');
    final h = await g('osd-dimensions/h');
    final trc = await g('video-target-params/gamma');
    final prim = await g('video-target-params/primaries');
    final peak = await g('video-target-params/max-luma');
    final fmt = await g('video-target-params/pixelformat');
    final bits = double.tryParse(await g('video-bitrate'));
    final mbit = bits == null ? '?' : (bits / 1e6).toStringAsFixed(1);
    return 'drawn ${w.isEmpty ? '?' : w}x${h.isEmpty ? '?' : h}, to the TV '
        '${trc.isEmpty ? '?' : trc} / ${prim.isEmpty ? '?' : prim}'
        '${peak.isEmpty ? '' : ' peak $peak nits'}'
        '${fmt.isEmpty ? '' : ' $fmt'}, video $mbit Mbit/s';
  }

  static Future<String> _describe(NativePlayer native) async {
    final parts = <String>[];
    for (final k in [
      'current-vo',
      'hwdec-current',
      'video-params/pixelformat',
      'video-params/hw-pixelformat',
      'video-params/gamma',
      'video-params/primaries',
      'display-fps',
    ]) {
      final v = await _get(native, k);
      if (v.isNotEmpty) parts.add('${k.split('/').last} $v');
    }
    return parts.join(', ');
  }

  static Future<void> detach(Player player, {required String why}) =>
      _serial(() => _detach(player, why));

  static Future<void> _detach(Player player, String why) async {
    if (!identical(_attached, player)) return;
    _attached = null;
    _watch?.cancel();
    _watch = null;
    if (identical(showing.value, player)) showing.value = null;
    final native = player.platform;
    var result = '';
    if (native is NativePlayer && !native.disposed) {
      for (final (key, value) in planeDetachSteps(_before)) {
        await _set(native, key, value);
      }

      if (await _get(native, 'vid') == 'no' && _vidBefore != 'no') {
        await _set(native, 'vid', _vidBefore.isEmpty ? 'auto' : _vidBefore);
        result = ', video turned on again';
      }
      result = ' -> ${await _get(native, 'current-vo')}$result';
      await AppleTvRenderSize.capForPlane(player, false);
    }
    _before.clear();
    _fitApplied = const {};
    _lastFit = null;
    await _hide();
    debugPrint('VideoPlane: off ($why)$result');
  }

  static void _startWatch(Player player, NativePlayer native) {
    _watch?.cancel();
    double? lastLate;
    double? lastDrops;
    var first = true;
    _watch = Timer.periodic(const Duration(seconds: 10), (t) async {
      if (!identical(_attached, player) || native.disposed) {
        t.cancel();
        return;
      }
      final late =
          double.tryParse(await _get(native, 'vo-delayed-frame-count'));
      final drops = double.tryParse(await _get(native, 'frame-drop-count'));
      final count =
          int.tryParse(await _get(native, 'vo-passes/fresh/count')) ?? 0;
      var avg = 0.0;
      var peak = 0.0;
      final passes = <({String desc, double avg})>[];
      for (var i = 0; i < count && i < 32; i++) {
        final a =
            double.tryParse(await _get(native, 'vo-passes/fresh/$i/avg')) ?? 0;
        final p =
            double.tryParse(await _get(native, 'vo-passes/fresh/$i/peak')) ?? 0;
        avg += a;
        peak += p;
        if (first) {
          passes.add((
            desc: await _get(native, 'vo-passes/fresh/$i/desc'),
            avg: a,
          ));
        }
      }
      String delta(double? now, double? was) => now == null
          ? '?'
          : was == null || now < was
              ? '${now.round()}'
              : '+${(now - was).round()}';
      String ms(double ns) => (ns / 1e6).toStringAsFixed(1);
      var top = '';
      if (first && passes.isNotEmpty) {
        passes.sort((a, b) => b.avg.compareTo(a.avg));
        top =
            ': ${passes.take(4).map((p) => '${p.desc} ${ms(p.avg)}').join(', ')}';
      }
      debugPrint('VideoPlane: 10 s: late ${delta(late, lastLate)}, dropped '
          '${delta(drops, lastDrops)}'
          '${count == 0 ? '' : ', GPU per frame ${ms(avg)} ms (peak ${ms(peak)}, $count passes)$top'}'
          '${first ? ' · ${await _output(native)}' : ''}');

      final last = _lastFit;
      if (last != null) {
        unawaited(applyFit(player, last.$1, last.$2, null));
      }
      lastLate = late;
      lastDrops = drops;
      first = false;
    });
  }

  static Future<void> playerClosing(Player player) => _serial(() async {
        if (!identical(_attached, player)) return;
        _attached = null;
        _watch?.cancel();
        _watch = null;
        if (identical(showing.value, player)) showing.value = null;
        final native = player.platform;
        if (native is NativePlayer && !native.disposed) {
          await _set(native, 'vid', 'no')
              .timeout(const Duration(seconds: 1), onTimeout: () {});
        }
        _before.clear();
        _fitApplied = const {};
        _lastFit = null;
        await _flagStarting(false);
        await _hide();
        debugPrint('VideoPlane: off (the player closed)');
      });

  static Future<void> _hide() async {
    _onScreen = false;
    _sentRect = null;
    try {
      await _channel.invokeMethod('VesperPlane.Hide');
    } catch (_) {}
  }

  static Future<void> applyFit(
      Player player, VideoFit fit, Size pane, double? ratio) async {
    if (!identical(_attached, player)) return;
    final native0 = player.platform;
    if (native0 is! NativePlayer || native0.disposed) return;
    _lastFit = (fit, pane);

    if (ratio == null || !ratio.isFinite || ratio <= 0) {
      final now = DateTime.now();
      if (!identical(_aspectOf, player) ||
          now.difference(_aspectAt) > const Duration(seconds: 1)) {
        _aspectOf = player;
        _aspectAt = now;
        _aspect = double.tryParse(await _get(native0, 'video-params/aspect'));
      }
      ratio = _aspect;
    }
    final props = planeFitProps(fit, pane, ratio);
    if (mapEquals(props, _fitApplied)) return;
    _fitApplied = props;
    final native = player.platform;
    if (native is! NativePlayer || native.disposed) return;
    for (final e in props.entries) {
      await _set(native, e.key, e.value);
    }
    debugPrint('VideoPlane: picture mode ${fit.name} '
        '(${ratio?.toStringAsFixed(3) ?? '?'} picture): '
        '${props.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
  }

  static Future<Future<void> Function()?> holdForModeSwitch(
      Player player) async {
    if (!identical(_attached, player)) return null;
    final native = player.platform;
    if (native is! NativePlayer || native.disposed) return null;
    var vid = await _get(native, 'vid');
    if (vid.isEmpty || vid == 'no') vid = 'auto';
    await _set(native, 'vid', 'no');

    await _flagStarting(true);
    final step = AppLog.step('VideoPlane: the TV switching its mode');
    final off = DateTime.now();
    debugPrint('VideoPlane: picture off while the TV switches');
    return () async {
      await _whenResumed();
      if (native.disposed) {
        AppLog.stepDone(step);
        await _flagStarting(false);
        return;
      }
      await _set(native, 'vid', vid);
      debugPrint('VideoPlane: picture back after the TV\'s switch '
          '(${DateTime.now().difference(off).inMilliseconds} ms off)');
      Timer(const Duration(seconds: 6), () {
        AppLog.stepDone(step);
        unawaited(_flagStarting(false));
      });
    };
  }

  static Future<Future<void> Function()?> holdAttachedForModeSwitch() {
    final player = _attached;
    return player == null ? Future.value(null) : holdForModeSwitch(player);
  }

  static final List<PlaneVideoState> _holes = [];
  static bool _hooked = false;
  static Rect? _sentRect;
  static bool _onScreen = false;

  static void registerHole(PlaneVideoState hole) {
    _holes.add(hole);
    if (!_hooked) {
      _hooked = true;

      SchedulerBinding.instance.addPersistentFrameCallback(_afterFrame);
    }
    SchedulerBinding.instance.scheduleFrame();
  }

  static void unregisterHole(PlaneVideoState hole) {
    _holes.remove(hole);
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _afterFrame(Duration _) {
    final player = showing.value;
    PlaneVideoState? top;
    if (player != null) {
      for (final hole in _holes.reversed) {
        if (identical(hole.player, player) && hole.visible) {
          top = hole;
          break;
        }
      }
    }
    final box = top?.box;
    if (top == null || box == null || !box.attached || !box.hasSize) {

      if (_onScreen) {
        _onScreen = false;
        _sentRect = null;
        unawaited(_hide());
      }
      return;
    }

    final rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    if (rect != _sentRect || !_onScreen) {
      if (_sentRect?.size != rect.size || !_onScreen) {
        debugPrint('VideoPlane: at ${rect.width.round()}x${rect.height.round()}'
            ' ${rect.left.round()},${rect.top.round()} (${top.why})');
      }
      _sentRect = rect;
      _onScreen = true;
      unawaited(_channel.invokeMethod<void>('VesperPlane.Frame', {
        'x': rect.left,
        'y': rect.top,
        'w': rect.width,
        'h': rect.height,
        'radius': top.radius,
      }).catchError((Object e) => debugPrint('VideoPlane: frame failed: $e')));
    }

    unawaited(applyFit(
        player!, top.fit ?? VideoFit.fit, rect.size, top.ratio?.call()));
  }

  static Future<void> whenDisplaySafe(DateTime since) =>
      AppleTvDisplayMatch.settled(
          maybeFrom: since, startWait: const Duration(milliseconds: 1500));

  static Future<void> _whenResumed() async {
    while (
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await whenDisplaySafe(DateTime.now());
  }

  @visibleForTesting
  static void debugReset() {
    _attached = null;
    _watch?.cancel();
    _watch = null;
    _vidBefore = '';
    showing.value = null;
    _before.clear();
    _fitApplied = const {};
    _lastFit = null;
    _off = false;
    _checked = false;
    _queue = Future.value();
  }
}

enum PlaneVerdict {

  wait,

  noFrameShown,

  nothingDecoded,

  gaveUpOpening,
}

@visibleForTesting
PlaneVerdict planeVerdict(
    {required Duration since, Duration? decodedFor, Duration? movingFor}) {
  if (decodedFor != null) {
    return decodedFor > AppleTvVideoPlane.startTimeout
        ? PlaneVerdict.noFrameShown
        : PlaneVerdict.wait;
  }
  if (movingFor != null && movingFor > AppleTvVideoPlane.movingTimeout) {
    return PlaneVerdict.nothingDecoded;
  }
  return since > AppleTvVideoPlane.openTimeout
      ? PlaneVerdict.gaveUpOpening
      : PlaneVerdict.wait;
}
