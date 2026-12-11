import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cloud_transfer.dart' show cloudTransferBase;

String syncLinkUrl(String code) => '$cloudTransferBase/sync#$code';

class SyncLinks {
  SyncLinks._();
  static final instance = SyncLinks._();

  static const _channel = MethodChannel('vespertv/sync_link');

  Future<void> Function(String code)? open;

  bool Function() canOpen = () => false;

  void Function()? arrived;
  bool _attached = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  void attach() {
    if (_attached || !_supported) return;
    _attached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'link') return;
      arrived?.call();
      unawaited(openPending());
    });
  }

  Future<bool> get hasPending async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('has') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openPending() async {
    final show = open;
    if (show == null || !_supported || !canOpen()) return;
    String? code;
    try {
      code = await _channel.invokeMethod<String>('take');
    } catch (_) {
      return;
    }
    if (code == null) return;
    debugPrint('SyncLink: opened from a Link a device QR');
    await show(code);
  }
}
