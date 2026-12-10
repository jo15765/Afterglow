// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// When the viewer last pressed a key or touched the screen, for the whole
/// run (StartupJobs only listens during the launch). One-time heavy work
/// (Search's index builds) waits for the remote to rest: the guide's title
/// index, built while the owner used Search, held guide reads 10.8 s
/// (LOG-EV8DPH, 2026-12-08). Watching something counts as resting.
class UserActivity {
  UserActivity._();

  static bool _listening = false;
  static DateTime? _last;

  /// Starts listening (once the UI is up).
  static void begin() {
    if (_listening) return;
    _listening = true;
    HardwareKeyboard.instance.addHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
  }

  static bool _key(KeyEvent event) {
    _last = DateTime.now();
    return false;
  }

  static void _pointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerMoveEvent) {
      _last = DateTime.now();
    }
  }

  /// Something the keys above don't see: an on-screen keyboard takes the
  /// remote for itself, only the typed text reaches the app.
  static void note() => _last = DateTime.now();

  /// Whether a one-time build still waits after [waits] tries: while the
  /// remote is in use, but not for ever.
  static bool holdBuild(int waits) =>
      waits < maxBuildWaits && !restedFor(buildQuiet);

  /// 30 s apart: half an hour.
  static const maxBuildWaits = 60;

  /// No key or touch for [quiet] (true before [begin] and in tests).
  static bool restedFor(Duration quiet) {
    final last = _last;
    return last == null || DateTime.now().difference(last) >= quiet;
  }

  /// How long one-time builds wait for the remote to rest.
  static const buildQuiet = Duration(seconds: 30);

  @visibleForTesting
  static void debugNote(DateTime? at) => _last = at;
}
