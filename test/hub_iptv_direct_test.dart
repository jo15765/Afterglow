import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// cillfog (Discord, LOG-ZDAGD9, 1112): The Odyssey played from Movies but
/// its IPTV copy in Media Hub answered HTTP 404. Media Hub opened the link
/// itself first to follow its redirect, and an IPTV server's redirect can be
/// good for one request only (a token, a Dispatcharr VOD session): the
/// player then asked for a spent address. Movies hands the player the
/// playlist address, so each play gets a fresh redirect.
void main() {
  late HttpServer server;
  late ArchiveService service;
  final asked = <String>[];
  var sessionUsed = false;

  setUp(() async {
    asked.clear();
    sessionUsed = false;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      asked.add(req.uri.path);
      final res = req.response;
      if (req.uri.path == '/movie/u/p/1.mkv') {
        res.statusCode = HttpStatus.found;
        res.headers.set(HttpHeaders.locationHeader, '/session/abc/1.mkv');
      } else if (req.uri.path == '/session/abc/1.mkv' && !sessionUsed) {
        sessionUsed = true; // one request, then the session is gone
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/1000');
        res.add([0]);
      } else {
        res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    });
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    service = ArchiveService(storage);
  });

  tearDown(() async {
    service.dispose();
    await server.close(force: true);
  });

  String movie() => 'http://127.0.0.1:${server.port}/movie/u/p/1.mkv';

  test('an IPTV copy plays its playlist address, never opened first', () async {
    final link = await resolveArchiveOption(
        service,
        ArchiveStreamOption(
            source: ArchiveService.iptvSource,
            stream: ArchiveStream(
                url: movie(), requestHeaders: const {'User-Agent': 'x'})));
    expect(link.url, movie());
    expect(link.headers, {'User-Agent': 'x'});
    expect(asked, isEmpty,
        reason: 'the player makes the first request, so its redirect is new');
  });

  test('an add-on link still has its redirects followed once', () async {
    const addon = ArchiveSource(
        manifestUrl: 'https://addon.example/manifest.json', name: 'Add-on');
    final link = await resolveArchiveOption(
        service,
        ArchiveStreamOption(
            source: addon, stream: ArchiveStream(url: movie())));
    expect(link.url, endsWith('/session/abc/1.mkv'));
    expect(link.totalBytes, 1000);
    // What the player met with an IPTV copy before: the spent session.
    final again =
        await (await HttpClient().getUrl(Uri.parse(link.url))).close();
    expect(again.statusCode, HttpStatus.notFound);
  });
}
