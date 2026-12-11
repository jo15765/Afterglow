import 'package:cached_network_image/cached_network_image.dart';

import 'package:file/file.dart' hide FileSystem;
import 'package:file/local.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'image_diagnostics.dart';
import 'package:path_provider/path_provider.dart';

final CacheManager persistentImageCacheManager = CacheManager(
  Config('noxplayer_posters',
      fileService: DiagnosticImageFileService(),
      stalePeriod: const Duration(days: 60),
      maxNrOfCacheObjects: 1500,
      fileSystem: _PersistentFileSystem('noxplayer_posters')),
);

CacheManager persistentCacheManager(String key,
        {required int maxFiles, required Duration stale}) =>
    CacheManager(Config(key,
        stalePeriod: stale,
        maxNrOfCacheObjects: maxFiles,
        fileSystem: _PersistentFileSystem(key)));

Future<int> persistentCacheBytes(String key) async {
  final String base;
  try {
    base = (await getApplicationSupportDirectory()).path;
  } catch (_) {
    return 0;
  }
  final directory = const LocalFileSystem().directory(p.join(base, key));
  if (!await directory.exists()) return 0;
  var total = 0;
  await for (final entry
      in directory.list(recursive: true, followLinks: false)) {
    if (entry is File) {
      try {
        total += await entry.length();
      } catch (_) {

      }
    }
  }
  return total;
}

class _PersistentFileSystem implements FileSystem {
  _PersistentFileSystem(this._cacheKey)
      : _fileDir = _createDirectory(_cacheKey) {

    _fileDir.ignore();
  }

  final String _cacheKey;
  final Future<Directory> _fileDir;

  static Future<Directory> _createDirectory(String key) async {
    final baseDir = await getApplicationSupportDirectory();
    final path = p.join(baseDir.path, key);
    const fs = LocalFileSystem();
    final directory = fs.directory(path);
    await directory.create(recursive: true);
    return directory;
  }

  @override
  Future<File> createFile(String name) async {
    final directory = await _fileDir;
    if (!(await directory.exists())) {
      await _createDirectory(_cacheKey);
    }
    return directory.childFile(name);
  }
}
