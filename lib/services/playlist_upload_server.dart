import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'phone_pairing_service.dart' show privateLanIpv4;
import 'playlist_file_import.dart';

class PlaylistUploadServer {
  PlaylistUploadServer({
    PlaylistFileImport? files,
    this.lifetime = const Duration(minutes: 15),
    this.maxBytes = PlaylistFileImport.maxBytes,
    this.idleTimeout = const Duration(seconds: 30),
    this.page,
  }) : _import = files ?? PlaylistFileImport();

  final PlaylistFileImport _import;
  final Duration lifetime;
  final int maxBytes;

  final Duration idleTimeout;

  final String? page;

  final _files = StreamController<PickedPlaylistFile>.broadcast();

  Stream<PickedPlaylistFile> get files => _files.stream;

  final receiving = ValueNotifier<int?>(null);

  final expired = ValueNotifier<bool>(false);

  late final String token = _randomToken(10);
  HttpServer? _server;
  String? _lanUrl;
  String? _html;
  Timer? _expiry;
  bool _busy = false;
  File? _partial;

  String? get lanUrl => _lanUrl;

  int? get port => _server?.port;

  Future<void> start() async {
    final template =
        page ?? await rootBundle.loadString('assets/pair/upload.html');
    _html = template.replaceAll('__MAX_BYTES__', '$maxBytes');
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server = server;
    _expiry = Timer(lifetime, _expire);
    server.listen(_handle, onError: (Object e) {
      debugPrint('PlaylistUpload: server error $e');
    });
    final ip = await privateLanIpv4();
    if (ip != null) _lanUrl = 'http://${ip.address}:${server.port}/u/$token';
  }

  void _expire() {
    if (_busy) {
      _expiry = Timer(const Duration(minutes: 1), _expire);
      return;
    }
    unawaited(stop());
  }

  Future<void> stop() async {
    _expiry?.cancel();
    expired.value = true;
    final server = _server;
    _server = null;
    await server?.close(force: true);
    final partial = _partial;
    _partial = null;
    if (partial != null) await _deleteQuietly(partial);
    if (!_files.isClosed) await _files.close();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff');
    PickedPlaylistFile? received;

    var bodyRead = req.method != 'POST';
    try {
      if (req.uri.path != '/u/$token') {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      if (expired.value) {
        res.statusCode = HttpStatus.gone;
        return;
      }
      if (req.method == 'GET') {
        res.headers.contentType = ContentType.html;
        res.write(_html ?? '');
        return;
      }
      if (req.method != 'POST') {
        res.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      if (_busy) {
        res.statusCode = HttpStatus.conflict;
        return;
      }
      _busy = true;
      try {
        if (req.contentLength > maxBytes) {

          await _drain(req, all: true);
          bodyRead = true;
          _json(res, HttpStatus.requestEntityTooLarge, 'tooLarge');
          return;
        }
        final outcome = await _receive(req, _nameOf(req));
        bodyRead = true;
        switch (outcome) {
          case final PickedPlaylistFile file:
            received = file;
            _json(res, HttpStatus.ok, null);
          case PlaylistFileProblem.tooLarge:
            _json(res, HttpStatus.requestEntityTooLarge, 'tooLarge');
          case final PlaylistFileProblem problem:
            _json(res, HttpStatus.unprocessableEntity, problem.name);
          default:
            res.statusCode = HttpStatus.requestTimeout;
        }
      } finally {
        _busy = false;
        receiving.value = null;
      }
    } catch (e) {
      debugPrint('PlaylistUpload: failed ($e)');
      try {
        res.statusCode = HttpStatus.internalServerError;
      } catch (_) {

      }
    } finally {
      if (!bodyRead) await _drain(req, all: false);
      await res.close().catchError((_) {});
    }

    if (received != null) {
      if (_files.isClosed || !_files.hasListener) {
        await _deleteQuietly(received.file);
      } else {
        _files.add(received);
      }
    }
  }

  Future<void> _drain(HttpRequest req, {required bool all}) async {
    var seen = 0;
    try {
      await for (final chunk in req.timeout(idleTimeout)) {
        seen += chunk.length;
        if (!all && seen > 1 << 20) break;
      }
    } catch (_) {

    }
  }

  static void _json(HttpResponse res, int status, String? error) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(error == null ? {'ok': true} : {'error': error}));
  }

  static String _nameOf(HttpRequest req) {
    final raw = req.headers.value('x-file-name') ?? '';
    String name;
    try {
      name = Uri.decodeComponent(raw);
    } catch (_) {
      name = raw;
    }

    name = name.split(RegExp(r'[\\/]')).last.trim();
    if (name.length > 200) name = name.substring(name.length - 200);
    return name.isEmpty ? 'playlist.m3u' : name;
  }

  Future<Object?> _receive(HttpRequest req, String name) async {
    final target = await _import.local.newCopy(name);
    _partial = target;
    var lastReport = DateTime.now();
    try {
      final ({int bytes, bool tooLarge}) written;
      try {
        written = await PlaylistFileImport.write(
            req.timeout(idleTimeout), target,
            max: maxBytes, drainWhenTooLarge: true, onProgress: (bytes) {
          final now = DateTime.now();
          if (now.difference(lastReport).inMilliseconds >= 300) {
            lastReport = now;
            receiving.value = bytes;
          }
        });
      } catch (_) {
        await _deleteQuietly(target);
        rethrow;
      }
      if (written.tooLarge) {
        await _deleteQuietly(target);
        return PlaylistFileProblem.tooLarge;
      }
      return await _import.checked(target, name);
    } on PlaylistFileException catch (e) {
      return e.problem;
    } on TimeoutException {
      return null;
    } finally {
      if (identical(_partial, target)) _partial = null;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {

    }
  }

  static final _rng = Random.secure();

  static String _randomToken(int n) {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    return List.generate(n, (_) => alphabet[_rng.nextInt(alphabet.length)])
        .join();
  }
}
