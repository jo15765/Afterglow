// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

/// The player's Sleep timer (owner, 2026-12-04, from Nuvio One's list):
/// playback stops after a number of minutes or when the programme on now
/// ends, so a viewer who falls asleep doesn't keep the stream (and the
/// provider's connection) running all night. Then the TV's own screen saver
/// and standby take over.
///
/// One for the whole app: it keeps counting through channel changes and
/// when full screen goes back to the guide's preview; Off in the picker ends
/// it. A minute before the end [warning] turns on: the app asks "Still
/// watching?" (keep watching adds [extendBy]); no answer = playback stops.
class SleepTimer {
  SleepTimer._();

  static final SleepTimer instance = SleepTimer._();

  /// The minutes the picker offers.
  static const choices = [15, 30, 45, 60, 90, 120];

  /// "Keep watching" in the last minute.
  static const extendBy = Duration(minutes: 30);

  /// How long before the end the app asks.
  static const warnBefore = Duration(minutes: 1);

  /// When playback stops; null = off.
  final ValueNotifier<DateTime?> endsAt = ValueNotifier(null);

  /// Minutes left, rounded up (shown on the player's tile); null = off.
  /// Updated every 15 seconds while on.
  final ValueNotifier<int?> minutesLeft = ValueNotifier(null);

  /// The last minute: the app asks whether the viewer is still watching.
  final ValueNotifier<bool> warning = ValueNotifier(false);

  /// What the timer was set to: minutes, or [untilProgrammeEnd].
  String? choice;

  /// [choice] when it was set to the end of the programme on now.
  static const untilProgrammeEnd = 'programme';

  /// Runs when the time is up (main.dart: closes the player and stops
  /// playback on both players).
  Future<void> Function()? onExpire;

  Timer? _end;
  Timer? _warn;
  Timer? _tick;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  bool get on => endsAt.value != null;

  /// Stops playback [after] from now ([label]: what the picker shows as
  /// picked). Replaces a timer already running.
  void start(Duration after, {String? label}) =>
      _arm(now().add(after), label ?? '${after.inMinutes}');

  /// Stops playback at [at] (the end of the programme on now).
  void startUntil(DateTime at, {String label = untilProgrammeEnd}) =>
      _arm(at, label);

  void _arm(DateTime at, String label) {
    _clearTimers();
    choice = label;
    endsAt.value = at;
    warning.value = false;
    final left = at.difference(now());
    debugPrint('SleepTimer: playback stops in ${left.inMinutes} min '
        '($label)');
    if (left <= Duration.zero) {
      unawaited(_expire());
      return;
    }
    _end = Timer(left, () => unawaited(_expire()));
    final warnIn = left - warnBefore;
    if (warnIn > Duration.zero) {
      _warn = Timer(warnIn, () => warning.value = true);
    } else {
      warning.value = true;
    }
    _updateLeft();
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => _updateLeft());
  }

  /// The viewer is still watching: [by] more from now.
  void extend([Duration by = extendBy]) {
    final label = choice;
    debugPrint('SleepTimer: still watching, ${by.inMinutes} min more');
    _arm(now().add(by), label ?? '${by.inMinutes}');
  }

  /// Off (the picker, or playback stopped by the time).
  void cancel() {
    if (!on) return;
    debugPrint('SleepTimer: off');
    _reset();
  }

  void _reset() {
    _clearTimers();
    choice = null;
    endsAt.value = null;
    minutesLeft.value = null;
    warning.value = false;
  }

  void _clearTimers() {
    _end?.cancel();
    _warn?.cancel();
    _tick?.cancel();
    _end = _warn = _tick = null;
  }

  void _updateLeft() {
    final at = endsAt.value;
    if (at == null) {
      minutesLeft.value = null;
      return;
    }
    final seconds = at.difference(now()).inSeconds;
    minutesLeft.value = seconds <= 0 ? 0 : (seconds + 59) ~/ 60;
  }

  Future<void> _expire() async {
    debugPrint('SleepTimer: time is up, playback stops');
    _reset();
    try {
      await onExpire?.call();
    } catch (e) {
      debugPrint('SleepTimer: stopping failed: $e');
    }
  }

  /// Tests: back to off without running [onExpire].
  @visibleForTesting
  void debugReset() {
    _reset();
    onExpire = null;
    now = DateTime.now;
  }
}
