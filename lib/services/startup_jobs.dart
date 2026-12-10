// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'startup_quiet.dart';

/// The heavy work of the first minutes after launch, one job at a time, and
/// not while the remote is being used. On the owner's Fire Stick (1238,
/// LOG-63BD76) the catalog pre-load, a live list refresh, the sports channel
/// match, the launcher's index and the search indexes all started within a
/// minute and fought over the two databases: a category took 11 s, the guide
/// title scan 39 s, and Home's first frames stuttered.
///
/// Each caller keeps its own delay, then asks for a turn ([run]); turns go in
/// the order asked. Send log: `StartupJobs:` one line per job (when it
/// started after the UI showed, how long it took) and the whole list once
/// the launch has settled ([settleAfter]).
class StartupJobs {
  StartupJobs._();

  /// After this long (and once the jobs waiting by then are done) the launch
  /// is over: work that only waited for it may run ([settled]).
  static const settleAfter = Duration(minutes: 3);

  /// A key or a touch this recent: the remote is in use, no job starts.
  static const remoteIdle = Duration(milliseconds: 1500);

  /// A job never waits longer than this for the remote to rest.
  static const maxWaitForRemote = Duration(seconds: 20);

  /// A job still running after this no longer holds the others back (a
  /// download from a server that stopped answering).
  static const maxTurn = Duration(seconds: 90);

  /// True once the launch has settled.
  static final ValueNotifier<bool> settled = ValueNotifier(false);

  /// Home asked for its games' channels before the launch settled (the
  /// remote rested on a game, or OK): every later load matches at once.
  static bool sportsAsked = false;

  static bool _began = false;
  static final Stopwatch _sinceUi = Stopwatch();
  static Future<void>? _tail;
  static Timer? _settle;
  static Timer? _inUse;
  static final List<Completer<void>> _waitingForRemote = [];
  static final List<String> _ran = [];

  /// The UI is up and the launch isn't over yet. False before [begin] (and in
  /// tests that never call it): nothing waits then.
  static bool get launching => _began && !settled.value;

  /// The launch's catalog pre-load with Fast startup: after the quiet period
  /// and the guide's first read (30 s at most), in its own turn. Nothing to
  /// await: the splash never waits for it, nor for the guide.
  static void preloadBehindUi({
    required Future<void> Function() guide,
    required Future<void> Function() preload,
  }) {
    unawaited(StartupQuiet.after(const Duration(seconds: 2)).then((_) async {
      await guide().timeout(const Duration(seconds: 30)).catchError((_) {});
      await run('preload', preload);
    }));
  }

  /// The real UI is on screen.
  static void begin() {
    if (_began) return;
    _began = true;
    _sinceUi.start();
    HardwareKeyboard.instance.addHandler(_noteKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_notePointer);
    _settle = Timer(settleAfter, () => unawaited(_finish()));
  }

  /// Runs [job] when the jobs asked before it are done and the remote rests.
  /// A failure is logged, never thrown.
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

  /// Returns at once when the remote is resting (or the launch is over), else
  /// when it has rested for [remoteIdle], [max] at the latest.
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
    // Behind whatever is waiting for a turn.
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
