import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Swallows the rest of a held key's press (its repeats and its release)
/// before any focused widget sees them, once a hold already acted on it.
///
/// The player's arrow holds (Settings > Backup & devices > Remote) run
/// their action while the arrow is still down. Hold Left = Back to the
/// guide closed the player, and the arrow's repeats then went to the
/// guide: each one a programme further back, hours into catch-up by the
/// release, and the guide only drew once the repeats stopped (owner,
/// 2026-11-24). A drawer or a sheet opened by a hold took the repeats the
/// same way.
///
/// An early focus handler, not a HardwareKeyboard one: a HardwareKeyboard
/// handler can't keep a key from the focused widget (NOTES.md §10).
/// HardwareKeyboard handlers still see the release (the player's own
/// hold watcher ends the hold on it).
///
/// Some remotes repeat a held key as new presses (Android gets a press with
/// no release between, and Flutter makes a release up before each one: a
/// `synthesized` key-up) or as press, release, press...: a press within
/// [repeatGap] of a release is still the same press. Each of those presses
/// got through once the hold had acted (V-Musik's holds, owner's Fire
/// Stick, 2026-12-05).
class HeldKeySwallow {
  HeldKeySwallow._();

  /// A release followed this soon by a press of the same key is the remote
  /// repeating it, not the viewer pressing again (a quick double press
  /// pauses longer between).
  static const repeatGap = Duration(milliseconds: 90);

  static final _held = <LogicalKeyboardKey>{};

  /// Keys released while swallowed: a press before their timer ends is
  /// still the same press.
  static final _released = <LogicalKeyboardKey, Timer>{};
  static bool _registered = false;
  static Timer? _safety;

  /// Starts swallowing [key] until its release; nothing if it isn't held.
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

  /// A release can be lost (focus or window change): never keep swallowing
  /// an arrow for good. A key still sending its repeats isn't lost.
  static void _keepSafety() {
    _safety?.cancel();
    _safety = Timer(const Duration(seconds: 5), _stop);
  }

  static KeyEventResult _handle(KeyEvent event) {
    final key = event.logicalKey;
    if (!_held.contains(key)) return KeyEventResult.ignored;
    if (event is KeyDownEvent && !(_released[key]?.isActive ?? false)) {
      // A new press, not the remote's: the viewer's own.
      _drop(key);
      return KeyEventResult.ignored;
    }
    _released.remove(key)?.cancel();
    if (event is KeyUpEvent) {
      // The release ends the press, unless the remote presses again at once.
      _released[key] = Timer(repeatGap, () => _drop(key));
      // Every key let go: those timers end it, no release left to lose.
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

  /// Tests: whether a press is being swallowed.
  static bool get active => _registered;
}
