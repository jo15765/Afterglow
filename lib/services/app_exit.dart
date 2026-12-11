import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import 'apple_tv_menu.dart';

class AppExit {
  AppExit._();

  static const _device = MethodChannel('com.nox.nox_iptv/device_type');

  static Future<void> Function()? beforeWarm;

  static VoidCallback? afterWarm;

  static bool _warmPending = false;

  static bool Function() askFirst = () => false;

  @visibleForTesting
  static bool isWindows = isDesktop;

  static Future<void> back(Future<bool> Function() confirm) async {

    if (isAppleTv) return warm();
    if (!isWindows && !askFirst()) return warm();
    if (await confirm()) await (isWindows ? full() : warm());
  }

  static void Function(String message)? hint;

  static Future<void> warm() async {
    if (isAppleTv) {

      if (await AppleTvMenu.armExit()) {
        hint?.call(tr('Press Menu again to go to the Apple TV Home screen.'));
      }
      return;
    }
    if (isWindows) return full();
    try {
      await beforeWarm?.call();
    } catch (e) {
      debugPrint('AppExit: stop before warm exit failed: $e');
    }
    try {
      final moved = await _device.invokeMethod<bool>('moveTaskToBack');
      if (moved == true) {
        _warmPending = true;
        debugPrint('AppExit: warm exit');
        return;
      }
    } catch (e) {
      debugPrint('AppExit: moveTaskToBack failed: $e');
    }
    await full();
  }

  static Future<void> full() async {
    if (isWindows) {
      await quit();
    } else {
      await SystemNavigator.pop();
    }
  }

  static Future<void> Function()? beforeQuit;

  static bool _quitting = false;

  static Future<bool> Function()? hideInstead;

  static Future<void> quit({bool force = false}) async {
    if (_quitting) return;
    if (!force && await (hideInstead?.call() ?? Future.value(false))) return;
    _quitting = true;
    try {
      await beforeQuit?.call().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('AppExit: closing players failed: $e');
    }

    await windowManager.destroy();
  }

  @visibleForTesting
  static void resetQuit() => _quitting = false;

  static void resumed() {
    if (!_warmPending) return;
    _warmPending = false;
    debugPrint('AppExit: back after a warm exit');
    afterWarm?.call();
  }
}
