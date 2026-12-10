import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'phone_pairing_service.dart' show privateLanIpv4;
import 'playlist_file_import.dart';

/// Add Playlist > File on a TV box or Apple TV, which often has no file
/// picker: the QR code opens `assets/pair/upload.html` from this TV in the
/// phone's browser, the phone picks the playlist file (Downloads, Google
/// Drive, iCloud...) and sends it here over the same Wi-Fi.
///
/// Its own small server, not `PhonePairingSession`: that one reads small
/// JSON forms into memory and its internet relay keeps 8 KB blobs. This one
/// streams the raw file to disk (up to [maxBytes]), so a 100 MB list never
/// sits in memory, and never goes through the internet.
///
/// `GET /u/<token>` serves the page, `POST /u/<token>` takes the file as the
/// body (name in `X-File-Name`, URI-encoded). The token in the QR's URL is
/// the only way in. Each accepted file arrives on [files] already copied
/// and checked ([PlaylistFileImport.checked]); the server stays open for
/// another one (it replaces the first on the TV) until [stop] or [lifetime]
/// passes. Answers: 200 `{"ok":true}`, 404 wrong address, 409 a file is
/// already on its way, 410 expired, 413 `{"error":"tooLarge"}`, 422
/// `{"error":"hls" / "notPlaylist" / "empty"}`, 408 the phone stopped
/// sending for [idleTimeout].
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

  /// The longest wait for the next piece of a file being sent.
  final Duration idleTimeout;

  /// The page's HTML (tests); null = the `assets/pair/upload.html` asset.
  final String? page;

  final _files = StreamController<PickedPlaylistFile>.broadcast();

  /// Every file a phone sent, copied and checked. A file nobody listens for
  /// is deleted.
  Stream<PickedPlaylistFile> get files => _files.stream;

  /// Bytes of the file being received now; null when none is.
  final receiving = ValueNotifier<int?>(null);

  /// Becomes true when [lifetime] passed (or [stop] ran).
  final expired = ValueNotifier<bool>(false);

  late final String token = _randomToken(10);
  HttpServer? _server;
  String? _lanUrl;
  String? _html;
  Timer? _expiry;
  bool _busy = false;
  File? _partial;

  /// `http://<ip>:<port>/u/<token>`, or null when this device has no
  /// private network address a phone could reach.
  String? get lanUrl => _lanUrl;

  /// The port the server listens on (tests), null before [start].
  int? get port => _server?.port;

  /// Throws when no port can be opened.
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

  /// A file still on its way when [lifetime] ends finishes first.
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
    // A request body must be read to its end before the answer, or the
    // phone sees the connection drop instead of it.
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
          // Said up front: nothing is kept (the page checks the size
          // before sending, so only another client gets here).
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
        // Headers already sent.
      }
    } finally {
      if (!bodyRead) await _drain(req, all: false);
      await res.close().catchError((_) {});
    }
    // Only after the phone has its answer.
    if (received != null) {
      if (_files.isClosed || !_files.hasListener) {
        await _deleteQuietly(received.file);
      } else {
        _files.add(received);
      }
    }
  }

  /// Reads [req]'s body without keeping it: all of it, or (a request that
  /// was refused anyway) up to 1 MB, then the connection is cut.
  Future<void> _drain(HttpRequest req, {required bool all}) async {
    var seen = 0;
    try {
      await for (final chunk in req.timeout(idleTimeout)) {
        seen += chunk.length;
        if (!all && seen > 1 << 20) break;
      }
    } catch (_) {
      // Already read, or the phone went away.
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
    // Some browsers send a path: keep the file's own name.
    name = name.split(RegExp(r'[\\/]')).last.trim();
    if (name.length > 200) name = name.substring(name.length - 200);
    return name.isEmpty ? 'playlist.m3u' : name;
  }

  /// The checked copy, a [PlaylistFileProblem], or null when the phone
  /// stopped sending for [idleTimeout]. A file over [maxBytes] is still
  /// read to its end (so the phone gets the answer), keeping nothing.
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
      // pruneUnused takes it later.
    }
  }

  static final _rng = Random.secure();

  /// Short, unambiguous (no 0/O/1/l), so the address can be typed by hand.
  static String _randomToken(int n) {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    return List.generate(n, (_) => alphabet[_rng.nextInt(alphabet.length)])
        .join();
  }
}
