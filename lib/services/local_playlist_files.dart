import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/playlist_profile.dart';

/// Private M3U snapshots travel with backups/transfers, unlike catalog caches.
///
/// A copy is `imported_playlists/<micros>-<name the file was picked as>`
/// (Add Playlist > File, since 2026-12-05) or `<micros>.m3u` (Import from
/// storage, older copies). [pickedNameOf] reads the name back.
class LocalPlaylistFiles {
  LocalPlaylistFiles({this.destination});
  final Directory? destination;

  static const folderName = 'imported_playlists';

  Future<Directory> get directory async => Directory(p.join(
      (destination ?? await getApplicationSupportDirectory()).path,
      folderName));

  Future<File?> owned(String? url) async {
    final uri = Uri.tryParse(url ?? '');
    if (uri?.scheme != 'file') return null;
    final dir = p.normalize(p.absolute((await directory).path));
    final file = File.fromUri(uri!);
    if (!p.isWithin(dir, p.normalize(p.absolute(file.path))) ||
        !await file.exists()) {
      return null;
    }
    // Compare resolved paths on both sides: the folder itself may sit
    // behind a link (macOS /var -> /private/var), which made every owned
    // file look outside it. A link inside the folder still can't escape.
    final realDir = await Directory(dir).resolveSymbolicLinks();
    if (!p.isWithin(realDir, await file.resolveSymbolicLinks())) return null;
    return file;
  }

  Future<void> delete(String? url) async => (await owned(url))?.delete();

  /// [url] points at a copy in an [folderName] folder (by its path only).
  static bool isCopyUrl(String? url) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'file') return false;
    final parts = uri.pathSegments;
    return parts.length >= 2 && parts[parts.length - 2] == folderName;
  }

  /// [isCopyUrl] and the copy is on this device. Synchronous (one stat) for
  /// cloud sync's export. A playlist an older build synced from another
  /// device has a path like ours (every Android box has the same one) but
  /// no such file here, so it stays an ordinary synced playlist: leaving it
  /// out would remove it from the device it belongs to.
  static bool isLocalCopy(Object? url) {
    if (url is! String || !isCopyUrl(url)) return false;
    try {
      return File.fromUri(Uri.parse(url)).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// A playlist entry as `nox_playlists` stores it (decoded JSON) that
  /// stays on this device: flagged ([PlaylistProfile.localFile]) or read
  /// from a copy that is here ([isLocalCopy]). Cloud sync leaves these out.
  static bool isDeviceOnlyEntry(Object? entry) =>
      entry is Map &&
      entry['mode'] != 'xtream' &&
      (entry['localFile'] == true || isLocalCopy(entry['m3uUrl']));

  /// [profile] reads a file copied onto this device (for what the screens
  /// show: no file system access).
  static bool isFilePlaylist(PlaylistProfile profile) =>
      !profile.isXtream && (profile.localFile || isCopyUrl(profile.m3uUrl));

  static final _pickedName = RegExp(r'^\d{10,}-(.+)$');

  /// The name the file had when it was picked (`<micros>-<name>` copies),
  /// or null (an older `<micros>.m3u` copy, not a copy at all).
  static String? pickedNameOf(String? url) {
    if (!isCopyUrl(url)) return null;
    final match = _pickedName.firstMatch(Uri.parse(url!).pathSegments.last);
    return match?.group(1);
  }

  /// What the screens call [profile]'s file: its picked name, else the
  /// playlist's name (an older copy has only a number).
  static String displayName(PlaylistProfile profile) =>
      pickedNameOf(profile.m3uUrl) ?? profile.name;

  /// [name] as part of a copy's file name on any system (a transfer can go
  /// from Linux to Windows): no path separators, reserved or control
  /// characters, at most 80 characters, never empty.
  static String safeFileName(String name) {
    var out = name
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Windows drops trailing dots and spaces; a leading dot hides the file.
    out = out.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
    if (out.length > 80) {
      final ext = p.extension(out);
      final keep = ext.length < 12 ? ext : '';
      out = '${out.substring(0, 80 - keep.length).trimRight()}$keep';
    }
    return out.isEmpty ? 'playlist.m3u' : out;
  }

  /// A new copy's file for a file picked as [name] (not created yet).
  Future<File> newCopy(String name) async {
    final dir = await (await directory).create(recursive: true);
    return File(p.join(dir.path,
        '${DateTime.now().microsecondsSinceEpoch}-${safeFileName(name)}'));
  }

  /// Deletes copies no playlist uses any more, older than [age]: a file
  /// picked or sent from a phone while the app was closed before Add
  /// Playlist, a restore cut short. [age] keeps a copy that is still being
  /// made or about to be saved. Never touches anything outside the folder.
  Future<int> pruneUnused(List<PlaylistProfile> profiles,
      {Duration age = const Duration(days: 1)}) async {
    final dir = await directory;
    if (!await dir.exists()) return 0;
    final used = <String>{
      for (final profile in profiles)
        if (Uri.tryParse(profile.m3uUrl ?? '') case final uri?
            when uri.scheme == 'file' && uri.pathSegments.isNotEmpty)
          uri.pathSegments.last,
    };
    final cutoff = DateTime.now().subtract(age);
    var removed = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || used.contains(p.basename(entity.path))) continue;
      try {
        if ((await entity.lastModified()).isAfter(cutoff)) continue;
        await entity.delete();
        removed++;
      } on FileSystemException {
        // In use or already gone: the next pass tries again.
      }
    }
    return removed;
  }

  Future<Map<String, String>> export(List<PlaylistProfile> profiles) async {
    final result = <String, String>{};
    for (final profile in profiles) {
      final file = await owned(profile.m3uUrl);
      if (file != null) {
        result[profile.id] = await file
            .openRead()
            .transform(gzip.encoder)
            .transform(base64.encoder)
            .join();
      }
    }
    return result;
  }

  Future<List<PlaylistProfile>> restore(
      List<PlaylistProfile> profiles, Map data) async {
    final result = <PlaylistProfile>[];
    for (final profile in profiles) {
      final encoded = data[profile.id];
      if (encoded is! String) {
        result.add(profile);
        continue;
      }
      final dir = await (await directory).create(recursive: true);
      // The name the file was picked as goes along (Playlist Manager shows
      // it), made safe for this system.
      final picked = pickedNameOf(profile.m3uUrl);
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final output = File(p.join(dir.path,
          picked == null ? '$stamp.m3u' : '$stamp-${safeFileName(picked)}'));
      final compressed = base64.decode(encoded);
      Stream<List<int>> chunks() async* {
        for (var i = 0; i < compressed.length; i += 65536) {
          yield compressed.sublist(i, math.min(i + 65536, compressed.length));
        }
      }

      final sink = output.openWrite();
      var size = 0;
      try {
        await for (final chunk in chunks().transform(gzip.decoder)) {
          size += chunk.length;
          if (size > 256 * 1024 * 1024) {
            throw const FormatException('playlist snapshot too large');
          }
          sink.add(chunk);
        }
        await sink.close();
      } catch (_) {
        await sink.close();
        if (await output.exists()) await output.delete();
        rethrow;
      }
      result.add(profile.copyWith(m3uUrl: output.uri.toString()));
    }
    return result;
  }
}
