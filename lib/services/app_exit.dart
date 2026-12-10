import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import 'apple_tv_menu.dart';

/// Leaving the app (owner, 2026-11-05).
///
/// [warm] (Back > Exit): like the remote's Home key. Playback stops, the
/// task goes to the background and Android keeps the process and engine,
/// so opening VesperTV again is instant and lands where it was (TiviMate's
/// "launches in 2 s with the remote responsive at once"). Finishing the
/// activity (`SystemNavigator.pop`, the old exit) destroyed the engine:
/// every launch was a cold start with the splash. A low-memory box can
/// still kill the background process; the next launch is then cold.
///
/// [full] (sidebar Exit VesperTV): the activity finishes, the next launch
/// starts cold.
class AppExit {
  AppExit._();

  static const _device = MethodChannel('com.nox.nox_iptv/device_type');

  /// Set by the app root: stops playback before a warm exit.
  static Future<void> Function()? beforeWarm;

  /// Set by the app root: runs when the app comes back after a warm exit
  /// (the Startup resume-last-channel choice).
  static VoidCallback? afterWarm;

  static bool _warmPending = false;

  /// Set by the app root: Settings > Ask before exiting. On, Android asks
  /// too before its warm exit (older viewers left with one Back too many,
  /// Discord 2026-11-13).
  static bool Function() askFirst = () => false;

  /// True on a computer (no warm exit there). Tests run on a computer but
  /// exercise the Android path.
  @visibleForTesting
  static bool isWindows = isDesktop;

  /// Back at the app's root (the TV home's tabs column, Sports Mode, Who's
  /// watching). Android leaves at once with [warm]: reopening is instant,
  /// so the old "Exit VesperTV?" prompt only cost a press (owner,
  /// 2026-11-08), unless [askFirst] (Ask before exiting). A computer has no
  /// warm exit and Back (Esc) would close the window, so there [confirm]
  /// always asks first.
  static Future<void> back(Future<bool> Function() confirm) async {
    // Apple TV: Back only reaches here when Menu didn't go straight to the
    // system (Ask before exiting on, or the top screen noticed late): the
    // next Menu leaves, with a hint ([warm]); never a dialog.
    if (isAppleTv) return warm();
    if (!isWindows && !askFirst()) return warm();
    if (await confirm()) await (isWindows ? full() : warm());
  }

  /// Set by the app root: a short message at the bottom of the screen.
  static void Function(String message)? hint;

  static Future<void> warm() async {
    if (isAppleTv) {
      // Only the system can leave on Apple TV: the next Menu press goes to
      // it (AppleTvMenu). Nothing stops here, in case the viewer stays.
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

  /// Set by the app root on a computer: stops and disposes every media_kit
  /// player (`disposeAllDesktopPlayers`) before the window closes.
  static Future<void> Function()? beforeQuit;

  static bool _quitting = false;

  /// A computer quits: the players first ([beforeQuit], at most 5 s), then
  /// the window. The window's own close button (title bar, Alt+F4, the
  /// Steam / desktop close) comes here too: DesktopWindow sets
  /// preventClose, so window_manager reports the close instead of closing.
  /// Closing with players still open crashed libmpv on Linux (see
  /// `disposeAllDesktopPlayers`).
  /// Set by the app root on Windows: V-Musik settings > V-Musik server >
  /// Keep running when VesperTV is closed. True = the window went to the
  /// notification area instead (DesktopTray), nothing quits.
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
    // destroy, not close: close would only report the close again.
    await windowManager.destroy();
  }

  @visibleForTesting
  static void resetQuit() => _quitting = false;

  /// The app is on screen again (AppLifecycleState.resumed).
  static void resumed() {
    if (!_warmPending) return;
    _warmPending = false;
    debugPrint('AppExit: back after a warm exit');
    afterWarm?.call();
  }
}
