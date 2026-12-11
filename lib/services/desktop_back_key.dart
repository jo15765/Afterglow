import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class DesktopBackKey {
  DesktopBackKey._();

  static GlobalKey<NavigatorState>? _navigator;

  static void install(GlobalKey<NavigatorState> navigator) {
    if (_navigator != null) return;
    _navigator = navigator;
    FocusManager.instance.addLateKeyEventHandler(handle);
  }

  @visibleForTesting
  static KeyEventResult handle(KeyEvent event) {
    final key = event.logicalKey;
    final backspace = key == LogicalKeyboardKey.backspace;
    if (key != LogicalKeyboardKey.escape && !backspace) {
      return KeyEventResult.ignored;
    }

    if (backspace && _inTextField()) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      final nav = _navigator?.currentState;
      if (nav != null) unawaited(nav.maybePop());
    }
    return KeyEventResult.handled;
  }

  static bool _inTextField() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context.widget is EditableText) return true;
    return context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @visibleForTesting
  static void reset() {
    if (_navigator == null) return;
    FocusManager.instance.removeLateKeyEventHandler(handle);
    _navigator = null;
  }
}
