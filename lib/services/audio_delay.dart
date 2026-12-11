import '../l10n/l10n.dart';

class AudioDelay {

  static const maxMs = 5000;
  static const stepMs = 25;

  static int stepFor(int repeats) => repeats < 8
      ? stepMs
      : repeats < 20
          ? 100
          : 250;

  static String label(int ms) {
    if (ms == 0) return tr('No delay');
    final value = '${ms > 0 ? '+' : '-'}${ms.abs()} ms';
    return ms > 0
        ? tr('{value} · sound later', {'value': value})
        : tr('{value} · sound earlier', {'value': value});
  }

  static int step(int ms, int direction, {int by = stepMs}) =>
      (ms + direction * by).clamp(-maxMs, maxMs);
}
