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

class PickedPlaylistFile {
  const PickedPlaylistFile(
      {required this.file, required this.name, required this.size});

  final File file;

  final String name;
  final int size;

  String get suggestedName {
    final base = p.basenameWithoutExtension(name).trim();
    return base.isEmpty ? name : base;
  }
}

enum PlaylistFileProblem { empty, tooLarge, hls, notPlaylist }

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

class PlaylistFileImport {
  PlaylistFileImport({Directory? destination, this.picker})
      : local = LocalPlaylistFiles(destination: destination);

  final LocalPlaylistFiles local;

  final Future<({String path, String name})?> Function()? picker;

  static const _channel = MethodChannel('com.nox.nox_iptv/storage_import');

  static const maxBytes = 200 * 1024 * 1024;

  static const _scanBytes = 4 * 1024 * 1024;

  bool get canPick => picker != null || !isAppleTv;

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

  static Future<PlaylistFileProblem?> problemOf(File file) async {
    final length = await file.length();
    if (length == 0) return PlaylistFileProblem.empty;
    if (length > maxBytes) return PlaylistFileProblem.tooLarge;

    final lines = file
        .openRead(0, length < _scanBytes ? length : _scanBytes)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    var seen = false;
    await for (final raw in lines) {

      final line = raw.trim();
      if (line.isEmpty) continue;
      seen = true;
      if (line.startsWith('#EXTINF')) return null;
      if (line.startsWith('#EXT-X-')) return PlaylistFileProblem.hls;
    }
    return seen ? PlaylistFileProblem.notPlaylist : PlaylistFileProblem.empty;
  }

  Future<void> discard(PickedPlaylistFile picked) => _delete(picked.file);

  Future<void> pruneUnused(List<PlaylistProfile> profiles) async {
    try {
      await local.pruneUnused(profiles);
    } catch (_) {

    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {

    }
  }

  static String sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024) {
      final mb = bytes / (1024 * 1024);
      return '${mb >= 100 ? mb.round() : mb.toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).ceil()} KB';
  }
}
