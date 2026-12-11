import 'dart:async';

import 'package:flutter/services.dart';

class BackPressSwallow {
  BackPressSwallow._();

  static final backKeys = {
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.browserBack,
  };

  static final _held = <LogicalKeyboardKey>{};
  static bool _registered = false;
  static Timer? _safety;

  static void restOfPress() {
    final keyboard = HardwareKeyboard.instance;
    final held = keyboard.logicalKeysPressed.where(backKeys.contains);
    if (held.isEmpty) return;
    _held.addAll(held);
    if (!_registered) {
      keyboard.addHandler(_handle);
      _registered = true;
    }

    _safety?.cancel();
    _safety = Timer(const Duration(seconds: 5), _stop);
  }

  static bool _handle(KeyEvent event) {
    if (!_held.contains(event.logicalKey)) return false;
    if (event is KeyRepeatEvent) return true;
    _held.remove(event.logicalKey);
    if (_held.isEmpty) _stop();

    return event is KeyUpEvent;
  }

  static void _stop() {
    _held.clear();
    _safety?.cancel();
    _safety = null;
    if (_registered) {
      HardwareKeyboard.instance.removeHandler(_handle);
      _registered = false;
    }
  }

  static bool get active => _registered;
}
