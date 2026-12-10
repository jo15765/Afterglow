import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import 'remote_buttons.dart';

/// What [AutoStart.need] says a choice still needs on this box.
enum AutoStartNeed {
  /// Waking up: the remote buttons add-on isn't installed.
  installAddon,

  /// Waking up: the add-on is older than [AutoStart.addonVersion].
  updateAddon,

  /// Waking up: the add-on is installed but its accessibility service is off
  /// (or Android blocked it: a restricted setting).
  turnOnAddon,

  /// A restart: Android needs "Display over other apps" for VesperTV.
  allowOverlay,

  /// A restart: that Android page is missing on this box; the add-on can
  /// open VesperTV instead.
  overlayHidden,
}

/// Settings > Profiles & startup > Startup > **Open by itself** (Discord,
/// 2026-11-27: "auto start on return out of sleep mode and reboot ... on live
/// tv"). Android TV boxes only.
///
/// - After a restart: the native `BootReceiver` (`AutoStart.kt`) opens
///   VesperTV when Android allows it to open itself from the background,
///   which takes "Display over other apps".
/// - Waking from sleep: Android doesn't tell a stopped (since Android 14,
///   frozen) app that the screen came on, so the "VesperTV remote buttons"
///   add-on (version [addonVersion]+, `AutoStartWatch.kt`) does it; it opens
///   VesperTV after a restart too, without that permission.
///
/// VesperTV opens as from the launcher: Open on and Resume last channel decide
/// where it lands. The choice is a device-only preference
/// ([AppConstants.keyAutoStart]) the native side reads itself and hands to the
/// add-on ([changed]).
class AutoStart {
  AutoStart._();

  static const off = 'off';
  static const boot = 'boot';
  static const wake = 'wake';
  static const choices = [off, boot, wake];

  /// The add-on version that opens VesperTV by itself. 3 (2026-12-03): any
  /// launcher counts as the home screen (Projectivy over Google TV's own
  /// launcher, LOG-8WJJ7Q) and it reports its decisions for Send log.
  static const addonVersion = 3;

  static const _channel = MethodChannel('vespertv/auto_start');

  @visibleForTesting
  static bool? debugSupported;

  /// Android only; the Settings row shows on TV boxes.
  static bool get supported =>
      debugSupported ?? (!kIsWeb && Platform.isAndroid);

  /// Unknown or missing = [off].
  static String normalize(String? choice) =>
      choices.contains(choice) ? choice! : off;

  /// overlay = "Display over other apps" is allowed; overlaySettings = this
  /// box has Android's page for it. Null off Android or with no answer.
  static Future<({bool overlay, bool overlaySettings})?> status() async {
    if (!supported) return null;
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      if (map == null) return null;
      return (
        overlay: map['overlay'] == true,
        overlaySettings: map['overlaySettings'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Opens Android's "Display over other apps" page; false when the box has
  /// none.
  static Future<bool> openOverlaySettings() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openOverlaySettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The choice changed: the add-on hears it now (it opens VesperTV on wake).
  static Future<void> changed() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('changed');
    } catch (_) {}
  }

  /// What [choice] still needs on this box, or null when it works as it is
  /// (or nothing can be told). [addon] = the remote buttons add-on's state
  /// (`RemoteKeys.status`), [device] = [status].
  static AutoStartNeed? need({
    required String choice,
    required ({bool installed, bool connected, int version})? addon,
    required ({bool overlay, bool overlaySettings})? device,
  }) {
    if (normalize(choice) == off) return null;
    final addonReady = addon != null &&
        addon.installed &&
        addon.connected &&
        addon.version >= addonVersion;
    if (normalize(choice) == wake) {
      if (addon == null) return null;
      if (!addon.installed) return AutoStartNeed.installAddon;
      if (addon.version < addonVersion) return AutoStartNeed.updateAddon;
      if (!addon.connected) return AutoStartNeed.turnOnAddon;
      return null;
    }
    // A restart: the add-on does it, or VesperTV with the overlay permission.
    if (addonReady || device == null || device.overlay) return null;
    return device.overlaySettings
        ? AutoStartNeed.allowOverlay
        : AutoStartNeed.overlayHidden;
  }

  /// Send log's "Open by itself" lines: the choice, the add-on's state and
  /// its last decisions (version 3+), Display over other apps.
  static Future<String> diagnostics() async {
    if (!supported) return '';
    String choice;
    try {
      final prefs = await SharedPreferences.getInstance();
      choice = normalize(prefs.getString(AppConstants.keyAutoStart));
    } catch (_) {
      choice = 'unknown';
    }
    return diagnosticsText(
      choice: choice,
      addon: await RemoteKeys.status(),
      device: await status(),
      notes: await RemoteKeys.addonNotes(),
    );
  }

  @visibleForTesting
  static String diagnosticsText({
    required String choice,
    required ({
      bool installed,
      bool enabled,
      bool connected,
      int version
    })? addon,
    required ({bool overlay, bool overlaySettings})? device,
    required List<String> notes,
  }) {
    final out = StringBuffer()..writeln('== Open by itself');
    final box = addon == null
        ? 'unknown'
        : !addon.installed
            ? 'not installed'
            : 'version ${addon.version}, '
                '${addon.enabled ? 'on' : 'off'}, '
                '${addon.connected ? 'running' : 'not running'}';
    final overlay = device == null
        ? 'unknown'
        : device.overlay
            ? 'allowed'
            : device.overlaySettings
                ? 'not allowed'
                : 'no such page on this box';
    out.writeln('AutoStart: choice=$choice add-on: $box; '
        'Display over other apps: $overlay');
    if (notes.isEmpty &&
        addon != null &&
        addon.installed &&
        addon.version < addonVersion) {
      out.writeln('AutoStart: add-on older than version $addonVersion '
          '(no decisions reported)');
    }
    for (final n in notes) {
      out.writeln('AutoStart add-on: $n');
    }
    return out.toString();
  }
}
