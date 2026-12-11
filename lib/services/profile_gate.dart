import 'dart:async';

class ProfileGate {
  ProfileGate._();

  static bool Function()? _enabled;
  static Future<void> Function()? _show;

  static void register({
    required bool Function() enabled,
    required Future<void> Function() show,
  }) {
    _enabled = enabled;
    _show = show;
  }

  static void unregister() {
    _enabled = null;
    _show = null;
  }

  static bool get wouldReturnToSelector =>
      _show != null && (_enabled?.call() ?? false);

  static bool backToSelector() {
    final show = _show;
    if (show == null || !(_enabled?.call() ?? false)) return false;
    unawaited(show());
    return true;
  }
}
