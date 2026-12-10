// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Why a box may stop answering the V-Musik server while it is in standby
/// ([MusicServerKeepAwake.standbyHint]), for the server's settings page.
enum MusicServerStandby {
  /// Android 13+ Low Power Standby is on (Google TV: an energy mode below
  /// Increased): in standby Android cuts the network and wake locks of every
  /// app it doesn't exempt, a foreground service's too.
  lowPowerStandby,

  /// A Fire TV: Amazon's Low Power Mode starts whenever it sleeps and can't
  /// be turned off; what it leaves running for apps isn't documented.
  fireTv,
}

/// Android: while the V-Musik server is on, a foreground service keeps the
/// box awake (partial wake lock) and its Wi-Fi at full power, with an ongoing
/// notification (MusicServerService.kt, channel `vespertv/music_server`).
///
/// The server lives in this Dart engine: a warm exit (Back) keeps both, a
/// full exit ends both, and a process Android kills takes both with it (the
/// service isn't sticky): start it again with the server at the next launch.
/// Elsewhere (Apple, computers, tests) every call does nothing.
class MusicServerKeepAwake {
  MusicServerKeepAwake._();

  static const _channel = MethodChannel('vespertv/music_server');

  /// Tests: act as Android (true) or not (false).
  @visibleForTesting
  static bool? debugAndroid;

  static bool get _android => debugAndroid ?? (!kIsWeb && Platform.isAndroid);

  /// Starts it, or updates its notification when it already runs. [title] /
  /// [text]: the notification, already translated; [channelName]: its name in
  /// Android's notification settings. False: not Android, or Android refused
  /// (Android 12+ starts it only while VesperTV is on screen: ask again when
  /// the app comes back).
  static Future<bool> start({
    required String title,
    required String text,
    String? channelName,
  }) async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('start', {
            'title': title,
            'text': text,
            if (channelName != null) 'channel': channelName,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('MusicServerKeepAwake: start failed (${e.code})');
      return false;
    }
  }

  /// Stops it (nothing when it isn't running).
  static Future<void> stop() async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // No Android side (a test, a background engine): nothing runs.
    } on PlatformException catch (e) {
      debugPrint('MusicServerKeepAwake: stop failed (${e.code})');
    }
  }

  /// Whether it runs now: in the foreground, holding its locks.
  static Future<bool> running() async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('running') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Opens the box's energy modes (Google TV), else its Settings. False: not
  /// Android, or nothing opened.
  static Future<bool> openStandbySettings() async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('openStandbySettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Why this box may stop answering in standby, or null (none known).
  static Future<MusicServerStandby?> standbyHint() async {
    if (!_android) return null;
    try {
      final code = await _channel.invokeMethod<String>('standbyHint');
      return switch (code) {
        'low_power_standby' => MusicServerStandby.lowPowerStandby,
        'fire_tv' => MusicServerStandby.fireTv,
        _ => null,
      };
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
