import 'dart:io';

import 'package:flutter/services.dart';

Future<void> restartApp() async {
  try {
    if (Platform.isAndroid) {

      await const MethodChannel('com.nox.nox_iptv/device_type')
          .invokeMethod<bool>('restartApp');
    } else if (Platform.isWindows || Platform.isLinux) {
      await Process.start(Platform.resolvedExecutable, const [],
          mode: ProcessStartMode.detached);
    }
  } catch (_) {

  }
  exit(0);
}
