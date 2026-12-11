import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import 'subtitle_tracks.dart';
import 'vod_buffering.dart';

@immutable
class TimeshiftState {
  const TimeshiftState({
    required this.on,
    this.behind = Duration.zero,
    this.available = Duration.zero,
    this.window = Duration.zero,
    this.memoryOnly = false,
    this.note,
    this.ownDelay = Duration.zero,
    this.wentBack,
  });

  factory TimeshiftState.fromMap(Map<Object?, Object?> m) {
    Duration ms(String k) =>
        Duration(milliseconds: (m[k] as num?)?.toInt() ?? 0);
    return TimeshiftState(
      on: m['on'] == true,
      behind: ms('behindMs'),
      available: ms('availableMs'),
      window: ms('windowMs'),
      memoryOnly: m['memory'] == true,
      note: m['note'] as String?,
    );
  }

  final bool on;

  final Duration behind;

  final Duration available;

  final Duration window;
  final bool memoryOnly;
  final String? note;

  final Duration ownDelay;

  final bool? wentBack;

  TimeshiftState tracked(Duration ownDelay, {required bool wentBack}) =>
      TimeshiftState(
        on: on,
        behind: behind,
        available: available,
        window: window,
        memoryOnly: memoryOnly,
        note: note,
        ownDelay: ownDelay,
        wentBack: wentBack,
      );

  Duration get away {
    final d = behind - ownDelay;
    return d.isNegative ? Duration.zero : d;
  }

  Duration get reach {
    final d = available - ownDelay;
    return d.isNegative ? Duration.zero : d;
  }

  bool get atLive => wentBack == null ? away <= liveEdge : !wentBack!;

  static Duration get liveEdge => Duration(
      milliseconds: 6000 +
          (VodBuffering.liveBufferMs > 0 ? VodBuffering.liveBufferMs : 0));

  @override
  bool operator ==(Object other) =>
      other is TimeshiftState &&
      other.on == on &&
      other.behind.inSeconds == behind.inSeconds &&
      other.available.inSeconds == available.inSeconds &&
      other.ownDelay.inSeconds == ownDelay.inSeconds &&
      other.wentBack == wentBack &&
      other.memoryOnly == memoryOnly;

  @override
  int get hashCode => Object.hash(on, behind.inSeconds, available.inSeconds,
      ownDelay.inSeconds, wentBack, memoryOnly);
}

class LiveTimeshift {
  LiveTimeshift._();

  static const _stats = MethodChannel('vespertv/stats');

  static const choices = [0, 10, 30, 60];
  static const defaultMinutes = 30;

  static int minutes = defaultMinutes;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> arm(VideoPlayerHdrController c,
      {bool tile = false}) async {
    if (!supported) return 'not on this device';
    try {
      final r = await _stats.invokeMapMethod<Object?, Object?>('setTimeshift', {
        'playerId': SubtitleTracks.playerIdOf(c),
        'on': minutes > 0,
        'minutes': minutes,
        if (tile) 'tile': true,
      });
      if (r == null) return 'no answer';
      return r['on'] == true ? null : (r['reason'] as String? ?? 'off');
    } on MissingPluginException {
      return 'not in this player';
    } on PlatformException catch (e) {
      return e.code;
    }
  }

  static Future<void> switchOff(VideoPlayerHdrController c) async {
    if (!supported) return;
    try {
      await _stats.invokeMapMethod<Object?, Object?>('setTimeshift', {
        'playerId': SubtitleTracks.playerIdOf(c),
        'on': false,
        'minutes': 0,
      });
    } on MissingPluginException {

    } on PlatformException {

    }
  }

  static Future<TimeshiftState?> state(VideoPlayerHdrController c) async {
    if (!supported) return null;
    try {
      final r = await _stats.invokeMapMethod<Object?, Object?>(
          'timeshiftState', {'playerId': SubtitleTracks.playerIdOf(c)});
      return r == null ? null : TimeshiftState.fromMap(r);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<TimeshiftState?> jump(
      VideoPlayerHdrController c, Duration delta) async {
    if (!supported) return null;
    try {
      final r =
          await _stats.invokeMapMethod<Object?, Object?>('timeshiftJump', {
        'playerId': SubtitleTracks.playerIdOf(c),
        'deltaMs': delta.inMilliseconds,
      });
      return r == null ? null : TimeshiftState.fromMap(r);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static String behindLabel(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '−$h:${m.toString().padLeft(2, '0')}:$sec' : '−$m:$sec';
  }
}
