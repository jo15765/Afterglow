import 'dart:math' as math;

import 'skip_step.dart';

class ScrubSteps {
  ScrubSteps({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  DateTime? _holdStart;
  DateTime? _lastStep;
  DateTime? _lastPress;

  static const minGap = Duration(milliseconds: 200);

  static const repeatGap = Duration(milliseconds: 350);

  Duration? next({bool? repeat}) {
    final now = _clock();
    final last = _lastPress;
    _lastPress = now;
    final held = repeat ?? (last != null && now.difference(last) < repeatGap);
    if (!held || _holdStart == null) {
      _holdStart = now;
      _lastStep = now;
      return SkipStep.tap;
    }
    if (now.difference(_lastStep!) < minGap) return null;
    _lastStep = now;
    final ms = now.difference(_holdStart!).inMilliseconds;
    final ladder = ms < 1500
        ? 10
        : ms < 3000
            ? 30
            : ms < 4500
                ? 60
                : ms < 6500
                    ? 120
                    : 300;

    return Duration(seconds: math.max(SkipStep.seconds, ladder));
  }

  void reset() {
    _holdStart = null;
    _lastStep = null;
    _lastPress = null;
  }
}
