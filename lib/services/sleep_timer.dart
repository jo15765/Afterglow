// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

class SleepTimer {
  SleepTimer._();

  static final SleepTimer instance = SleepTimer._();

  static const choices = [15, 30, 45, 60, 90, 120];

  static const extendBy = Duration(minutes: 30);

  static const warnBefore = Duration(minutes: 1);

  final ValueNotifier<DateTime?> endsAt = ValueNotifier(null);

  final ValueNotifier<int?> minutesLeft = ValueNotifier(null);

  final ValueNotifier<bool> warning = ValueNotifier(false);

  String? choice;

  static const untilProgrammeEnd = 'programme';

  Future<void> Function()? onExpire;

  Timer? _end;
  Timer? _warn;
  Timer? _tick;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  bool get on => endsAt.value != null;

  void start(Duration after, {String? label}) =>
      _arm(now().add(after), label ?? '${after.inMinutes}');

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

  void extend([Duration by = extendBy]) {
    final label = choice;
    debugPrint('SleepTimer: still watching, ${by.inMinutes} min more');
    _arm(now().add(by), label ?? '${by.inMinutes}');
  }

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

  @visibleForTesting
  void debugReset() {
    _reset();
    onExpire = null;
    now = DateTime.now;
  }
}
