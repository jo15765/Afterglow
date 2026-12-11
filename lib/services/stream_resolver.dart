import 'stream_headers.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

Future<String> resolveRedirects(String url,
        {int maxHops = 8,
        Duration timeout = const Duration(seconds: 8)}) async =>
    (await resolveLink(url, maxHops: maxHops, timeout: timeout)).url;

class LinkOpenFailed implements Exception {
  const LinkOpenFailed();
}

class ResolvedLink {
  const ResolvedLink(this.url, {this.totalBytes, this.headers = const {}});
  final Map<String, String> headers;
  final String url;
  final int? totalBytes;
}

Future<ResolvedLink> resolveLink(String url,
    {int maxHops = 8,
    Duration timeout = const Duration(seconds: 8),
    Map<String, String> headers = const {}}) async {
  var uri = Uri.tryParse(url);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return ResolvedLink(url, headers: headers);
  }
  var requestHeaders = streamRequestHeaders(headers);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    for (var hop = 0; hop < maxHops; hop++) {
      final req = await client.getUrl(uri!).timeout(timeout);
      req.followRedirects = false;
      requestHeaders.forEach((k, v) => req.headers.set(k, v));

      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final res = await req.close().timeout(timeout);
      final location = res.headers.value(HttpHeaders.locationHeader);
      unawaited(res.listen(null).cancel());
      if (res.isRedirect && location != null) {
        final next = uri.resolve(location);
        if (!['http', 'https'].contains(next.scheme)) {
          return ResolvedLink(url, headers: headers);
        }
        requestHeaders = redirectedStreamHeaders(requestHeaders, uri, next);
        uri = next;
        continue;
      }
      if (res.statusCode >= 400) return ResolvedLink(url, headers: headers);
      final range = res.headers.value(HttpHeaders.contentRangeHeader);
      final total = res.statusCode == 206
          ? int.tryParse(range?.split('/').last.trim() ?? '')
          : res.statusCode == 200 && res.contentLength >= 0
              ? res.contentLength
              : null;
      return ResolvedLink(uri.toString(),
          totalBytes: total, headers: requestHeaders);
    }
    return ResolvedLink(url, headers: headers);
  } catch (e) {
    debugPrint('resolveRedirects: ${e.runtimeType}');
    return ResolvedLink(url, headers: headers);
  } finally {
    client.close(force: true);
  }
}
