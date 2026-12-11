// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'remote_buttons.dart' show AddonInstall, RemoteKeys;

class SportsHelper {
  SportsHelper._();

  static const _channel = MethodChannel('vespertv/sports_helper');

  static const addonUrl =
      'https://afterglow.invalid/addons/sports-helper.apk';

  static const hosts = {
    'site.api.espn.com',
    'site.web.api.espn.com',
    'www.thesportsdb.com',
    'cflscoreboard.cfl.ca',
    'api.stats.cfl.ca',
  };

  @visibleForTesting
  static bool? debugSupported;

  static bool get supported => debugSupported ?? Platform.isAndroid;

  static bool _installed = false;
  static Future<bool>? _checking;

  static bool get installed => supported && _installed;

  static bool lastViaHelper = false;

  @visibleForTesting
  static set debugInstalled(bool value) => _installed = value;

  static Future<bool> refresh() {
    if (!supported) return Future.value(false);
    return _checking ??= () async {
      try {
        final status =
            await _channel.invokeMapMethod<String, Object?>('status');
        _installed = status?['installed'] == true;
      } catch (_) {
        _installed = false;
      } finally {
        _checking = null;
      }
      return _installed;
    }();
  }

  static bool routes(Uri url) =>
      installed && url.scheme == 'https' && hosts.contains(url.host);

  @visibleForTesting
  static Future<http.Response> Function(Uri url)? debugFetch;

  static Future<http.Response> fetch(Uri url) async {
    final fake = debugFetch;
    if (fake != null) return fake(url);
    final reply = await _channel
        .invokeMapMethod<String, Object?>('fetch', {'url': url.toString()});
    if (reply == null) throw StateError('no reply');
    final status = reply['status'] as int;
    final retryAfter = reply['retryAfter'] as String? ?? '';
    final body = reply['body'] as Uint8List? ?? Uint8List(0);
    return http.Response.bytes(body, status, headers: {
      'content-type': 'application/json; charset=utf-8',
      if (retryAfter.isNotEmpty) 'retry-after': retryAfter,
    });
  }

  static Future<AddonInstall> install() =>
      RemoteKeys.installAddonFrom(addonUrl);
}

class SportsHelperClient extends http.BaseClient {
  SportsHelperClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' && SportsHelper.routes(request.url)) {
      try {
        final reply = await SportsHelper.fetch(request.url);
        SportsHelper.lastViaHelper = true;
        return http.StreamedResponse(
          Stream.value(reply.bodyBytes),
          reply.statusCode,
          contentLength: reply.bodyBytes.length,
          headers: reply.headers,
          request: request,
        );
      } catch (e) {
        debugPrint('SportsHelper: ${request.url.host} through the add-on '
            'failed ($e), asking directly');
      }
    }
    SportsHelper.lastViaHelper = false;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
