import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tvos/flutter_tvos.dart';

import '../utils/desktop_platform.dart';

class AppleTvRemote {
  AppleTvRemote._();

  static const low = 'low';
  static const normal = 'normal';
  static const high = 'high';
  static const levels = [low, normal, high];

  static TvRemoteConfig configFor(String level) => switch (level) {
        low => const TvRemoteConfig(
            shortSwipeThreshold: 0.65,
            fastSwipeThreshold: 0.85,
            dpadDeadZone: 0.65,
            continuousSwipeMoveThreshold: 8,
            keyRepeatInitialDelay: Duration(milliseconds: 550),
            keyRepeatInterval: Duration(milliseconds: 110),
          ),
        high => const TvRemoteConfig(),
        _ => const TvRemoteConfig(
            shortSwipeThreshold: 0.5,
            fastSwipeThreshold: 0.7,
            dpadDeadZone: 0.55,
            continuousSwipeMoveThreshold: 6,
            keyRepeatInitialDelay: Duration(milliseconds: 500),
            keyRepeatInterval: Duration(milliseconds: 90),
          ),
      };

  static String levelOf(String? saved) =>
      levels.contains(saved) ? saved! : normal;

  static void apply(String? level) {
    if (!isAppleTv) return;
    final remote = TvRemoteController.instance;
    remote.config = configFor(levelOf(level));
    remote.init();
    if (!_guarding) {
      _guarding = true;
      FocusManager.instance.addEarlyKeyEventHandler((e) {
        noteButton(e);
        return clickSlide(e) ? KeyEventResult.handled : KeyEventResult.ignored;
      });
    }
  }

  static bool _guarding = false;

  static final _quiet = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
  };

  static void noteButton(KeyEvent event) {
    if (event is! KeyDownEvent || _quiet.contains(event.logicalKey)) return;
    final focus = FocusManager.instance.primaryFocus;
    debugPrint(
        'RemoteKey: ${event.logicalKey.debugName ?? event.logicalKey.keyLabel} '
        '(focus ${focus?.context?.widget.runtimeType ?? 'none'})');
  }

  static const afterClick = Duration(milliseconds: 250);
  static const _beforeClick = Duration(milliseconds: 150);
  static final _arrows = <LogicalKeyboardKey>{
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
  };
  static bool _okDown = false;
  static DateTime? _okUpAt;
  static DateTime? _arrowAt;
  static LogicalKeyboardKey? _arrowKey;
  static final Set<PhysicalKeyboardKey> _dropping = {};
  static int _dropped = 0;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetClickSlide() {
    _okDown = false;
    _okUpAt = _arrowAt = null;
    _arrowKey = null;
    _dropping.clear();
    _dropped = 0;
  }

  @visibleForTesting
  static bool clickSlide(KeyEvent event) {
    final key = event.logicalKey;
    final now = clock();
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (event is KeyDownEvent) {
        _okDown = true;
        final at = _arrowAt;
        if (at != null && now.difference(at) < _beforeClick) {
          debugPrint('TouchSurface: ${_arrowKey?.keyLabel} '
              '${now.difference(at).inMilliseconds} ms before OK (focus may '
              'have moved with it)');
        }
      } else if (event is KeyUpEvent) {
        _okDown = false;
        _okUpAt = now;
      }
      return false;
    }
    if (!_arrows.contains(key)) return false;

    if (_dropping.contains(event.physicalKey)) {
      if (event is KeyUpEvent) _dropping.remove(event.physicalKey);
      return true;
    }
    final upAt = _okUpAt;
    final justClicked = upAt != null && now.difference(upAt) < afterClick;
    if (event is KeyDownEvent && (_okDown || justClicked)) {
      _dropping.add(event.physicalKey);
      _dropped++;
      if (_dropped <= 5 || _dropped % 20 == 0) {
        debugPrint('TouchSurface: dropped ${key.keyLabel} '
            '${_okDown ? 'while OK was held' : '${now.difference(upAt!).inMilliseconds} ms after OK'}'
            ' ($_dropped so far)');
      }
      return true;
    }
    if (event is KeyDownEvent) {
      _arrowAt = now;
      _arrowKey = key;
    }
    return false;
  }
}
