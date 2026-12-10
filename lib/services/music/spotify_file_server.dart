// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../phone_pairing_service.dart' show privateLanIpv4;
import 'spotify_export.dart';

/// TV boxes: Spotify's data download comes from the phone (a TV has no file
/// picker). The TV serves a page on the Wi-Fi; any phone's browser (iPhone
/// too, no app needed) picks the ZIP from Spotify's email and sends it
/// straight here. Nothing goes through VesperTV's server. Stops after a good
/// file, or 15 minutes.
class SpotifyFileServer {
  SpotifyFileServer({
    required this.tvName,
    Future<InternetAddress?> Function()? lanAddress,
  }) : _lanAddress = lanAddress ?? privateLanIpv4;

  static const preferredPort = 8935;

  /// One file and all of them together (a ZIP of Account data is a few MB;
  /// Extended streaming history can be more).
  static const fileLimit = 64 * 1024 * 1024;
  static const totalLimit = 160 * 1024 * 1024;

  final String tvName;
  final Future<InternetAddress?> Function() _lanAddress;

  final String _token = _randomToken(24);
  final _files = <String, List<int>>{};
  int _bytes = 0;
  final _done = Completer<SpotifyExport?>();
  HttpServer? _server;
  Timer? _idle;

  /// The data download read from the phone's files, or null when it stopped
  /// without one.
  Future<SpotifyExport?> get result => _done.future;

  @visibleForTesting
  String get debugToken => _token;

  /// The QR's address, or null when this device has no home-network address.
  Future<String?> start() async {
    final ip = await _lanAddress();
    if (ip == null) return null;
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      } catch (e) {
        debugPrint('SpotifyFile: could not open the local server: $e');
        return null;
      }
    }
    _server = server;
    server.listen(_handle, onError: (Object e) {
      debugPrint('SpotifyFile: server error $e');
    });
    _idle = Timer(const Duration(minutes: 15), () => unawaited(stop()));
    return 'http://${ip.address}:${server.port}/s/$_token';
  }

  Future<void> stop() async {
    _idle?.cancel();
    final server = _server;
    _server = null;
    await server?.close(force: true);
    if (!_done.isCompleted) _done.complete(null);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff');
    try {
      final base = '/s/$_token';
      if (req.method == 'GET' && req.uri.path == base) {
        res.headers.contentType = ContentType.html;
        res.write(_page());
        return;
      }
      if (req.method == 'POST' && req.uri.path == '$base/file') {
        if (_done.isCompleted) {
          res.statusCode = HttpStatus.conflict;
          return;
        }
        final name =
            (req.uri.queryParameters['name'] ?? 'file').split('/').last;
        final bytes = await _read(req, fileLimit);
        if (bytes == null || _bytes + bytes.length > totalLimit) {
          res.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
        _bytes += bytes.length;
        _files[name] = bytes;
        res.headers.contentType = ContentType.json;
        res.write('{"ok":true}');
        return;
      }
      if (req.method == 'POST' && req.uri.path == '$base/done') {
        final export = await compute(_readFiles, Map.of(_files));
        _files.clear();
        _bytes = 0;
        if (export == null || export.isEmpty) {
          res.statusCode = HttpStatus.unprocessableEntity;
          return;
        }
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'liked': export.liked.length,
          'playlists': export.playlists.length,
          'albums': export.albums.length,
          'artists': export.artists.length,
        }));
        if (!_done.isCompleted) _done.complete(export);
        Timer(const Duration(seconds: 1), () => unawaited(stop()));
        return;
      }
      res.statusCode = HttpStatus.notFound;
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
      } catch (_) {/* Headers already sent. */}
    } finally {
      await res.close();
    }
  }

  static Future<List<int>?> _read(HttpRequest req, int limit) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in req) {
      bytes.add(chunk);
      if (bytes.length > limit) return null;
    }
    return bytes.takeBytes();
  }

  /// The page the QR opens: pick the file(s), send, done.
  String _page() {
    const esc = HtmlEscape();
    final config = jsonEncode({
      'sending': tr('Sending…'),
      'sent': tr('Sent. Carry on on the TV.'),
      'wrong': tr(
          "That isn't Spotify's data download. Pick the ZIP from Spotify's email."),
      'failed': tr("It didn't arrive. Is this phone on the same Wi-Fi?"),
    }).replaceAll('<', r'<');
    final title =
        esc.convert(tr('Send your Spotify data to {tv}', {'tv': tvName}));
    final body = esc.convert(tr(
        "Pick the ZIP from Spotify's email (my_spotify_data.zip), or the JSON files inside it."));
    final button = esc.convert(tr('Choose the file'));
    return '''<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Afterglow TV</title>
<style>
body{background:#050505;color:#eee;font-family:system-ui,-apple-system,sans-serif;margin:0;padding:32px 22px;line-height:1.45}
h1{font-size:23px;margin:0 0 14px}
p{color:#bbb;font-size:16px}
label.b{display:block;text-align:center;background:#d4af37;color:#111;padding:15px;border-radius:14px;font-weight:600;font-size:17px;margin:26px 0 14px}
input{display:none}
#msg{font-size:17px;color:#f2c94c}
</style></head><body>
<h1>$title</h1>
<p>$body</p>
<label class="b">$button<input id="f" type="file" accept=".zip,.json,application/zip,application/json" multiple></label>
<p id="msg"></p>
<script>
(function(){
var c=$config;
var base=location.pathname;
var msg=document.getElementById('msg');
document.getElementById('f').addEventListener('change',async function(){
  var files=this.files;
  if(!files||!files.length)return;
  msg.textContent=c.sending;
  try{
    for(var i=0;i<files.length;i++){
      var r=await fetch(base+'/file?name='+encodeURIComponent(files[i].name),{method:'POST',body:files[i]});
      if(!r.ok)throw new Error('file');
    }
    var d=await fetch(base+'/done',{method:'POST'});
    msg.textContent=d.ok?c.sent:c.wrong;
  }catch(e){msg.textContent=c.failed;}
});
})();
</script>
</body></html>''';
  }

  static String _randomToken(int length) {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_';
    final random = Random.secure();
    return String.fromCharCodes([
      for (var i = 0; i < length; i++) chars.codeUnitAt(random.nextInt(64))
    ]);
  }
}

/// A ZIP among [files] is read whole; else its JSON files ([compute]: a
/// big listening history shouldn't hold the TV's screen).
SpotifyExport? _readFiles(Map<String, List<int>> files) =>
    readSpotifyUpload(files);

/// What the viewer gave: Spotify's ZIP, or JSON files from it.
SpotifyExport? readSpotifyUpload(Map<String, List<int>> files) {
  for (final e in files.entries) {
    if (e.key.toLowerCase().endsWith('.zip')) {
      final export = readSpotifyZip(e.value);
      if (export != null && !export.isEmpty) return export;
    }
  }
  final json = {
    for (final e in files.entries)
      if (e.key.toLowerCase().endsWith('.json')) e.key: e.value
  };
  if (json.isEmpty) return null;
  final export = readSpotifyFiles(json);
  return export.isEmpty ? null : export;
}
