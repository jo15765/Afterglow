import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/playlist_profile.dart';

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

    final realDir = await Directory(dir).resolveSymbolicLinks();
    if (!p.isWithin(realDir, await file.resolveSymbolicLinks())) return null;
    return file;
  }

  Future<void> delete(String? url) async => (await owned(url))?.delete();

  static bool isCopyUrl(String? url) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'file') return false;
    final parts = uri.pathSegments;
    return parts.length >= 2 && parts[parts.length - 2] == folderName;
  }

  static bool isLocalCopy(Object? url) {
    if (url is! String || !isCopyUrl(url)) return false;
    try {
      return File.fromUri(Uri.parse(url)).existsSync();
    } catch (_) {
      return false;
    }
  }

  static bool isDeviceOnlyEntry(Object? entry) =>
      entry is Map &&
      entry['mode'] != 'xtream' &&
      (entry['localFile'] == true || isLocalCopy(entry['m3uUrl']));

  static bool isFilePlaylist(PlaylistProfile profile) =>
      !profile.isXtream && (profile.localFile || isCopyUrl(profile.m3uUrl));

  static final _pickedName = RegExp(r'^\d{10,}-(.+)$');

  static String? pickedNameOf(String? url) {
    if (!isCopyUrl(url)) return null;
    final match = _pickedName.firstMatch(Uri.parse(url!).pathSegments.last);
    return match?.group(1);
  }

  static String displayName(PlaylistProfile profile) =>
      pickedNameOf(profile.m3uUrl) ?? profile.name;

  static String safeFileName(String name) {
    var out = name
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    out = out.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
    if (out.length > 80) {
      final ext = p.extension(out);
      final keep = ext.length < 12 ? ext : '';
      out = '${out.substring(0, 80 - keep.length).trimRight()}$keep';
    }
    return out.isEmpty ? 'playlist.m3u' : out;
  }

  Future<File> newCopy(String name) async {
    final dir = await (await directory).create(recursive: true);
    return File(p.join(dir.path,
        '${DateTime.now().microsecondsSinceEpoch}-${safeFileName(name)}'));
  }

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
