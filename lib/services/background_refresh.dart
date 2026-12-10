import 'dart:async';

import 'package:flutter/foundation.dart';

/// Refreshes guide and playlist data after the app is already open, then
/// again on a fixed interval. The screens read the local SQLite catalogs
/// the whole time, so a refresh never holds the splash.
class BackgroundRefresh {
  /// How often a running app asks the playlist servers for newer data.
  static const every = Duration(minutes: 30);

  Timer? _timer;
  bool _running = false;

  /// [tick] is skipped when the previous pass is still going.
  /// [every] defaults to [BackgroundRefresh.every].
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
