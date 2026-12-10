import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'backup_folder.dart';
import 'icloud_backups.dart';
import 'storage_service.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import '../utils/alpha_build.dart';

/// One backup file in the backup folder.
class BackupEntry {
  const BackupEntry({
    required this.id,
    required this.name,
    required this.modified,
    required this.size,
  });

  /// A `content://` URI, a file path or `folder:<name>` (iOS backup folder)
  /// — whatever [BackupService] needs to read or delete it again.
  final String id;
  final String name;
  final DateTime modified;
  final int size;

  bool get isAuto => name.startsWith(BackupService.autoPrefix);
}

/// Settings > Backup & restore: the whole setup ([StorageService
/// .exportForBackup] — playlists, every viewer's favourites, hidden groups,
/// channel order, progress, Media Hub, Trakt/Simkl, settings) as one JSON
/// file in Download/VesperTV on Android (`BackupStore.kt`, survives an
/// uninstall) or Documents\VesperTV on Windows. Catalog/EPG caches aren't
/// in it — they download again after a restore, as after a transfer.
///
/// Automatic backups (off by default) run at startup when the last one is
/// older than the chosen interval ([intervalChoices], weekly by default;
/// [maybeAutoBackup]); only the newest [keepAuto] of them are kept.
/// Manual backups are never deleted by the app.
///
/// iPhone / iPad: backups go to the Files folder the viewer picked
/// ([BackupFolder]: iCloud Drive, OneDrive, an SMB share…) when there is
/// one. iPhone, iPad and Apple TV: with Also save to iCloud on, each backup
/// (not the undo point a restore makes) also replaces this device's copy in
/// iCloud ([ICloudBackups]).
class BackupService {
  BackupService(this._storage, {BackupFolder? folder, ICloudBackups? icloud})
      : _folder = folder ?? (BackupFolder.supported ? BackupFolder() : null),
        _icloud = icloud ?? (ICloudBackups.supported ? ICloudBackups() : null);

  final StorageService _storage;
  final BackupFolder? _folder;
  final ICloudBackups? _icloud;

  static const _folderId = 'folder:';

  /// Why the last [create] couldn't also save to iCloud (the backup itself
  /// was saved), or null.
  Object? lastICloudError;

  static const _channel = MethodChannel('com.nox.nox_iptv/backup');
  static const manualPrefix = 'vespertv-backup-';
  static const autoPrefix = 'vespertv-autobackup-';
  static const _format = 'vespertv-backup';
  static const keepAuto = 5;

  /// Settings > Backup & restore > How often: days between automatic
  /// backups (a Reddit user, 2026-11-20: weekly only was too fixed).
  static const intervalChoices = [1, 3, 7, 14, 30];

  static bool get supported =>
      Platform.isAndroid || isDesktop || Platform.isIOS;

  /// Where the files go, as the user would look for it. macOS keeps them in
  /// the sandbox container (hidden from Finder): Export saves a copy.
  static String get locationLabel => Platform.isWindows
      ? r'Documents\Afterglow TV'
      : Platform.isLinux
          ? '~/Documents/Afterglow TV'
          : Platform.isMacOS
              ? tr('the app\'s own storage')
              : isAppleTv
                  ? tr('this Apple TV')
                  // iOS: Documents is shared with the Files app
                  // (UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace).
                  : Platform.isIOS
                      ? 'Files > On My iPhone > Afterglow TV > Afterglow TV'
                      : kAlphaBuild
                          ? 'Download/Afterglow TV Alpha'
                          : 'Download/Afterglow TV';

  /// The chosen backup folder's name (iPhone / iPad), or null for the
  /// usual place ([locationLabel]).
  Future<String?> folderName() async => await _folder?.name();

  /// Where Back up now saves, as the viewer would look for it.
  Future<String> location() async {
    try {
      return await folderName() ?? locationLabel;
    } on PlatformException {
      return locationLabel;
    }
  }

  static const _jsonFiles = XTypeGroup(
      label: 'Afterglow TV backup',
      extensions: ['json'],
      mimeTypes: ['application/json'],
      uniformTypeIdentifiers: ['public.json']);

  Future<Directory> _windowsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'Afterglow TV')).create(recursive: true);
  }

  /// Android 9 and older ask for storage access (once); everything else is
  /// always true.
  Future<bool> ensurePermission({required bool write}) async {
    if (!Platform.isAndroid) return true;
    return await _channel
            .invokeMethod<bool>('ensurePermission', {'write': write}) ??
        false;
  }

  Future<bool> _hasPermission({required bool write}) async {
    if (!Platform.isAndroid) return true;
    return await _channel
            .invokeMethod<bool>('hasPermission', {'write': write}) ??
        false;
  }

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  /// macOS: saves a backup of the current setup where the user chooses
  /// (the sandbox keeps the regular backups out of Finder's reach). False
  /// when cancelled.
  Future<bool> exportToFile() async {
    final now = DateTime.now();
    final location = await getSaveLocation(
        suggestedName: '$manualPrefix${_stamp(now)}.json',
        acceptedTypeGroups: const [_jsonFiles]);
    if (location == null) return false;
    await File(location.path).writeAsString(await _content(now), flush: true);
    return true;
  }

  /// Writes a backup of the current setup and returns it. [cloud]: also
  /// replace this device's copy in iCloud when the viewer turned that on
  /// (false for the undo point a restore makes); a failure there leaves the
  /// backup saved and is kept in [lastICloudError].
  Future<BackupEntry> create({bool auto = false, bool cloud = true}) async {
    final now = DateTime.now();
    final content = await _content(now);
    final name = '${auto ? autoPrefix : manualPrefix}${_stamp(now)}.json';
    final String id;
    if (Platform.isAndroid) {
      id = await _channel.invokeMethod<String>(
              'save', {'name': name, 'content': content}) ??
          '';
    } else if (await folderName() != null) {
      id = '$_folderId${await _folder!.write(name, content)}';
    } else {
      final file = File(p.join((await _windowsDir()).path, name));
      await file.writeAsString(content, flush: true);
      id = file.path;
    }
    if (auto) await _pruneAuto();
    lastICloudError = null;
    if (cloud && _storage.getBackupToICloud()) {
      try {
        await saveToICloud(content);
      } catch (e) {
        lastICloudError = e;
        debugPrint('iCloud backup failed: $e');
      }
    }
    return BackupEntry(
        id: id, name: name, modified: now, size: utf8.encode(content).length);
  }

  /// Replaces this device's backup in iCloud: [content], or the current
  /// setup.
  Future<void> saveToICloud([String? content]) async {
    final icloud = _icloud;
    if (icloud == null) throw StateError('iCloud is not on this system');
    final info = await PackageInfo.fromPlatform();
    await icloud.save(content ?? await _content(DateTime.now()),
        app: '${info.version}+${info.buildNumber}');
  }

  Future<String> _content(DateTime now) async {
    final info = await PackageInfo.fromPlatform();
    return jsonEncode({
      'format': _format,
      'formatVersion': 1,
      'app': '${info.version}+${info.buildNumber}',
      'platform': Platform.operatingSystem,
      'created': now.toIso8601String(),
      'data': await _storage.withProfilePhotos(_storage.exportForBackup()),
    });
  }

  /// Newest first.
  Future<List<BackupEntry>> list() async {
    final entries = <BackupEntry>[];
    final folder = await folderName() == null ? null : _folder;
    if (folder != null) {
      for (final m in await folder.list()) {
        final name = m['name'] as String;
        if (!name.startsWith('vespertv-') || !name.endsWith('.json')) continue;
        entries.add(BackupEntry(
          id: '$_folderId${m['id']}',
          name: name,
          modified: DateTime.fromMillisecondsSinceEpoch(
              ((m['modified'] as num?) ?? 0).toInt()),
          size: ((m['size'] as num?) ?? 0).toInt(),
        ));
      }
    } else if (Platform.isAndroid) {
      final raw = await _channel.invokeListMethod<Map>('list') ?? const [];
      for (final m in raw) {
        entries.add(BackupEntry(
          id: m['id'] as String,
          name: m['name'] as String,
          modified: DateTime.fromMillisecondsSinceEpoch(
              (m['modified'] as num).toInt()),
          size: (m['size'] as num).toInt(),
        ));
      }
    } else {
      await for (final f in (await _windowsDir()).list()) {
        final name = p.basename(f.path);
        if (f is! File ||
            !name.startsWith('vespertv-') ||
            !name.endsWith('.json')) {
          continue;
        }
        final stat = await f.stat();
        entries.add(BackupEntry(
            id: f.path, name: name, modified: stat.modified, size: stat.size));
      }
    }
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    return entries;
  }

  /// The setup stored in [entry], ready for [StorageService.importForBackup].
  /// Throws [FormatException] for a file that isn't a VesperTV backup.
  Future<Map<String, Object?>> load(BackupEntry entry) async {
    final raw = entry.id.startsWith(_folderId)
        ? await _folder!.read(entry.id.substring(_folderId.length))
        : Platform.isAndroid
            ? await _channel.invokeMethod<String>('read', {'id': entry.id}) ??
                ''
            : await File(entry.id).readAsString();
    return decode(raw);
  }

  /// A backup in iCloud ([ICloudBackups.list]), ready for
  /// [StorageService.importForBackup].
  Future<Map<String, Object?>> loadFromICloud(ICloudBackupEntry entry) async =>
      decode(await _icloud!.read(entry.id));

  /// Android: a backup picked with the system file picker (after a
  /// reinstall on Android 11+, where [list] can't see the old files). Null
  /// when cancelled; a [PlatformException] `NO_PICKER` when the device has
  /// no picker (Fire TV).
  /// macOS: the open panel (the only way past the sandbox to a file).
  /// iOS: the Files picker (iCloud Drive, another app's folder…).
  Future<Map<String, Object?>?> pickAndLoad() async {
    if (Platform.isMacOS || Platform.isIOS) {
      final file = await openFile(acceptedTypeGroups: const [_jsonFiles]);
      return file == null ? null : decode(await file.readAsString());
    }
    final raw = await _channel.invokeMethod<String>('pick');
    return raw == null ? null : decode(raw);
  }

  static Map<String, Object?> decode(String raw) {
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('not a Afterglow TV backup');
    }
    if (json is! Map || json['format'] != _format || json['data'] is! Map) {
      throw const FormatException('not a Afterglow TV backup');
    }
    return Map<String, Object?>.from(json['data'] as Map);
  }

  Future<bool> delete(BackupEntry entry) async {
    if (entry.id.startsWith(_folderId)) {
      return _folder!.delete(entry.id.substring(_folderId.length));
    }
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<bool>('delete', {'id': entry.id}) ??
          false;
    }
    try {
      await File(entry.id).delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _pruneAuto() async {
    final autos = (await list()).where((e) => e.isAuto).toList();
    for (final old in autos.skip(keepAuto)) {
      await delete(old);
    }
  }

  /// Startup hook: an automatic backup when the switch is on and the last
  /// one is older than the chosen interval. Never prompts — on Android 9- without storage
  /// access (granted when the switch was turned on) it just skips.
  Future<void> maybeAutoBackup() async {
    if (!supported || !_storage.getAutoBackup()) return;
    final last = _storage.getLastAutoBackup();
    // An hour of slack, so "every day" still runs when the box starts a
    // little earlier than yesterday.
    final interval =
        Duration(days: _storage.getAutoBackupDays()) - const Duration(hours: 1);
    if (last != null && DateTime.now().difference(last) < interval) return;
    try {
      if (!await _hasPermission(write: true)) return;
      await create(auto: true);
      await _storage.setLastAutoBackup(DateTime.now());
    } catch (e) {
      debugPrint('Automatic backup failed: $e');
    }
  }
}
