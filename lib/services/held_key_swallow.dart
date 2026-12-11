import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class HeldKeySwallow {
  HeldKeySwallow._();

  static const repeatGap = Duration(milliseconds: 90);

  static final _held = <LogicalKeyboardKey>{};

  static final _released = <LogicalKeyboardKey, Timer>{};
  static bool _registered = false;
  static Timer? _safety;

  static void restOfPress(LogicalKeyboardKey key) {
    if (!HardwareKeyboard.instance.logicalKeysPressed.contains(key)) return;
    _held.add(key);
    _released.remove(key)?.cancel();
    if (!_registered) {
      FocusManager.instance.addEarlyKeyEventHandler(_handle);
      _registered = true;
    }
    _keepSafety();
  }

  static void _keepSafety() {
    _safety?.cancel();
    _safety = Timer(const Duration(seconds: 5), _stop);
  }

  static KeyEventResult _handle(KeyEvent event) {
    final key = event.logicalKey;
    if (!_held.contains(key)) return KeyEventResult.ignored;
    if (event is KeyDownEvent && !(_released[key]?.isActive ?? false)) {

      _drop(key);
      return KeyEventResult.ignored;
    }
    _released.remove(key)?.cancel();
    if (event is KeyUpEvent) {

      _released[key] = Timer(repeatGap, () => _drop(key));

      if (_held.every(_released.containsKey)) {
        _safety?.cancel();
        _safety = null;
      }
    } else {
      _keepSafety();
    }
    return KeyEventResult.handled;
  }

  static void _drop(LogicalKeyboardKey key) {
    _held.remove(key);
    _released.remove(key)?.cancel();
    if (_held.isEmpty) _stop();
  }

  static void _stop() {
    _held.clear();
    for (final timer in _released.values) {
      timer.cancel();
    }
    _released.clear();
    _safety?.cancel();
    _safety = null;
    if (_registered) {
      FocusManager.instance.removeEarlyKeyEventHandler(_handle);
      _registered = false;
    }
  }

  static bool get active => _registered;
}
