// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../widgets/hold_to_activate.dart' show isActivateKey;

class HeldOkRepeat {
  HeldOkRepeat({
    HardwareKeyboard? keyboard,
    bool Function(KeyMessage message)? dispatch,
    this.initialDelay = const Duration(milliseconds: 500),
    this.interval = const Duration(milliseconds: 50),
  })  : _keyboard = keyboard ?? HardwareKeyboard.instance,
        _dispatch = dispatch ?? _toFocusTree;

  final Duration initialDelay;

  final Duration interval;

  final HardwareKeyboard _keyboard;
  final bool Function(KeyMessage message) _dispatch;

  static HeldOkRepeat? _installed;

  static void install() {
    _installed ??= HeldOkRepeat()..attach();
  }

  KeyDownEvent? _held;
  Timer? _timer;
  int _lastTick = 0;
  bool _sending = false;

  void attach() => _keyboard.addHandler(_onKey);

  void detach() {
    _stop();
    _keyboard.removeHandler(_onKey);
  }

  static bool _toFocusTree(KeyMessage message) =>
      ServicesBinding.instance.keyEventManager.keyMessageHandler
          ?.call(message) ??
      false;

  bool _onKey(KeyEvent event) {
    if (_sending) return false;
    final held = _held;
    if (event is KeyDownEvent) {

      _stop();
      if (isActivateKey(event.logicalKey)) _start(event);
    } else if (held != null && event.physicalKey == held.physicalKey) {

      _stop();
    }
    return false;
  }

  void _start(KeyDownEvent event) {
    _held = event;
    _lastTick = 0;
    _timer = Timer.periodic(interval, _onTick);
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _held = null;
  }

  void _onTick(Timer timer) {
    final held = _held;
    final onTime = timer.tick == _lastTick + 1;
    _lastTick = timer.tick;
    if (held == null || !onTime || interval * timer.tick < initialDelay) {
      return;
    }

    if (_keyboard.lookUpLayout(held.physicalKey) != held.logicalKey) {
      _stop();
      return;
    }
    final repeat = KeyRepeatEvent(
      physicalKey: held.physicalKey,
      logicalKey: held.logicalKey,
      timeStamp: held.timeStamp + interval * timer.tick,
    );
    _sending = true;
    try {
      _keyboard.handleKeyEvent(repeat);
      _dispatch(KeyMessage(<KeyEvent>[repeat], null));
    } finally {
      _sending = false;
    }
  }

  @visibleForTesting
  bool get repeating => _timer != null;
}
