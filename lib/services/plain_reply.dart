// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Servers whose compressed replies can't be read (GitHub #42, LOG-JREGT4: a
/// Fire Stick's every `get_live_streams` failed with "FormatException: Filter
/// error, bad data" while other players, which don't ask for gzip, loaded the
/// list). Dart's HttpClient asks for gzip and unpacks the reply itself; a
/// server sending broken gzip, or plain text labelled gzip, makes that throw
/// before the app sees a byte. Such a server is then asked uncompressed, for
/// the rest of the run.
class PlainReply {
  PlainReply._();

  static final Set<String> _plainHosts = <String>{};

  /// [uri]'s server is asked uncompressed from now on.
  static bool isPlain(Uri uri) => _plainHosts.contains(_key(uri));

  static String _key(Uri uri) => '${uri.host.toLowerCase()}:${uri.port}';

  /// The header that asks a server for an uncompressed reply.
  static const identity = {'Accept-Encoding': 'identity'};

  /// "Filter error, bad data" and the like: the reply's compression broke.
  static bool isCompressionError(Object e) =>
      e is FormatException ||
      (e is http.ClientException && e.message.contains('Filter error'));

  /// GET [uri] the usual way; a reply whose compression can't be read is
  /// asked once more uncompressed ([getUncompressed]) and its server
  /// remembered.
  static Future<http.Response> get(
      Uri uri, Map<String, String> headers, Duration timeout) async {
    if (isPlain(uri)) return getUncompressed(uri, headers, timeout);
    try {
      return await http.get(uri, headers: headers).timeout(timeout);
    } catch (e) {
      if (!isCompressionError(e)) rethrow;
      if (_plainHosts.add(_key(uri))) {
        // No address: it carries the account.
        debugPrint("PlainReply: a server's compressed reply couldn't be read "
            '(${e.runtimeType}), asking it uncompressed from now on');
      }
      return getUncompressed(uri, headers, timeout);
    }
  }

  /// GET [uri] asking for no compression, unpacking the reply ourselves: a
  /// server that still says gzip gets its bytes unpacked if they are gzip,
  /// else taken as they came (plain text labelled gzip).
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

  /// [bytes] unpacked when [encoding] is gzip / deflate and they really are;
  /// else [bytes] as they are.
  @visibleForTesting
  static List<int> unpack(List<int> bytes, String? encoding) {
    if (encoding == null || encoding.isEmpty || encoding == 'identity') {
      return bytes;
    }
    final gzipped = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    try {
      // A cut gzip unpacks to nothing instead of throwing.
      final out = gzipped
          ? gzip.decode(bytes)
          : encoding == 'deflate'
              ? zlib.decode(bytes)
              : null;
      if (out != null && out.isNotEmpty) return out;
    } catch (_) {
      // Broken: what came is all there is.
    }
    return bytes;
  }
}
