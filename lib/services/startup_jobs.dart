// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'startup_quiet.dart';

class StartupJobs {
  StartupJobs._();

  static const settleAfter = Duration(minutes: 3);

  static const remoteIdle = Duration(milliseconds: 1500);

  static const maxWaitForRemote = Duration(seconds: 20);

  static const maxTurn = Duration(seconds: 90);

  static final ValueNotifier<bool> settled = ValueNotifier(false);

  static bool sportsAsked = false;

  static bool _began = false;
  static final Stopwatch _sinceUi = Stopwatch();
  static Future<void>? _tail;
  static Timer? _settle;
  static Timer? _inUse;
  static final List<Completer<void>> _waitingForRemote = [];
  static final List<String> _ran = [];

  static bool get launching => _began && !settled.value;

  static void preloadBehindUi({
    required Future<void> Function() guide,
    required Future<void> Function() preload,
  }) {
    unawaited(StartupQuiet.after(const Duration(seconds: 2)).then((_) async {
      await guide().timeout(const Duration(seconds: 30)).catchError((_) {});
      await run('preload', preload);
    }));
  }

  static void begin() {
    if (_began) return;
    _began = true;
    _sinceUi.start();
    HardwareKeyboard.instance.addHandler(_noteKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_notePointer);
    _settle = Timer(settleAfter, () => unawaited(_finish()));
  }

  static Future<void> run(String name, Future<void> Function() job) async {
    final previous = _tail;
    final turn = Completer<void>();
    _tail = turn.future;
    Timer? cap;
    try {
      if (previous != null) await previous;
      await whenRemoteRests();
      final at = _sinceUi.elapsed.inSeconds;
      final clock = Stopwatch()..start();
      cap = Timer(maxTurn, () {
        if (turn.isCompleted) return;
        debugPrint('StartupJobs: $name still running after '
            '${maxTurn.inSeconds} s, the next one goes');
        turn.complete();
      });
      var failed = '';
      try {
        await job();
      } catch (e) {
        failed = ' failed: $e';
      }
      final line = '$name +${at}s ${clock.elapsedMilliseconds}ms';
      _ran.add(line);
      debugPrint('StartupJobs: $line$failed');
    } finally {
      cap?.cancel();
      if (!turn.isCompleted) turn.complete();
      if (identical(_tail, turn.future)) _tail = null;
    }
  }

  static Future<void> whenRemoteRests({Duration max = maxWaitForRemote}) async {
    if (_inUse == null) return;
    final rest = Completer<void>();
    _waitingForRemote.add(rest);
    final cap = Timer(max, () {
      if (!rest.isCompleted) rest.complete();
    });
    await rest.future;
    cap.cancel();
    _waitingForRemote.remove(rest);
  }

  static bool _noteKey(KeyEvent event) {
    _noteInput();
    return false;
  }

  static void _notePointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerMoveEvent) _noteInput();
  }

  static void _noteInput() {
    _inUse?.cancel();
    _inUse = Timer(remoteIdle, _rested);
  }

  static void _rested() {
    _inUse = null;
    for (final w in List.of(_waitingForRemote)) {
      if (!w.isCompleted) w.complete();
    }
  }

  static Future<void> _finish() async {

    final previous = _tail;
    if (previous != null) await previous;
    debugPrint('StartupJobs: launch settled · ${_ran.join(', ')}');
    _stopListening();
    settled.value = true;
  }

  static void _stopListening() {
    HardwareKeyboard.instance.removeHandler(_noteKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_notePointer);
    _inUse?.cancel();
    _rested();
  }

  @visibleForTesting
  static void reset() {
    if (_began && !settled.value) _stopListening();
    _settle?.cancel();
    _settle = null;
    _began = false;
    _sinceUi
      ..stop()
      ..reset();
    _tail = null;
    _inUse?.cancel();
    _inUse = null;
    _waitingForRemote.clear();
    _ran.clear();
    sportsAsked = false;
    settled.value = false;
  }

  @visibleForTesting
  static List<String> get ran => List.unmodifiable(_ran);
}
