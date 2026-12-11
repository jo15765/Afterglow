import 'dart:async';

class StartupQuiet {
  StartupQuiet._();

  static const quietFor = Duration(seconds: 12);

  static final _done = Completer<void>();
  static Timer? _timer;

  static Future<void> get ready => _done.future;

  static bool get isOver => _done.isCompleted;

  static void uiShown() {
    if (_done.isCompleted || _timer != null) return;
    _timer = Timer(quietFor, end);
  }

  static void end() {
    _timer?.cancel();
    _timer = null;
    if (!_done.isCompleted) _done.complete();
  }

  static Future<void> after(Duration extra) =>
      ready.then((_) => Future<void>.delayed(extra));
}
