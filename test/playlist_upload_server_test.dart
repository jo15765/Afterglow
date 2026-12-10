import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/local_playlist_files.dart';
import 'package:nox_iptv/services/playlist_file_import.dart';
import 'package:nox_iptv/services/playlist_upload_server.dart';

/// Add Playlist > File on a TV: the phone's browser sends the file to this
/// TV over the Wi-Fi (PlaylistUploadServer + assets/pair/upload.html).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late PlaylistUploadServer server;
  late HttpClient client;
  HttpOverrides? previous;

  const m3u = '#EXTM3U\n#EXTINF:-1 group-title="News",One\nhttps://x/1.ts\n';

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    temp = await Directory.systemTemp.createTemp('vesper_upload_test_');
    server = PlaylistUploadServer(
        files: PlaylistFileImport(destination: temp),
        maxBytes: 4096,
        page: '<html>max=__MAX_BYTES__</html>');
    await server.start();
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.stop();
    HttpOverrides.global = previous;
    await temp.delete(recursive: true);
  });

  Uri url([String? token]) =>
      Uri.parse('http://127.0.0.1:${server.port}/u/${token ?? server.token}');

  Future<(int, Map?)> send(Object body,
      {String? token,
      String name = 'My List.m3u',
      bool chunked = false}) async {
    final request = await client.postUrl(url(token));
    request.headers.set('X-File-Name', Uri.encodeComponent(name));
    final bytes = body is String ? utf8.encode(body) : body as List<int>;
    if (chunked) {
      request.headers.chunkedTransferEncoding = true;
    } else {
      request.contentLength = bytes.length;
    }
    request.add(bytes);
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    Map? json;
    try {
      json = jsonDecode(text) as Map?;
    } catch (_) {}
    return (response.statusCode, json);
  }

  List<FileSystemEntity> copies() {
    final dir = Directory('${temp.path}/imported_playlists');
    return dir.existsSync() ? dir.listSync() : const [];
  }

  test('the page and a file reach the TV with the right code', () async {
    final page = await client.getUrl(url());
    final response = await page.close();
    expect(response.statusCode, 200);
    expect(
        await response.transform(utf8.decoder).join(), '<html>max=4096</html>');

    final received = server.files.first;
    final (status, json) = await send(m3u);
    expect(status, 200);
    expect(json, {'ok': true});
    final file = await received.timeout(const Duration(seconds: 5));
    expect(file.name, 'My List.m3u');
    expect(file.size, utf8.encode(m3u).length);
    expect(await file.file.readAsString(), m3u);
    expect(LocalPlaylistFiles.pickedNameOf(file.file.uri.toString()),
        'My List.m3u');
    // A second file is welcome (it replaces the first on the TV).
    final second = server.files.first;
    expect((await send(m3u, name: 'Other.m3u')).$1, 200);
    expect((await second).name, 'Other.m3u');
  });

  test('a wrong code, an HLS manifest, a web page or a big file is refused',
      () async {
    final page = await client.getUrl(url('wrongtoken'));
    expect((await page.close()).statusCode, 404);
    expect((await send(m3u, token: 'wrongtoken')).$1, 404);

    final (hls, hlsJson) =
        await send('#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg.ts\n');
    expect(hls, 422);
    expect(hlsJson, {'error': 'hls'});
    final (html, htmlJson) = await send('<html><body>Sign in</body></html>');
    expect(html, 422);
    expect(htmlJson, {'error': 'notPlaylist'});

    // Too big, said up front or found while reading: nothing is kept.
    final big = List<int>.filled(5000, 0x41);
    final (said, saidJson) = await send(big);
    expect(said, 413);
    expect(saidJson, {'error': 'tooLarge'});
    final (found, foundJson) = await send(big, chunked: true);
    expect(found, 413);
    expect(foundJson, {'error': 'tooLarge'});

    expect(copies(), isEmpty);
    // And the server still takes a good file afterwards.
    expect((await send(m3u)).$1, 200);
  });

  test('a stalled phone times out and leaves nothing', () async {
    await server.stop();
    server = PlaylistUploadServer(
        files: PlaylistFileImport(destination: temp),
        idleTimeout: const Duration(milliseconds: 300),
        page: '');
    await server.start();
    final socket = await Socket.connect('127.0.0.1', server.port!);
    socket.write('POST /u/${server.token} HTTP/1.1\r\n'
        'Host: 127.0.0.1\r\nContent-Length: 1000\r\n\r\n#EXTM3U\n');
    // The connection ends (a 408, or dropped: the body was never finished)
    // instead of hanging, and the half file is gone.
    final answer = await socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20))
        // Windows may reset the dropped connection instead of closing it.
        .onError<SocketException>((_, __) => '');
    socket.destroy();
    expect(answer, anyOf(isEmpty, startsWith('HTTP/1.1 408')));
    // Dropping the connection comes first, the clean-up right after (a slow
    // disk can leave a progress figure up until then).
    for (var i = 0;
        i < 200 && (copies().isNotEmpty || server.receiving.value != null);
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(copies(), isEmpty);
    expect(server.receiving.value, isNull);
    // The next phone gets through. The connection drops before the server
    // has finished with the stalled one: until then it answers 409.
    var next = (await send(m3u)).$1;
    for (var i = 0; i < 40 && next == HttpStatus.conflict; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      next = (await send(m3u)).$1;
    }
    expect(next, 200);
  });

  test('an expired code answers 410 or not at all', () async {
    final port = server.port;
    await server.stop();
    expect(server.expired.value, isTrue);
    await expectLater(
        () async => (await client
                .getUrl(Uri.parse('http://127.0.0.1:$port/u/${server.token}')))
            .close(),
        throwsA(isA<SocketException>()));
  });

  test('the phone page is an asset and sends the raw file', () async {
    final html = await rootBundle.loadString('assets/pair/upload.html');
    expect(html, contains('__MAX_BYTES__'));
    expect(html, contains('X-File-Name'));
    expect(html, contains('type="file"'));
    expect(html, contains('xhr.send(chosen)'));
  });
}
