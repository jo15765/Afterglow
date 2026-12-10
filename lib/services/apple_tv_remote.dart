import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tvos/flutter_tvos.dart';

import '../utils/desktop_platform.dart';

/// How the Siri Remote's touch surface turns into arrow keys on Apple TV.
///
/// The flutter-tvos engine makes the arrows itself; its stock thresholds
/// (one arrow per 0.3 of the pad, auto-repeat after 3 small moves) moved
/// focus at the lightest touch (Discord, itSoTek on an Apple TV 4K 3rd gen,
/// 2026-11-21: "I barely touch it and things just start happening"). The
/// `flutter_tvos` package sends the engine other values ([TvRemoteConfig]).
/// Settings > Backup & devices > Remote > Touch surface, this device only.
class AppleTvRemote {
  AppleTvRemote._();

  static const low = 'low';
  static const normal = 'normal';
  static const high = 'high';
  static const levels = [low, normal, high];

  /// The engine's own values ([high]) were too eager: [normal] is the
  /// default.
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

  /// Sends [level]'s values to the engine (the first call also connects
  /// the package to it). Nothing happens off Apple TV.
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

  /// Send log: every remote button other than the arrows and OK, as Flutter
  /// gets it, with what has focus (owner, 1063: Play/Pause plays nothing on
  /// Home; it works full screen). `RemoteKey:` lines.
  static void noteButton(KeyEvent event) {
    if (event is! KeyDownEvent || _quiet.contains(event.logicalKey)) return;
    final focus = FocusManager.instance.primaryFocus;
    debugPrint(
        'RemoteKey: ${event.logicalKey.debugName ?? event.logicalKey.keyLabel} '
        '(focus ${focus?.context?.widget.runtimeType ?? 'none'})');
  }

  // --- A click on the touch surface that also slides ----------------------
  //
  // Owner, A1842 + touch Siri Remote, build 1050: "Hitting the +15 tends to
  // jump focus on either side". Pressing the pad down moves the finger a
  // little, and the engine turns that slide into an arrow: OK pressed the
  // button and focus left it. Arrows while OK is held and for [afterClick]
  // after its release are dropped (a deliberate arrow that soon is rare;
  // holding OK on a card wasn't affected by it either). Arrows just before
  // an OK can't be taken back: they're logged (`TouchSurface:`) to see how
  // often that happens.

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

  /// True when [event] is an arrow to drop (Apple TV's early key handler).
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
    // The rest of a dropped press goes with it.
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
