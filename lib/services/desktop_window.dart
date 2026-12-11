import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';

import '../utils/constants.dart';
import '../utils/desktop_platform.dart';
import 'app_exit.dart';
import 'desktop_tray.dart';

class DesktopWindow {
  DesktopWindow._();

  static final windowed = ValueNotifier<bool>(false);

  static SharedPreferences? _prefs;
  static Timer? _saveTimer;

  static const _defaultSize = Size(1280, 720);
  static const _minimumSize = Size(640, 400);

  static Future<void> init(SharedPreferences prefs) async {
    _prefs = prefs;
    windowed.value = prefs.getBool(AppConstants.keyWindowsWindowed) ?? false;
    await windowManager.ensureInitialized();

    await windowManager.setPreventClose(true);
    windowManager.addListener(_QuitOnClose());
    final bounds = _savedBounds();

    final hiddenStart = await DesktopTray.startHidden(
        prefs.getBool(AppConstants.keyMusicServerBackground) ?? false);
    final options = hiddenStart && !windowed.value
        ? const WindowOptions(titleBarStyle: TitleBarStyle.hidden)
        : windowed.value
            ? WindowOptions(
                fullScreen: false,
                titleBarStyle: TitleBarStyle.normal,
                minimumSize: _minimumSize,
                size: bounds?.size ?? _defaultSize,
                center: bounds == null,
              )
            : const WindowOptions(
                fullScreen: true,
                titleBarStyle: TitleBarStyle.hidden,
              );
    await windowManager.waitUntilReadyToShow(options, () async {
      if (windowed.value && bounds != null) {
        await windowManager.setBounds(bounds);
      }
      if (hiddenStart) return;
      await windowManager.show();
      await windowManager.focus();
    });
    unawaited(Future<void>.delayed(
        const Duration(seconds: 3), () => logState('started')));
  }

  static Future<void> logState(String why) async {
    if (!isDesktop) return;
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final b = await windowManager.getBounds();
      final full = await windowManager.isFullScreen();
      final d = view.display;
      debugPrint('DesktopWindow: $why windowed=${windowed.value} '
          'fullScreen=$full window ${b.width.toInt()}x${b.height.toInt()} '
          'at ${b.left.toInt()},${b.top.toInt()}; Flutter view '
          '${view.physicalSize.width.toInt()}x'
          '${view.physicalSize.height.toInt()} px, scale '
          '${view.devicePixelRatio}; screen '
          '${d.size.width.toInt()}x${d.size.height.toInt()} px');
    } catch (e) {
      debugPrint('DesktopWindow: state failed: $e');
    }
  }

  static Timer? _logTimer;

  static void logStateSoon(String why) {
    _logTimer?.cancel();
    _logTimer = Timer(const Duration(milliseconds: 900), () => logState(why));
  }

  static Future<void> setWindowed(bool value) async {
    if (!isDesktop) return;
    windowed.value = value;
    logStateSoon(value ? 'switched to windowed' : 'switched to full screen');
    await _prefs?.setBool(AppConstants.keyWindowsWindowed, value);
    if (value) {
      await windowManager.setFullScreen(false);

      await windowManager.show();
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      await windowManager.setResizable(true);
      await windowManager.setMinimumSize(_minimumSize);
      final bounds = _savedBounds();
      if (bounds != null) {
        await windowManager.setBounds(bounds);
      } else {
        await windowManager.setSize(_defaultSize);
        await windowManager.center();
      }
      await windowManager.focus();
    } else {
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      await windowManager.setFullScreen(true);
    }
  }

  static void onRestore() {
    if (!windowed.value) windowManager.setFullScreen(true);
  }

  static void onBoundsChanged() {
    logStateSoon('resized/moved');
    if (!windowed.value) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () async {
      if (!windowed.value || await windowManager.isFullScreen()) return;
      if (await windowManager.isMinimized() ||
          await windowManager.isMaximized()) {
        return;
      }
      final b = await windowManager.getBounds();
      await _prefs?.setString(AppConstants.keyWindowsBounds,
          '${b.left},${b.top},${b.width},${b.height}');
    });
  }

  static Rect? _savedBounds() {
    final parts = _prefs?.getString(AppConstants.keyWindowsBounds)?.split(',');
    if (parts == null || parts.length != 4) return null;
    final v = parts.map(double.tryParse).toList();
    if (v.any((x) => x == null)) return null;
    if (v[2]! < _minimumSize.width || v[3]! < _minimumSize.height) return null;
    return Rect.fromLTWH(v[0]!, v[1]!, v[2]!, v[3]!);
  }
}

class _QuitOnClose with WindowListener {
  @override
  void onWindowClose() => unawaited(AppExit.quit());
}
