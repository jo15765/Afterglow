// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/playlist_profile.dart';
import '../utils/xtream.dart';
import 'playlist_user_agent.dart';
import 'xtream_api_service.dart';

typedef XtreamLoginCheck = Future<void> Function(
    String server, String username, String password, String playlistId);

typedef XtreamLogin = ({String server, String username, String password});

class XtreamSwitch {
  XtreamSwitch._();

  @visibleForTesting
  static XtreamLoginCheck? debugCheck;

  static const _plainParams = {'username', 'password', 'type', 'output'};

  static bool plainExport(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.queryParameters.keys
            .every((k) => _plainParams.contains(k.toLowerCase()));
  }

  static String linkHash(String url) =>
      sha256.convert(utf8.encode(url.trim())).toString().substring(0, 16);

  static Future<XtreamLogin?> loginOf(String m3uUrl,
      {bool followRedirects = true, String? userAgent}) async {
    final direct = XtreamHelper.fromM3uUrl(m3uUrl);
    if (direct != null || !followRedirects) return direct;
    final target = await redirectTarget(m3uUrl, userAgent: userAgent);
    if (target == null || !plainExport(target)) return null;
    return XtreamHelper.fromM3uUrl(target);
  }

  static Future<String?> redirectTarget(String url,
      {Duration within = const Duration(seconds: 8), String? userAgent}) async {
    var uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    final until = DateTime.now().add(within);
    final client = HttpClient()
      ..connectionTimeout = within
      ..userAgent = userAgent ?? 'Afterglow TV';
    var moved = false;
    try {
      for (var hop = 0; hop < 5; hop++) {
        final next = await _locationOf(client, uri!, until);
        if (next == null) break;
        uri = uri.resolve(next);
        moved = true;

        if (XtreamHelper.fromM3uUrl(uri.toString()) != null) break;
      }
    } catch (e) {
      debugPrint('XtreamSwitch: short link not followed (${e.runtimeType})');
      return null;
    } finally {
      client.close(force: true);
    }
    return moved ? uri.toString() : null;
  }

  static Future<String?> _locationOf(
      HttpClient client, Uri uri, DateTime until) async {
    Duration left() {
      final d = until.difference(DateTime.now());
      if (d <= Duration.zero) throw TimeoutException('short link');
      return d;
    }

    for (final method in const ['HEAD', 'GET']) {
      final request = await client.openUrl(method, uri).timeout(left());
      request.followRedirects = false;
      final response = await request.close().timeout(left());
      final status = response.statusCode;
      final location = response.headers.value(HttpHeaders.locationHeader);
      unawaited(response.listen(null).cancel());
      if (method == 'HEAD' && (status == 405 || status == 501)) continue;
      return status >= 300 && status < 400 ? location : null;
    }
    return null;
  }

  static Future<PlaylistProfile?> profileFor(PlaylistProfile m3u,
      {Duration timeout = const Duration(seconds: 20),
      bool plainOnly = false,
      bool followRedirects = true}) async {
    if (m3u.isXtream || m3u.localFile) return null;
    final link = m3u.m3uUrl ?? '';
    if (plainOnly &&
        XtreamHelper.fromM3uUrl(link) != null &&
        !plainExport(link)) {
      return null;
    }

    final agent = PlaylistUserAgent.of(m3u);
    final login =
        await loginOf(link, followRedirects: followRedirects, userAgent: agent);
    if (login == null) return null;
    final XtreamLoginCheck check = debugCheck ??
        (server, username, password, playlistId) => _authenticate(
            server, username, password, playlistId,
            userAgent: agent);
    try {
      await check(login.server, login.username, login.password, m3u.id)
          .timeout(timeout);
    } catch (e) {
      debugPrint('XtreamSwitch: Xtream login unavailable '
          '(${e.runtimeType}): stays an M3U');
      return null;
    }
    final epg = m3u.epgUrl ?? '';
    return m3u.copyWith(
      mode: 'xtream',
      xtreamServer: login.server,
      xtreamUsername: login.username,
      xtreamPassword: login.password,
      epgUrl: epg.isNotEmpty
          ? epg
          : XtreamHelper.buildEpgUrl(
              server: login.server,
              username: login.username,
              password: login.password),
    );
  }

  static Future<void> _authenticate(
          String server, String username, String password, String playlistId,
          {String? userAgent}) =>
      XtreamApiService(
              server: server,
              username: username,
              password: password,
              playlistId: playlistId,
              userAgent: userAgent)
          .authenticate();
}
