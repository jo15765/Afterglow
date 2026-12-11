// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum MusicServerStandby {

  lowPowerStandby,

  fireTv,
}

class MusicServerKeepAwake {
  MusicServerKeepAwake._();

  static const _channel = MethodChannel('vespertv/music_server');

  @visibleForTesting
  static bool? debugAndroid;

  static bool get _android => debugAndroid ?? (!kIsWeb && Platform.isAndroid);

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

  static Future<void> stop() async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {

    } on PlatformException catch (e) {
      debugPrint('MusicServerKeepAwake: stop failed (${e.code})');
    }
  }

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
