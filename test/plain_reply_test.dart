// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/plain_reply.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

/// GitHub #42 (LOG-JREGT4): a server whose gzip replies are broken. Asked
/// with gzip it says gzip and sends garbage; asked with `identity` it sends
/// the list plain.
Future<HttpServer> _brokenGzipServer(List<String> asked) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.autoCompress = false;
  server.listen((req) async {
    final accept = req.headers.value('accept-encoding') ?? '';
    asked.add(accept);
    final action = req.uri.queryParameters['action'] ?? '';
    final body = action == 'get_live_streams'
        ? jsonEncode([
            {
              'num': 1,
              'name': 'News One',
              'stream_id': 11,
              'category_id': '5',
              'epg_channel_id': 'news1',
            }
          ])
        : jsonEncode({
            'user_info': {'auth': 1}
          });
    if (accept.contains('gzip')) {
      req.response.headers.set('content-encoding', 'gzip');
      // A gzip header, then bytes that aren't deflate data.
      req.response.add([0x1f, 0x8b, 0x08, 0, 0, 0, 0, 0, 0, 0x03, 0xff, 0xff]);
      req.response.add(utf8.encode(body));
    } else {
      req.response.headers.contentType = ContentType.json;
      req.response.add(utf8.encode(body));
    }
    await req.response.close();
  });
  return server;
}

void main() {
  test('a broken gzip reply is asked again uncompressed, then remembered',
      () async {
    final asked = <String>[];
    final server = await _brokenGzipServer(asked);
    addTearDown(() => server.close(force: true));
    final api = XtreamApiService(
      server: 'http://127.0.0.1:${server.port}',
      username: 'u',
      password: 'p',
      playlistId: 'pl42',
    );
    final channels = await api.getLiveStreams(categoryNames: {'5': 'News'});
    expect(channels.map((c) => c.name), ['News One']);
    expect(asked.first, contains('gzip'));
    expect(asked.last, 'identity');

    // The server is now asked uncompressed straight away.
    asked.clear();
    await api.getLiveStreams(categoryNames: {'5': 'News'});
    expect(asked, ['identity']);
  });

  test('unpack: real gzip, plain text labelled gzip, deflate, none', () {
    final text = utf8.encode('{"a":1}');
    expect(PlainReply.unpack(gzip.encode(text), 'gzip'), text);
    expect(PlainReply.unpack(text, 'gzip'), text);
    expect(PlainReply.unpack(zlib.encode(text), 'deflate'), text);
    expect(PlainReply.unpack(text, null), text);
    // Broken gzip: what came, unchanged.
    final broken = [0x1f, 0x8b, 0x08, 0, 1, 2, 3];
    expect(PlainReply.unpack(broken, 'gzip'), broken);
  });

  test('compression errors are told apart from others', () {
    expect(
        PlainReply.isCompressionError(
            const FormatException('Filter error, bad data')),
        isTrue);
    expect(PlainReply.isCompressionError(const SocketException('x')), isFalse);
  });
}
