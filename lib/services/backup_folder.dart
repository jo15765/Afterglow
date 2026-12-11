import 'dart:io';

import 'package:flutter/services.dart';

import '../utils/desktop_platform.dart';

class BackupFolder {
  BackupFolder({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vespertv/backup_folder');

  final MethodChannel _channel;

  static bool get supported => Platform.isIOS && !isAppleTv;

  Future<String?> name() => _channel.invokeMethod<String>('name');

  Future<String?> choose() => _channel.invokeMethod<String>('choose');

  Future<void> clear() => _channel.invokeMethod<void>('clear');

  Future<String> write(String name, String content) async =>
      await _channel
          .invokeMethod<String>('write', {'name': name, 'content': content}) ??
      name;

  Future<List<Map<Object?, Object?>>> list() async =>
      await _channel.invokeListMethod<Map<Object?, Object?>>('list') ??
      const [];

  Future<String> read(String id) async =>
      await _channel.invokeMethod<String>('read', {'id': id}) ?? '';

  Future<bool> delete(String id) async =>
      await _channel.invokeMethod<bool>('delete', {'id': id}) ?? false;
}
