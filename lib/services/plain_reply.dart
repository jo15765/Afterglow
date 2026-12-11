// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class PlainReply {
  PlainReply._();

  static final Set<String> _plainHosts = <String>{};

  static bool isPlain(Uri uri) => _plainHosts.contains(_key(uri));

  static String _key(Uri uri) => '${uri.host.toLowerCase()}:${uri.port}';

  static const identity = {'Accept-Encoding': 'identity'};

  static bool isCompressionError(Object e) =>
      e is FormatException ||
      (e is http.ClientException && e.message.contains('Filter error'));

  static Future<http.Response> get(
      Uri uri, Map<String, String> headers, Duration timeout) async {
    if (isPlain(uri)) return getUncompressed(uri, headers, timeout);
    try {
      return await http.get(uri, headers: headers).timeout(timeout);
    } catch (e) {
      if (!isCompressionError(e)) rethrow;
      if (_plainHosts.add(_key(uri))) {

        debugPrint("PlainReply: a server's compressed reply couldn't be read "
            '(${e.runtimeType}), asking it uncompressed from now on');
      }
      return getUncompressed(uri, headers, timeout);
    }
  }

  static Future<http.Response> getUncompressed(
      Uri uri, Map<String, String> headers, Duration timeout) async {
    final inner = HttpClient()..autoUncompress = false;
    final client = IOClient(inner);
    try {
      final response = await client
          .get(uri, headers: {...headers, ...identity}).timeout(timeout);
      final encoding =
          response.headers['content-encoding']?.trim().toLowerCase();
      final kept = Map<String, String>.of(response.headers)
        ..remove('content-encoding')
        ..remove('content-length');
      return http.Response.bytes(
          unpack(response.bodyBytes, encoding), response.statusCode,
          headers: kept, request: response.request);
    } finally {
      client.close();
    }
  }

  @visibleForTesting
  static List<int> unpack(List<int> bytes, String? encoding) {
    if (encoding == null || encoding.isEmpty || encoding == 'identity') {
      return bytes;
    }
    final gzipped = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    try {

      final out = gzipped
          ? gzip.decode(bytes)
          : encoding == 'deflate'
              ? zlib.decode(bytes)
              : null;
      if (out != null && out.isNotEmpty) return out;
    } catch (_) {

    }
    return bytes;
  }
}
