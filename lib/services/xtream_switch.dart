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

/// Asks a panel whether an Xtream login works (throws when it doesn't).
typedef XtreamLoginCheck = Future<void> Function(
    String server, String username, String password, String playlistId);

typedef XtreamLogin = ({String server, String username, String password});

/// An M3U playlist read through its panel's Xtream login, as TiviMate does:
/// when its link is an Xtream panel's `get.php` export (or a short link that
/// leads to one) and that login answers. Shows and episodes then load when
/// opened instead of a huge list stored on every update, and a panel that
/// sends `get.php` a placeholder list (GitHub #38: one entry on the TV, the
/// whole list in TiviMate) still gives everything.
///
/// Add Playlist switches a link when it's saved (since 2026-11-06);
/// PlaylistManager also switches one before its M3U list downloads (a
/// playlist that came through sync, or Update Content: owner, 2026-12-06),
/// only when nothing would be lost (`PlaylistManager.xtreamSwitchBlocker`).
/// A list's own channel links are never used to find a login: a curated
/// list (an m3u4u-style subset) carries the provider's login in its links,
/// and the login would bring the provider's whole catalog instead.
class XtreamSwitch {
  XtreamSwitch._();

  /// Tests: the panel's answer without a network.
  @visibleForTesting
  static XtreamLoginCheck? debugCheck;

  /// The query a whole-catalog `get.php` export carries. Anything else (a
  /// panel's own filter) could make its list differ from the Xtream login's
  /// catalog, so the automatic switch leaves such a link alone.
  static const _plainParams = {'username', 'password', 'type', 'output'};

  /// Whether [url]'s query holds nothing but the login and the list's format.
  static bool plainExport(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.queryParameters.keys
            .every((k) => _plainParams.contains(k.toLowerCase()));
  }

  /// A short form of [url] to remember a check by, never the link itself
  /// (it holds the login).
  static String linkHash(String url) =>
      sha256.convert(utf8.encode(url.trim())).toString().substring(0, 16);

  /// The Xtream login behind [m3uUrl]: a `get.php` export's own, else (a
  /// short link) the `get.php` its redirects lead to, when that one is a
  /// plain export. Null = none. [followRedirects] false = no request.
  /// [userAgent]: the playlist's (`PlaylistUserAgent`).
  static Future<XtreamLogin?> loginOf(String m3uUrl,
      {bool followRedirects = true, String? userAgent}) async {
    final direct = XtreamHelper.fromM3uUrl(m3uUrl);
    if (direct != null || !followRedirects) return direct;
    final target = await redirectTarget(m3uUrl, userAgent: userAgent);
    if (target == null || !plainExport(target)) return null;
    return XtreamHelper.fromM3uUrl(target);
  }

  /// Where [url]'s redirects end (headers only, at most 5 hops, [within]
  /// in all); null when it doesn't redirect or can't be asked in time. Logs
  /// no address. [userAgent]: the playlist's, else 'VesperTV'.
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
        // A get.php export: its login is in the link, the panel isn't asked.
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

  /// One hop: the Location of a redirect, else null. HEAD first; a server
  /// that refuses HEAD gets a GET whose body is never read.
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

  /// [m3u] as an Xtream playlist, or null (no Xtream login behind its link,
  /// or the login didn't answer within [timeout]: the M3U stays). Same id,
  /// settings and M3U link (kept for the fallback); the EPG field, or the
  /// panel's own xmltv.php when it's blank. [plainOnly]: a `get.php` link
  /// with other query parameters stays an M3U too (the automatic switch).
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
    // The playlist's User-Agent for the short link and the login (the
    // profile may not be saved yet: Edit login).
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
