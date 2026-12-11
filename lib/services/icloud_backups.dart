import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

class ICloudBackupEntry {
  const ICloudBackupEntry({
    required this.id,
    required this.device,
    required this.app,
    required this.modified,
    required this.size,
    required this.mine,
  });

  factory ICloudBackupEntry.fromMap(Map<Object?, Object?> m) =>
      ICloudBackupEntry(
        id: m['id'] as String,
        device: (m['device'] as String?) ?? '',
        app: (m['app'] as String?) ?? '',
        modified: DateTime.fromMillisecondsSinceEpoch(
            ((m['modified'] as num?) ?? 0).toInt()),
        size: ((m['size'] as num?) ?? 0).toInt(),
        mine: m['mine'] == true,
      );

  final String id;

  final String device;

  final String app;
  final DateTime modified;
  final int size;

  final bool mine;
}

class ICloudBackups {
  ICloudBackups({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vespertv/icloud');

  final MethodChannel _channel;

  static bool get supported => Platform.isIOS;

  Future<String> status() async {
    try {
      return await _channel.invokeMethod<String>('status') ?? 'unavailable';
    } on PlatformException catch (e) {
      return e.code == 'NOT_SET_UP' ? 'notSetUp' : 'unavailable';
    } on MissingPluginException {
      return 'notSetUp';
    }
  }

  Future<void> save(String content, {required String app}) =>
      _channel.invokeMethod<void>('save', {'content': content, 'app': app});

  Future<List<ICloudBackupEntry>> list() async {
    final raw =
        await _channel.invokeListMethod<Map<Object?, Object?>>('list') ??
            const [];
    return [for (final m in raw) ICloudBackupEntry.fromMap(m)]
      ..sort((a, b) => b.modified.compareTo(a.modified));
  }

  Future<String> read(String id) async =>
      await _channel.invokeMethod<String>('read', {'id': id}) ?? '';

  Future<void> delete(String id) =>
      _channel.invokeMethod<void>('delete', {'id': id});

  static String statusMessage(String status) => switch (status) {
        'noAccount' => tr(
            'Sign in to iCloud in this device\'s Settings to keep backups in iCloud.'),
        'restricted' => tr('iCloud is restricted on this device.'),
        'notSetUp' => tr('iCloud backups aren\'t available in this build yet.'),
        _ => tr('iCloud can\'t be reached right now. Try again later.'),
      };

  static String errorMessage(Object error) {
    if (error is PlatformException) {
      return switch (error.code) {
        'NOT_SET_UP' => statusMessage('notSetUp'),
        'NO_ACCOUNT' => statusMessage('noAccount'),
        'RESTRICTED' => statusMessage('restricted'),
        'QUOTA' => tr('Your iCloud storage is full.'),
        'NETWORK' => statusMessage('unavailable'),
        _ => error.message ?? error.code,
      };
    }
    return '$error';
  }
}
