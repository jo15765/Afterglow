// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

class UserActivity {
  UserActivity._();

  static bool _listening = false;
  static DateTime? _last;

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

  static void note() => _last = DateTime.now();

  static bool holdBuild(int waits) =>
      waits < maxBuildWaits && !restedFor(buildQuiet);

  static const maxBuildWaits = 60;

  static bool restedFor(Duration quiet) {
    final last = _last;
    return last == null || DateTime.now().difference(last) >= quiet;
  }

  static const buildQuiet = Duration(seconds: 30);

  @visibleForTesting
  static void debugNote(DateTime? at) => _last = at;
}
