import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../l10n/l10n.dart';
import '../models/playlist_profile.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'local_playlist_files.dart';

/// A playlist file copied into the app ([LocalPlaylistFiles]) and checked
/// ([PlaylistFileImport.problemOf]), waiting for Add Playlist.
class PickedPlaylistFile {
  const PickedPlaylistFile(
      {required this.file, required this.name, required this.size});

  /// The copy, in the app's `imported_playlists` folder.
  final File file;

  /// The file's name as picked (Downloads/channels.m3u = `channels.m3u`).
  final String name;
  final int size;

  /// The playlist's name to suggest: the file's, without its extension.
  String get suggestedName {
    final base = p.basenameWithoutExtension(name).trim();
    return base.isEmpty ? name : base;
  }
}

enum PlaylistFileProblem { empty, tooLarge, hls, notPlaylist }

/// Why a picked or uploaded file can't be a playlist.
class PlaylistFileException implements Exception {
  const PlaylistFileException(this.problem);
  final PlaylistFileProblem problem;

  String get message => switch (problem) {
        PlaylistFileProblem.empty => tr('This file is empty.'),
        PlaylistFileProblem.tooLarge => tr(
            'This file is too big (over {mb} MB).',
            {'mb': PlaylistFileImport.maxBytes >> 20}),
        PlaylistFileProblem.hls =>
          tr('This file is one stream (HLS), not a list of channels.'),
        PlaylistFileProblem.notPlaylist =>
          tr('This is not a channel playlist. Choose an M3U file.'),
      };

  @override
  String toString() => 'PlaylistFileException(${problem.name})';
}

/// Add Playlist > File: the playlist comes from a file instead of a link
/// (owner, 2026-12-05: Discord "upload local playlist files from phone or
/// cloud"). The file is copied into the app when it is picked, so the
/// playlist keeps working after the original moves, and Update Content
/// reads that copy again. It stays on this device: cloud sync leaves it out
/// (`StorageService.exportForSync`), Transfer and backups take it along.
///
/// [pick]: Android through `LocalImportStore.pickFile` (the system picker:
/// Downloads, Google Drive...; `NO_PICKER` on a box without one) and a
/// streamed copy (`copyImportFile`: file_selector_android reads the whole
/// file into memory); iPhone, Mac, Windows and Linux through file_selector.
/// Apple TV has no picker ([canPick]): a phone sends the file instead
/// (`PlaylistUploadServer`).
class PlaylistFileImport {
  PlaylistFileImport({Directory? destination, this.picker})
      : local = LocalPlaylistFiles(destination: destination);

  final LocalPlaylistFiles local;

  /// Tests: stands in for the system picker (returns the picked file's
  /// path and name, null = cancelled).
  final Future<({String path, String name})?> Function()? picker;

  static const _channel = MethodChannel('com.nox.nox_iptv/storage_import');

  /// Larger than any real channel list (the biggest seen were ~100 MB);
  /// a Transfer or backup restore takes up to 256 MB.
  static const maxBytes = 200 * 1024 * 1024;

  /// How far [problemOf] reads for the first channel.
  static const _scanBytes = 4 * 1024 * 1024;

  /// A system file picker can exist here (Android tries and may answer
  /// `NO_PICKER`). Apple TV: none.
  bool get canPick => picker != null || !isAppleTv;

  /// The picked file, copied and checked; null when the viewer cancelled.
  /// Throws [PlaylistFileException], or a [PlatformException] (`NO_PICKER`:
  /// this Android device has no file picker).
  Future<PickedPlaylistFile?> pick() async {
    final fake = picker;
    if (fake != null) {
      final picked = await fake();
      if (picked == null) return null;
      return _copyFrom(File(picked.path).openRead(),
          await File(picked.path).length(), picked.name);
    }
    if (Platform.isAndroid) return _pickAndroid();
    final file = await openFile(acceptedTypeGroups: [
      XTypeGroup(label: tr('Playlists'), extensions: const [
        'm3u',
        'm3u8',
        'txt'
      ], uniformTypeIdentifiers: const [
        'public.m3u-playlist',
        'public.plain-text'
      ]),
      // A list saved without its extension, or with another one: any file
      // (on iPhone and Mac this is the only filter that counts).
      XTypeGroup(label: tr('All files')),
    ]);
    if (file == null) return null;
    final name = file.name.isNotEmpty ? file.name : p.basename(file.path);
    return _copyFrom(file.openRead(), await file.length(), name);
  }

  Future<PickedPlaylistFile?> _pickAndroid() async {
    final picked = await _channel.invokeMapMethod<String, dynamic>('pickFile');
    if (picked == null) return null;
    final uri = picked['uri'] as String;
    var name = (picked['name'] as String? ?? '').trim();
    if (name.isEmpty) name = 'playlist.m3u';
    final size = (picked['size'] as num?)?.toInt() ?? -1;
    if (size > maxBytes) {
      throw const PlaylistFileException(PlaylistFileProblem.tooLarge);
    }
    final target = await local.newCopy(name);
    try {
      await _channel.invokeMethod('copyImportFile',
          {'uri': uri, 'target': target.path, 'maxBytes': maxBytes});
    } on PlatformException catch (e) {
      await _delete(target);
      if (e.code == 'TOO_LARGE') {
        throw const PlaylistFileException(PlaylistFileProblem.tooLarge);
      }
      rethrow;
    }
    return checked(target, name);
  }

  /// Copies [bytes] (a file of [length] bytes, -1 = unknown) into a new
  /// copy named after [name], then [checked].
  Future<PickedPlaylistFile> _copyFrom(
      Stream<List<int>> bytes, int length, String name) async {
    if (length > maxBytes) {
      throw const PlaylistFileException(PlaylistFileProblem.tooLarge);
    }
    final target = await local.newCopy(name);
    try {
      if ((await write(bytes, target, max: maxBytes)).tooLarge) {
        throw const PlaylistFileException(PlaylistFileProblem.tooLarge);
      }
    } catch (_) {
      await _delete(target);
      rethrow;
    }
    return checked(target, name);
  }

  /// Writes [bytes] into [target], up to [max] bytes: past that it stops
  /// (or, [drainWhenTooLarge], reads on to the end keeping nothing more) and
  /// says so. Each write is awaited, so a fast sender waits for the disk
  /// instead of piling up in memory. The file is closed before this
  /// returns or throws: Windows can't delete a file that is still open.
  static Future<({int bytes, bool tooLarge})> write(
      Stream<List<int>> bytes, File target,
      {required int max,
      bool drainWhenTooLarge = false,
      void Function(int written)? onProgress}) async {
    final out = await target.open(mode: FileMode.write);
    final pending = BytesBuilder();
    var written = 0;
    var tooLarge = false;
    try {
      await for (final chunk in bytes) {
        written += chunk.length;
        if (tooLarge || written > max) {
          tooLarge = true;
          if (drainWhenTooLarge) continue;
          break;
        }
        pending.add(chunk);
        if (pending.length >= 512 * 1024) {
          await out.writeFrom(pending.takeBytes());
        }
        onProgress?.call(written);
      }
      if (!tooLarge && pending.isNotEmpty) {
        await out.writeFrom(pending.takeBytes());
      }
    } finally {
      await out.close();
    }
    return (bytes: written, tooLarge: tooLarge);
  }

  /// [copy] as a picked playlist when [problemOf] finds nothing wrong;
  /// otherwise it is deleted and a [PlaylistFileException] thrown.
  Future<PickedPlaylistFile> checked(File copy, String name) async {
    final PlaylistFileProblem? problem;
    try {
      problem = await problemOf(copy);
    } catch (_) {
      await _delete(copy);
      rethrow;
    }
    if (problem != null) {
      await _delete(copy);
      throw PlaylistFileException(problem);
    }
    return PickedPlaylistFile(
        file: copy, name: name, size: await copy.length());
  }

  /// Null when [file] looks like a channel playlist: an `#EXTINF` entry in
  /// its first 4 MB before any `#EXT-X-` tag. An HLS manifest (one stream's
  /// segments or qualities) has its `#EXT-X-` tags first; a web page, a
  /// JSON file or a video has no `#EXTINF` at all. A light check on purpose:
  /// the full list is only read by the load after Add Playlist, in the
  /// background (Import from storage parses everything on the UI isolate).
  static Future<PlaylistFileProblem?> problemOf(File file) async {
    final length = await file.length();
    if (length == 0) return PlaylistFileProblem.empty;
    if (length > maxBytes) return PlaylistFileProblem.tooLarge;
    // A byte range, so a file without line breaks (a video) can't make one
    // endless line.
    final lines = file
        .openRead(0, length < _scanBytes ? length : _scanBytes)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    var seen = false;
    await for (final raw in lines) {
      // trim() also drops a byte order mark.
      final line = raw.trim();
      if (line.isEmpty) continue;
      seen = true;
      if (line.startsWith('#EXTINF')) return null;
      if (line.startsWith('#EXT-X-')) return PlaylistFileProblem.hls;
    }
    return seen ? PlaylistFileProblem.notPlaylist : PlaylistFileProblem.empty;
  }

  /// Deletes a copy Add Playlist didn't keep (another file picked, the
  /// screen left without adding).
  Future<void> discard(PickedPlaylistFile picked) => _delete(picked.file);

  /// Copies no playlist uses any more ([LocalPlaylistFiles.pruneUnused]).
  Future<void> pruneUnused(List<PlaylistProfile> profiles) async {
    try {
      await local.pruneUnused(profiles);
    } catch (_) {
      // Housekeeping only.
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Already gone or in use: pruneUnused takes it later.
    }
  }

  /// 12.3 MB / 840 KB, for the file's line on screen.
  static String sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024) {
      final mb = bytes / (1024 * 1024);
      return '${mb >= 100 ? mb.round() : mb.toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).ceil()} KB';
  }
}
