// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'smb/smb2_client.dart';

/// A place in a share: `smb://host[:port]/share/a/b.mkv`.
class SmbPlace {
  const SmbPlace(this.host, this.port, this.share, this.path);

  final String host;
  final int port;
  final String share;

  /// Inside the share, with backslashes; '' = its root.
  final String path;

  static SmbPlace? parse(String url) {
    if (!url.startsWith(NetworkShare.scheme)) return null;
    final parts = url
        .substring(NetworkShare.scheme.length)
        .split('/')
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length < 2) return null;
    var host = parts[0];
    var port = 445;
    final colon = host.lastIndexOf(':');
    if (colon > 0 && int.tryParse(host.substring(colon + 1)) != null) {
      port = int.parse(host.substring(colon + 1));
      host = host.substring(0, colon);
    }
    return SmbPlace(host, port, parts[1], parts.skip(2).join('\\'));
  }

  String get key => '${host.toLowerCase()}:$port/${share.toLowerCase()}';
}

/// Apple TV and iPhone's side of RecordingService's network folder calls
/// (Android: NetworkFolder.kt, Windows: DesktopRecorder), browse and play
/// only: these devices neither record nor download. Same method names and
/// replies: `networkFolder` (the saved login), `testNetworkFolder`,
/// `networkList`, `playUrl`, `deleteFile`; anything else answers null.
///
/// The share is read with [Smb2Client]. A file plays through a local web
/// server (`http://127.0.0.1:<port>/smb/<token>.<ext>`) that answers byte
/// ranges from the share, so mpv plays and seeks it like any web file.
class NetworkShare {
  NetworkShare({
    Future<Smb2Client> Function(SmbPlace place, Map<String, dynamic>? login)?
        connect,
  }) : _connectWith = connect ?? _defaultConnect;

  static final instance = NetworkShare();

  static const scheme = 'smb://';
  static const detailsDir = '.vespertv';
  static const _video = {'mkv', 'mp4', 'm4v', 'avi', 'ts', 'webm', 'mov'};

  /// A connection nobody used for this long is closed.
  static const idleClose = Duration(seconds: 90);

  final Future<Smb2Client> Function(SmbPlace, Map<String, dynamic>?)
      _connectWith;

  /// The saved network folder (NetworkFolderConfig's JSON).
  Map<String, dynamic>? _config;

  final _clients = <String, _Pooled>{};
  Timer? _sweep;
  HttpServer? _server;
  final _served = <String, String>{};

  static Future<Smb2Client> _defaultConnect(
          SmbPlace p, Map<String, dynamic>? login) =>
      Smb2Client.connect(
        host: p.host,
        port: p.port,
        share: p.share,
        user: '${login?['user'] ?? ''}',
        password: '${login?['password'] ?? ''}',
        domain: '${login?['domain'] ?? ''}',
      );

  Future<Object?> invoke(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'networkFolder':
        final config = args['config'];
        _config = config is String
            ? Map<String, dynamic>.from(jsonDecode(config) as Map)
            : null;
        await _closeAll();
        return null;
      case 'testNetworkFolder':
        final config = args['config'];
        if (config is! String) return {'ok': false, 'error': 'failed'};
        return test(Map<String, dynamic>.from(jsonDecode(config) as Map));
      case 'networkList':
        return list();
      case 'playUrl':
        return playUrl('${args['path']}');
      case 'deleteFile':
        return delete('${args['path']}');
      default:
        return null;
    }
  }

  /// `smb://host/share/folder` of [c].
  static String baseOf(Map<String, dynamic> c) {
    final folder = '${c['folder'] ?? ''}';
    return '$scheme${c['host']}/${c['share']}'
        '${folder.isEmpty ? '' : '/$folder'}';
  }

  /// The saved login when [p] is in the saved folder's share, else none
  /// (guest).
  Map<String, dynamic>? _loginFor(SmbPlace p) {
    final c = _config;
    if (c == null) return null;
    final saved = SmbPlace.parse(baseOf(c));
    return saved != null && saved.key == p.key ? c : null;
  }

  // ------------------------------------------------------------- clients

  Future<Smb2Client> _client(SmbPlace p) async {
    final pooled = _clients[p.key];
    if (pooled != null) {
      try {
        final c = await pooled.client;
        if (!c.isClosed) {
          pooled.lastUse = DateTime.now();
          return c;
        }
      } catch (_) {}
      _clients.remove(p.key);
    }
    final next = _Pooled(_connectWith(p, _loginFor(p)));
    _clients[p.key] = next;
    _sweep ??= Timer.periodic(const Duration(seconds: 30), (_) => _closeIdle());
    try {
      final c = await next.client;
      debugPrint('NetworkShare: connected (SMB '
          '${c.dialect == 0x0210 ? '2.1' : '2.0.2'}, reads of '
          '${c.readChunk ~/ 1024} KB)');
      return c;
    } catch (e) {
      if (identical(_clients[p.key], next)) _clients.remove(p.key);
      rethrow;
    }
  }

  void _drop(SmbPlace p) {
    final pooled = _clients.remove(p.key);
    pooled?.client.then((c) => c.close(), onError: (_) {});
  }

  void _closeIdle() {
    final now = DateTime.now();
    for (final e in _clients.entries.toList()) {
      if (e.value.leases == 0 && now.difference(e.value.lastUse) > idleClose) {
        _clients.remove(e.key);
        e.value.client.then((c) => c.close(), onError: (_) {});
      }
    }
    if (_clients.isEmpty) {
      _sweep?.cancel();
      _sweep = null;
    }
  }

  Future<void> _closeAll() async {
    final all = _clients.values.toList();
    _clients.clear();
    for (final p in all) {
      try {
        await (await p.client).close();
      } catch (_) {}
    }
  }

  /// Runs [job] on a connection to [p]'s share; a connection that went
  /// away (the Apple TV slept, the computer restarted) is made again once.
  Future<T> _with<T>(SmbPlace p, Future<T> Function(Smb2Client c) job) async {
    for (var attempt = 0;; attempt++) {
      final c = await _client(p);
      final pooled = _clients[p.key];
      pooled?.leases++;
      try {
        return await job(c);
      } catch (e) {
        if (attempt == 0 && _connectionLost(e)) {
          _drop(p);
          continue;
        }
        rethrow;
      } finally {
        pooled?.leases--;
        pooled?.lastUse = DateTime.now();
      }
    }
  }

  static bool _connectionLost(Object e) =>
      e is SocketException ||
      (e is SmbException && e.status == 0 && !e.timedOut);

  // ---------------------------------------------------------------- calls

  /// Settings' Test button: signs in, finds the folder, reads the space.
  /// Nothing is written (these devices only read the folder).
  Future<Map<String, Object?>> test(Map<String, dynamic> c) async {
    final p = SmbPlace.parse(baseOf(c));
    if (p == null) return {'ok': false, 'error': 'failed'};
    Smb2Client? client;
    try {
      client = await _connectWith(p, c);
      if (p.path.isNotEmpty && !await client.folderExists(p.path)) {
        return {'ok': false, 'error': folderMissing};
      }
      final s = await client.space();
      debugPrint('NetworkShare: test OK');
      return {
        'ok': true,
        if (s != null) 'free': s.free,
        if (s != null) 'total': s.total,
      };
    } catch (e) {
      debugPrint('NetworkShare: test failed: ${logReason(e)}');
      return {'ok': false, 'error': describe(e)};
    } finally {
      await client?.close();
    }
  }

  /// Every video in the folder (3 folders deep) with the details another
  /// device wrote beside it: `{files: json}` or `{error: reason}`.
  Future<Map<String, Object?>> list() async {
    final c = _config;
    if (c == null) return {'error': 'No network folder'};
    final base = baseOf(c);
    final p = SmbPlace.parse(base);
    if (p == null) return {'error': 'failed'};
    final sw = Stopwatch()..start();
    try {
      final out = await _with(p, (client) async {
        final out = <Map<String, Object?>>[];
        Future<void> walk(String dir, String url, int depth) async {
          final entries = await client.list(dir);
          final details = <String, String>{};
          if (entries.any((e) => e.directory && e.name == detailsDir)) {
            final dd = dir.isEmpty ? detailsDir : '$dir\\$detailsDir';
            for (final d in await client.list(dd)) {
              if (d.directory ||
                  !d.name.endsWith('.json') ||
                  d.size > 64 * 1024) {
                continue;
              }
              try {
                final text = await _readAll(client, '$dd\\${d.name}');
                details[d.name.substring(0, d.name.length - 5)] = text;
              } catch (_) {}
            }
          }
          for (final e in entries) {
            if (e.name.startsWith('.')) continue;
            final child = '$url/${e.name}';
            if (e.directory) {
              if (depth < 3) {
                await walk(
                    dir.isEmpty ? e.name : '$dir\\${e.name}', child, depth + 1);
              }
              continue;
            }
            final dot = e.name.lastIndexOf('.');
            final ext = dot < 0 ? '' : e.name.substring(dot + 1).toLowerCase();
            if (!_video.contains(ext)) continue;
            out.add({
              'path': child,
              'name': e.name,
              'size': e.size,
              'modified': e.modified.millisecondsSinceEpoch,
              if (details[e.name] case final d?) 'details': d,
            });
          }
        }

        if (p.path.isNotEmpty && !await client.folderExists(p.path)) {
          throw SmbException('folder', status: 0xC0000034);
        }
        await walk(p.path, base, 0);
        return out;
      }).timeout(const Duration(seconds: 60));
      debugPrint('NetworkShare: ${out.length} video(s) in the folder '
          '(${sw.elapsedMilliseconds} ms)');
      return {'files': jsonEncode(out)};
    } catch (e) {
      debugPrint('NetworkShare: list failed: ${logReason(e)}');
      return {'error': describe(e)};
    }
  }

  static Future<String> _readAll(Smb2Client c, String path) async {
    final h = await c.openFile(path);
    try {
      final b = BytesBuilder(copy: false);
      while (b.length < h.size) {
        final part = await c.read(h, b.length, h.size - b.length);
        if (part.isEmpty) break;
        b.add(part);
      }
      return utf8.decode(b.takeBytes(), allowMalformed: true);
    } finally {
      await c.closeFile(h);
    }
  }

  /// Deletes [url] from the share; true when it's gone.
  Future<bool> delete(String url) async {
    final p = SmbPlace.parse(url);
    if (p == null) return false;
    try {
      final gone = await _with(p, (c) => c.delete(p.path));
      debugPrint('NetworkShare: delete ${gone ? 'done' : '(not there)'}');
      return true;
    } catch (e) {
      debugPrint('NetworkShare: delete failed: ${logReason(e)}');
      return false;
    }
  }

  // ------------------------------------------------------------- playback

  /// A local address mpv opens for [url]; seeks are byte ranges.
  Future<String> playUrl(String url) async {
    final s = await _ensureServer();
    final token =
        List.generate(12, (_) => _rng.nextInt(36).toRadixString(36)).join();
    if (_served.length >= 20) _served.remove(_served.keys.first);
    _served[token] = url;
    final dot = url.lastIndexOf('.');
    final ext = dot < 0 ? 'mkv' : url.substring(dot + 1).toLowerCase();
    return 'http://127.0.0.1:${s.port}/smb/$token.$ext';
  }

  static final _rng = Random.secure();

  /// Two opens at once (AetherEngine, then mpv on Automatic) share one
  /// check / start.
  Future<HttpServer>? _starting;

  Future<HttpServer> _ensureServer() =>
      _starting ??= _serverThatAnswers().whenComplete(() => _starting = null);

  Future<HttpServer> _serverThatAnswers() async {
    final s = _server;
    if (s != null) {
      // tvOS / iOS can take the listening socket back while the app is in
      // the background without the server's stream ever ending: the next
      // play got a dead address ("Could not connect to the server" in
      // 12 ms; owner's Apple TV 1167, LOG-44HN2X, after a visit to the
      // Apple TV's Settings). Ask it first; a server that doesn't answer is
      // replaced. A closed one throws on `port`.
      int? port;
      try {
        port = s.port;
      } catch (_) {}
      if (port != null && await answers(port)) return s;
      debugPrint('NetworkShare: player server on 127.0.0.1:${port ?? '?'} '
          'stopped answering (the app was in the background), new one');
      if (identical(_server, s)) _server = null;
      try {
        unawaited(s.close(force: true).catchError((Object _) {}));
      } catch (_) {}
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    // iOS / tvOS may take a listening socket back while the app is in the
    // background: the next play then starts a new server.
    void gone() {
      if (identical(_server, server)) _server = null;
    }

    server.listen((req) => unawaited(_serve(req)),
        onError: (Object _) => gone(), onDone: gone);
    _server = server;
    debugPrint('NetworkShare: player server on 127.0.0.1:${server.port}');
    return server;
  }

  /// Tests: the player server as tvOS leaves it after the background (an
  /// object whose port no longer answers, its stream never ended).
  @visibleForTesting
  set debugServer(HttpServer? server) => _server = server;

  /// Whether something still accepts connections on 127.0.0.1:[port].
  @visibleForTesting
  static Future<bool> answers(int port,
      {Duration timeout = const Duration(milliseconds: 400)}) async {
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static String mimeOf(String url) =>
      switch (url.substring(url.lastIndexOf('.') + 1).toLowerCase()) {
        'mkv' => 'video/x-matroska',
        'mp4' || 'm4v' => 'video/mp4',
        'avi' => 'video/x-msvideo',
        'webm' => 'video/webm',
        'mov' => 'video/quicktime',
        'ts' => 'video/mp2t',
        _ => 'application/octet-stream',
      };

  /// `bytes=a-b`, `bytes=a-`, `bytes=-n` against [size]: the first byte
  /// and the end (exclusive); null = not satisfiable.
  static (int, int)? parseRange(String? header, int size) {
    if (header == null || !header.startsWith('bytes=')) return (0, size);
    final spec = header.substring(6).split(',').first.trim();
    final dash = spec.indexOf('-');
    if (dash < 0) return (0, size);
    final a = spec.substring(0, dash).trim();
    final b = spec.substring(dash + 1).trim();
    if (a.isEmpty) {
      final n = int.tryParse(b);
      if (n == null || n <= 0) return null;
      return (max(0, size - n), size);
    }
    final start = int.tryParse(a);
    if (start == null || start >= size) return null;
    final end = b.isEmpty ? size : min(size, (int.tryParse(b) ?? size - 1) + 1);
    if (end <= start) return null;
    return (start, end);
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    final segs = req.uri.pathSegments;
    final name = segs.isEmpty ? '' : segs.last;
    final url = _served[name.split('.').first];
    final p = url == null ? null : SmbPlace.parse(url);
    if (p == null || segs.length != 2 || segs.first != 'smb') {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final pooledKey = p.key;
    _Pooled? pooled;
    Smb2Client? client;
    SmbHandle? handle;
    try {
      // Open the file (a lost connection is made again once).
      for (var attempt = 0;; attempt++) {
        client = await _client(p);
        try {
          handle = await client.openFile(p.path);
          break;
        } catch (e) {
          if (attempt == 0 && _connectionLost(e)) {
            _drop(p);
            continue;
          }
          rethrow;
        }
      }
      pooled = _clients[pooledKey];
      pooled?.leases++;
      final size = handle.size;
      final range =
          parseRange(req.headers.value(HttpHeaders.rangeHeader), size);
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.contentType = ContentType.parse(mimeOf(url!));
      if (range == null) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        await res.close();
        return;
      }
      final (start, end) = range;
      final partial = req.headers.value(HttpHeaders.rangeHeader) != null;
      res.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
      if (partial) {
        res.headers.set(
            HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$size');
      }
      res.contentLength = end - start;
      if (req.method == 'HEAD') {
        await res.close();
        return;
      }
      await res.addStream(_bytes(p, client, handle, start, end));
      await res.close();
    } catch (e) {
      if (e is! HttpException && e is! SocketException) {
        debugPrint('NetworkShare: play failed: ${logReason(e)}');
      }
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    } finally {
      if (handle != null && client != null && !client.isClosed) {
        unawaited(client.closeFile(handle));
      }
      if (pooled != null) {
        pooled.leases--;
        pooled.lastUse = DateTime.now();
      }
    }
  }

  /// [start]..[end] of the open file, one read ahead of the one written
  /// out. A lost connection is made again once and the file reopened.
  Stream<List<int>> _bytes(SmbPlace p, Smb2Client client, SmbHandle handle,
      int start, int end) async* {
    var c = client;
    var h = handle;
    var pos = start;
    var retried = false;
    Future<Uint8List>? ahead;
    var aheadAt = -1;
    try {
      while (pos < end) {
        final want = min(c.readChunk, end - pos);
        final Future<Uint8List> now =
            ahead != null && aheadAt == pos ? ahead : c.read(h, pos, want);
        ahead = null;
        final nextAt = pos + want;
        if (nextAt < end) {
          aheadAt = nextAt;
          ahead = c.read(h, nextAt, min(c.readChunk, end - nextAt));
        }
        Uint8List data;
        try {
          data = await now;
        } catch (e) {
          ahead?.ignore();
          ahead = null;
          if (retried || !_connectionLost(e)) rethrow;
          retried = true;
          _drop(p);
          c = await _client(p);
          h = await c.openFile(p.path);
          debugPrint('NetworkShare: connection made again at byte $pos');
          continue;
        }
        if (data.isEmpty) break;
        yield data;
        pos += data.length;
        if (data.length < want) {
          ahead?.ignore();
          ahead = null;
        }
      }
    } finally {
      ahead?.ignore();
      if (!identical(h, handle) && !c.isClosed) unawaited(c.closeFile(h));
    }
  }

  // --------------------------------------------------------------- errors

  static const folderMissing = 'No folder with that name in the shared folder';
  static const needsSmb3 =
      "This computer only accepts SMB 3, which Afterglow TV can't use on this device yet";

  /// A short reason for the user (translated where it's shown), never the
  /// password. Same wording as NetworkFolder.kt / DesktopRecorder.
  static String describe(Object e) {
    if (e is TimeoutException) return "The computer didn't answer";
    if (e is SmbException) {
      if (e.timedOut) return "The computer didn't answer";
      if (e.step == 'negotiate' ||
          e.status == SmbException.notSupported ||
          e.step == 'encryption required') {
        return needsSmb3;
      }
      if (e.status == SmbException.badNetworkName) {
        return 'No shared folder with that name';
      }
      if (e.notFound) return folderMissing;
      if (e.wrongLogin) {
        return 'Wrong user name or password, or no access to this folder';
      }
      if (e.status == 0) {
        return "Can't reach the computer (is it on, and sharing turned on?)";
      }
      return 'SMB error 0x${e.status.toRadixString(16)}';
    }
    if (e is SocketException) {
      final m = e.message.toLowerCase();
      if (m.contains('host lookup') || m.contains('nodename')) {
        return 'Address not found';
      }
      if (m.contains('timed out')) return "The computer didn't answer";
      return "Can't reach the computer (is it on, and sharing turned on?)";
    }
    return '${e.runtimeType}';
  }

  /// For Send log: the kind and code, no names, paths or logins.
  static String logReason(Object e) => e is SmbException
      ? e.toString()
      : e is SocketException
          ? 'SocketException(${e.osError?.errorCode ?? ''} ${e.message})'
          : '${e.runtimeType}';
}

class _Pooled {
  _Pooled(this.client);

  final Future<Smb2Client> client;
  DateTime lastUse = DateTime.now();
  int leases = 0;
}
