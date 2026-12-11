import 'package:flutter/services.dart';

import '../utils/desktop_platform.dart';

class DeviceMemoryInfo {
  const DeviceMemoryInfo(
      {required this.totalMemBytes,
      required this.isLowRamDevice,
      this.availMemBytes,
      this.lowMemory});

  final int totalMemBytes;

  final int? availMemBytes;
  final bool? lowMemory;

  final bool isLowRamDevice;

  double get totalMemGB => totalMemBytes / (1024 * 1024 * 1024);
}

class DeviceMemoryService {
  static const _channel = MethodChannel('com.nox.nox_iptv/device_memory');

  static Future<DeviceMemoryInfo?> getMemoryInfo() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getMemoryInfo');
      if (result == null) return null;
      return DeviceMemoryInfo(
        totalMemBytes: result['totalMemBytes'] as int,
        isLowRamDevice: result['isLowRamDevice'] as bool,
        availMemBytes: result['availMemBytes'] as int?,
        lowMemory: result['lowMemory'] as bool?,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> lastExits() async {
    try {
      return await _channel.invokeListMethod<String>('lastExits') ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<String?> describeFree() async {
    final info = await getMemoryInfo();
    final avail = info?.availMemBytes;
    if (avail == null) return null;
    return 'free=${avail >> 20}MB of ${info!.totalMemBytes >> 20}MB '
        'low=${info.lowMemory ?? false}';
  }
}

class DeviceTypeService {
  static const _channel = MethodChannel('com.nox.nox_iptv/device_type');

  static Future<bool> isTelevision() async {

    if (isAppleTv) return television = true;
    try {
      return television =
          await _channel.invokeMethod<bool>('isTelevision') ?? false;
    } catch (_) {
      return false;
    }
  }

  static bool television = false;

  static Future<int> sdkInt() async {
    try {
      return await _channel.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      return 0;
    }
  }
}
