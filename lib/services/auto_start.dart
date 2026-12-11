import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import 'remote_buttons.dart';

enum AutoStartNeed {

  installAddon,

  updateAddon,

  turnOnAddon,

  allowOverlay,

  overlayHidden,
}

class AutoStart {
  AutoStart._();

  static const off = 'off';
  static const boot = 'boot';
  static const wake = 'wake';
  static const choices = [off, boot, wake];

  static const addonVersion = 3;

  static const _channel = MethodChannel('vespertv/auto_start');

  @visibleForTesting
  static bool? debugSupported;

  static bool get supported =>
      debugSupported ?? (!kIsWeb && Platform.isAndroid);

  static String normalize(String? choice) =>
      choices.contains(choice) ? choice! : off;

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

  static Future<bool> openOverlaySettings() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openOverlaySettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> changed() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('changed');
    } catch (_) {}
  }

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

    if (addonReady || device == null || device.overlay) return null;
    return device.overlaySettings
        ? AutoStartNeed.allowOverlay
        : AutoStartNeed.overlayHidden;
  }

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
