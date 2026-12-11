import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../utils/desktop_platform.dart';
import 'app_log.dart';
import 'apple_tv_video_plane.dart';
import 'storage_service.dart';

typedef MpvPropertyReader = Future<String> Function(String name);

class AppleTvDisplayMatch {
  AppleTvDisplayMatch._();

  static const _channel = MethodChannel('vespertv/display');

  static const resetDelay = Duration(seconds: 3);

  static double? _asked;
  static Timer? _pendingReset;
  static int _generation = 0;

  static bool enabled(StorageService storage) =>
      isAppleTv && storage.getMatchFrameRate();

  static bool _listening = false;
  static int? _switchStep;
  static DateTime? _switchStarted;

  static bool _switching = false;

  static DateTime? _lastAsk;

  static String? _askedKey;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'modeSwitch') return null;
      onModeSwitch(call.arguments == 'start');
      return null;
    });
  }

  @visibleForTesting
  static void onModeSwitch(bool started) {
    _switching = started;
    if (started) {
      _switchStarted = DateTime.now();
      final rate = _asked == null ? 'its own mode' : '${_asked!} Hz';
      _switchStep = AppLog.step('DisplayMatch: the TV is switching to $rate');
      debugPrint('DisplayMatch: the TV started switching to $rate');
      return;
    }
    final step = _switchStep;
    if (step != null) AppLog.stepDone(step);
    _switchStep = null;
    final began = _switchStarted;
    _switchStarted = null;
    final took = began == null
        ? ''
        : ' after ${DateTime.now().difference(began).inMilliseconds} ms';
    debugPrint('DisplayMatch: the TV finished switching$took');
  }

  static bool _statusLogged = false;

  static Future<void> _logStatusOnce(StorageService storage) async {
    if (!isAppleTv || _statusLogged) return;
    _statusLogged = true;
    try {
      final s = await _channel.invokeMapMethod<String, Object?>('status');
      debugPrint('DisplayMatch: tvOS Match Content '
          '${s?['enabled'] == true ? 'on' : 'off'} (supported '
          '${s?['supported']}), Afterglow TV Match frame rate '
          '${storage.getMatchFrameRate() ? 'on' : 'off'}, 50/60 only '
          '${storage.getMatch5060Only()}');
    } catch (e) {
      debugPrint('DisplayMatch: status failed ($e)');
    }
  }

  static Future<void> settled({
    DateTime? maybeFrom,
    Duration startWait = const Duration(milliseconds: 1200),
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final began = DateTime.now();
    while (DateTime.now().difference(began) < timeout) {
      var from = _lastAsk;
      if (maybeFrom != null && (from == null || maybeFrom.isAfter(from))) {
        from = maybeFrom;
      }
      final mayStart =
          from != null && DateTime.now().difference(from) < startWait;
      if (!_switching && !mayStart) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  @visibleForTesting
  static void debugSetSwitch({bool? switching, DateTime? lastAsk}) {
    if (switching != null) _switching = switching;
    _lastAsk = lastAsk;
  }

  static Future<void> start(
      StorageService storage, Player player, bool Function() isCurrent) async {
    unawaited(_logStatusOnce(storage));
    if (!enabled(storage)) return;
    _listen();
    _pendingReset?.cancel();
    _pendingReset = null;
    final generation = ++_generation;
    final native = player.platform;
    if (native is! NativePlayer) return;
    Future<String> read(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final started = DateTime.now();
    final video = await detect(read,
        () => isCurrent() && generation == _generation && enabled(storage));
    if (video == null) return;
    final wanted = refreshFor(video.fps, only5060: storage.getMatch5060Only());
    final took = DateTime.now().difference(started).inMilliseconds;
    if (wanted == null) {
      debugPrint('DisplayMatch: video ${video.width}x${video.height} '
          '${video.fps.toStringAsFixed(3)} fps after $took ms -> kept');
      return;
    }

    final plane = AppleTvVideoPlane.available;
    final range =
        plane ? dynamicRangeOf(await read('video-params/gamma')) : 'sdr';
    final codec = await read('current-tracks/video/codec');
    if (!isCurrent() || generation != _generation) return;
    final key = '${wanted.toStringAsFixed(3)}/$range';
    final step = AppLog.step('DisplayMatch: asked the TV for '
        '${wanted.toStringAsFixed(3)} Hz $range (video ${video.width}x${video.height} '
        '${video.fps.toStringAsFixed(3)} fps)');
    Timer(const Duration(seconds: 8), () => AppLog.stepDone(step));

    final hold = key == _askedKey
        ? null
        : await AppleTvVideoPlane.holdForModeSwitch(player);
    String? answer;
    try {
      answer = await _channel.invokeMethod<String>('match', {
        'fps': wanted,
        'width': video.width,
        'height': video.height,
        'range': range,
        'codec': codec,
      });
    } catch (e) {
      answer = 'failed ($e)';
    }
    if (answer != null && answer.startsWith('asked')) {
      _asked = wanted;
      _askedKey = key;
      _lastAsk = DateTime.now();
    }
    if (hold != null) {
      unawaited(() async {
        await settled();

        await Future<void>.delayed(const Duration(milliseconds: 250));
        await hold();
      }());
    }
    debugPrint('DisplayMatch: video ${video.width}x${video.height} '
        '${video.fps.toStringAsFixed(3)} fps $range after $took ms -> '
        '${wanted.toStringAsFixed(3)} Hz: $answer');
  }

  static Future<void> logAudio(Player player, bool Function() isCurrent) async {
    if (!isAppleTv) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    Future<String> read(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final started = DateTime.now();
    while (DateTime.now().difference(started) < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!isCurrent()) return;
      final out = await read('audio-out-params/channel-count');
      if (out.isEmpty) continue;
      final ao = await read('current-ao');
      final codec = await read('audio-codec-name');
      final inCh = await read('audio-params/channel-count');
      final outFormat = await read('audio-out-params/format');
      debugPrint('AppleTvAudio: ao=$ao in=${inCh}ch $codec '
          'out=${out}ch $outFormat');
      return;
    }
  }

  static void reset({bool now = false}) {
    if (!isAppleTv || _asked == null) return;
    _pendingReset?.cancel();
    if (now) {
      _doReset();
    } else {
      _pendingReset = Timer(resetDelay, _doReset);
    }
  }

  static void _doReset() {
    _pendingReset = null;
    if (_asked == null) return;
    _asked = null;
    _askedKey = null;
    _lastAsk = DateTime.now();
    ++_generation;
    unawaited(() async {

      final hold = await AppleTvVideoPlane.holdAttachedForModeSwitch();
      _lastAsk = DateTime.now();
      try {
        await _channel.invokeMethod<void>('reset');
        debugPrint('DisplayMatch: back to the TV\'s mode');
      } catch (_) {}
      if (hold != null) {
        await settled();
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await hold();
      }
    }());
  }

  @visibleForTesting
  static Future<({int width, int height, double fps})?> detect(
    MpvPropertyReader read,
    bool Function() isCurrent, {
    Duration poll = const Duration(milliseconds: 150),
    Duration openWait = const Duration(seconds: 20),
    Duration measureWait = const Duration(seconds: 4),
  }) async {
    final opened = DateTime.now();
    DateTime? pictureAt;
    while (true) {
      await Future<void>.delayed(poll);
      if (!isCurrent()) return null;
      final now = DateTime.now();
      final width = int.tryParse(await read('video-params/w')) ?? 0;
      final height = int.tryParse(await read('video-params/h')) ?? 0;
      if (width <= 0 || height <= 0) {
        if (now.difference(opened) > openWait) return null;
        continue;
      }
      pictureAt ??= now;
      final declared = double.tryParse(await read('container-fps'));
      if (declared != null && snap(declared) != null) {
        return (width: width, height: height, fps: declared);
      }

      if (now.difference(pictureAt) >= const Duration(milliseconds: 1500)) {
        final measured = double.tryParse(await read('estimated-vf-fps'));
        if (measured != null && snap(measured) != null) {
          return (width: width, height: height, fps: measured);
        }
      }
      if (now.difference(pictureAt) > measureWait) return null;
    }
  }

  static const standardRates = [
    23.976,
    24.0,
    25.0,
    29.97,
    30.0,
    50.0,
    59.94,
    60.0
  ];

  static double? snap(double fps) {
    if (fps <= 0 || fps.isNaN) return null;
    var best = standardRates.first;
    for (final r in standardRates) {
      if ((r - fps).abs() < (best - fps).abs()) best = r;
    }
    return (best - fps).abs() <= 1.0 ? best : null;
  }

  static double? refreshFor(double fps, {required bool only5060}) {
    final video = snap(fps);
    if (video == null) return null;
    if (video == 25.0 || video == 50.0) return 50.0;
    if (video == 29.97 || video == 59.94) return 59.94;
    if (video == 30.0 || video == 60.0) return 60.0;
    return only5060 ? null : video;
  }
}
