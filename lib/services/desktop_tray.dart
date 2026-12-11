// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart';

import '../l10n/l10n.dart';
import 'app_exit.dart';
import 'desktop_window.dart';
import 'music_server/music_server.dart';
import 'storage_service.dart';

class DesktopTray {
  DesktopTray._();

  static const _channel = MethodChannel('vespertv/desktop_tray');

  @visibleForTesting
  static bool? debugSupported;

  static bool get supported =>
      debugSupported ?? (!kIsWeb && Platform.isWindows);

  static StorageService? _storage;
  static MusicServer? _server;
  static Future<void> Function()? _stopVideo;
  static Future<void> Function()? _stopMusic;
  static Timer? _poll;

  static bool hidden = false;

  static bool _iconShown = false;
  static String _status = '';
  static bool _awake = false;

  static bool keepRunningChosen(StorageService storage) =>
      storage.getMusicServerBackground();

  static bool get keepsRunning =>
      supported &&
      (_storage?.getMusicServerBackground() ?? false) &&
      (_server?.on ?? false);

  static Future<bool> startHidden(bool keepRunning) async {
    if (!supported || !keepRunning) return false;
    try {
      hidden = await _channel.invokeMethod<bool>('startedHidden') ?? false;
    } catch (_) {
      hidden = false;
    }
    if (hidden) {
      debugPrint('DesktopTray: started with Windows, in the notification area');
    }
    return hidden;
  }

  static void attach({
    required StorageService storage,
    required MusicServer server,
    required Future<void> Function() stopVideo,
    Future<void> Function()? stopMusic,
  }) {
    if (!supported) return;
    _storage = storage;
    _server = server;
    _stopVideo = stopVideo;
    _stopMusic = stopMusic;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'open':
          await show();
        case 'quit':
          debugPrint('DesktopTray: Quit from the notification area');
          await AppExit.quit(force: true);
      }
      return null;
    });
    AppExit.hideInstead = hideInsteadOfQuit;
    server.addListener(_changed);
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _changed());
    _changed();
  }

  static void _changed() => unawaited(_update());

  static Future<void> _update() async {
    final want = keepsRunning;
    final listening = want && (_server?.listening ?? false);
    try {
      if (want) {
        final status = listening
            ? tr('V-Musik server: playing')
            : tr('V-Musik server: on');
        if (!_iconShown || status != _status) {
          _status = status;
          _iconShown = await _channel.invokeMethod<bool>('show', {
                'tip': 'Afterglow TV',
                'status': status,
                'open': tr('Open Afterglow TV'),
                'quit': tr('Quit'),
              }) ??
              false;
        }
      } else if (_iconShown) {
        await _channel.invokeMethod<void>('hide');
        _iconShown = false;
        _status = '';
      }
      if (listening != _awake) {
        _awake = listening;
        await _channel.invokeMethod<void>('keepAwake', listening);
        debugPrint('DesktopTray: ${listening ? 'someone plays from the '
            'V-Musik server, the PC stays awake' : 'nobody plays, the PC may '
            'sleep again'}');
      }
    } catch (e) {
      debugPrint('DesktopTray: $e');
    }

    if (hidden && !want) await show();
  }

  static Future<bool> hideInsteadOfQuit() async {
    if (!keepsRunning) return false;
    try {
      await _stopVideo?.call();
    } catch (e) {
      debugPrint('DesktopTray: stopping the video failed: $e');
    }
    try {
      await _stopMusic?.call();
    } catch (e) {
      debugPrint('DesktopTray: stopping the music failed: $e');
    }
    await windowManager.hide();
    hidden = true;
    debugPrint('DesktopTray: closed to the notification area, the V-Musik '
        'server keeps running');
    await _update();
    return true;
  }

  static Future<void> show() async {
    final was = hidden;
    hidden = false;
    try {
      await windowManager.show();
      await windowManager.focus();
      if (!DesktopWindow.windowed.value &&
          !await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(true);
      }
    } catch (e) {
      debugPrint('DesktopTray: showing the window failed: $e');
    }
    if (was) debugPrint('DesktopTray: window shown again');
  }

  static Future<void> setKeepRunning(StorageService storage, bool on) async {
    await storage.setMusicServerBackground(on);
    if (!on) await setStartsWithWindows(false);
    debugPrint('DesktopTray: keep running when closed ${on ? 'on' : 'off'}');
    await _update();
  }

  static Future<bool> startsWithWindows() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('startsWithWindows') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setStartsWithWindows(bool on) async {
    if (!supported) return false;
    try {
      final ok =
          await _channel.invokeMethod<bool>('setStartsWithWindows', on) ??
              false;
      debugPrint('DesktopTray: start with Windows ${on ? 'on' : 'off'}'
          '${ok ? '' : ' (refused)'}');
      return ok;
    } catch (e) {
      debugPrint('DesktopTray: start with Windows: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<void> debugUpdate() => _update();

  @visibleForTesting
  static void debugReset() {
    _poll?.cancel();
    _poll = null;
    _server?.removeListener(_changed);
    _storage = null;
    _server = null;
    _stopVideo = null;
    _stopMusic = null;
    hidden = false;
    _iconShown = false;
    _status = '';
    _awake = false;
    AppExit.hideInstead = null;
  }
}
