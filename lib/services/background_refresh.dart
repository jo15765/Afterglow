import 'dart:async';

import 'package:flutter/foundation.dart';

class BackgroundRefresh {

  static const every = Duration(minutes: 30);

  Timer? _timer;
  bool _running = false;

  void start(Future<void> Function() tick, {Duration? every}) {
    _timer?.cancel();
    _timer = Timer.periodic(every ?? BackgroundRefresh.every,
        (_) => unawaited(_run(tick)));
  }

  Future<void> _run(Future<void> Function() tick) async {
    if (_running) {
      debugPrint('BackgroundRefresh: still running, this pass waits');
      return;
    }
    _running = true;
    final started = DateTime.now();
    try {
      await tick();
    } catch (e) {
      debugPrint('BackgroundRefresh: failed: $e');
    } finally {
      _running = false;
      debugPrint('BackgroundRefresh: pass took '
          '${DateTime.now().difference(started).inSeconds}s');
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
