// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../l10n/l10n.dart';
import '../../utils/alpha_build.dart';
import '../phone_pairing_service.dart' show privateLanIpv4;
import 'ytm_account.dart';
import 'ytm_client.dart';

/// Checks a finished Google sign-in's [cookies] with YouTube Music (the
/// account's name and picture) and keeps it for [viewerId] (else the profile
/// in use). Null: YouTube Music answered them as signed out. Throws
/// [MusicUnavailable] when it didn't answer.
Future<YtmSignIn?> linkYouTubeMusic(Map<String, String> cookies,
    {String? viewerId,
    YtmClient? client,
    YtmAccounts? accounts,
    DateTime Function()? now}) async {
  if (!YtmSignIn.signedIn(cookies)) return null;
  final candidate =
      YtmSignIn(cookies: cookies, linked: (now ?? DateTime.now)());
  final info = await (client ?? YtmClient.instance).accountInfo(candidate);
  if (info == null) return null;
  final signIn = candidate.copyWith(
      name: info.name, handle: info.handle, photo: info.photo);
  await (accounts ?? YtmAccounts.instance).link(signIn, viewerId: viewerId);
  return signIn;
}

// --- Use your phone: the TV's QR -> the phone app -> the TV, on the Wi-Fi -----
//
// Owner, 2026-12-05: "logging from phone as we usually do". A phone's web
// browser can't hand a Google sign-in to another device, so the TV's page
// opens VesperTV on the phone, which signs in to Google there and sends the
// sign-in straight to the TV over the Wi-Fi, sealed with the key the QR held
// after its `#` (browsers never send that part). Nothing goes through
// VesperTV's server; the phone keeps nothing.

/// What the TV's page hands the phone app: the TV's home-network address,
/// the one-time path, the key the sign-in is sealed with and the TV's name.
@immutable
class YtmLinkCode {
  const YtmLinkCode({
    required this.host,
    required this.token,
    required this.key,
    required this.tvName,
  });

  /// "10.0.0.64:8934".
  final String host;
  final String token;
  final List<int> key;
  final String tvName;

  Uri get endpoint => Uri.parse('http://$host/y/$token/in');

  /// `vespertv://ytm?h=<ip:port>&t=<token>&k=<key>&n=<name>`
  /// (`YtmLinkBridge.kt`); null when it isn't one, or when it names
  /// anything but a home-network address: the phone sends the sign-in
  /// nowhere else.
  static YtmLinkCode? parse(String link) {
    final uri = Uri.tryParse(link);
    if (uri == null ||
        uri.host != 'ytm' ||
        (uri.scheme != 'vespertv' && uri.scheme != 'vespertv-alpha')) {
      return null;
    }
    final host = uri.queryParameters['h'] ?? '';
    final token = uri.queryParameters['t'] ?? '';
    final rawKey = uri.queryParameters['k'] ?? '';
    if (!isHomeNetworkHost(host) ||
        !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(token)) {
      return null;
    }
    List<int> key;
    try {
      key = base64Url.decode(base64Url.normalize(rawKey));
    } catch (_) {
      return null;
    }
    if (key.length != 32) return null;
    final name = (uri.queryParameters['n'] ?? '').trim();
    return YtmLinkCode(
        host: host,
        token: token,
        key: key,
        tvName:
            name.isEmpty ? 'TV' : name.substring(0, name.length.clamp(0, 60)));
  }

  /// "a.b.c.d:port" on a home network (10/8, 172.16/12, 192.168/16).
  static bool isHomeNetworkHost(String host) {
    final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}):(\d{1,5})$')
        .firstMatch(host);
    if (m == null) return false;
    final parts = [for (var i = 1; i <= 5; i++) int.parse(m.group(i)!)];
    if (parts.take(4).any((p) => p > 255)) return false;
    if (parts[4] < 1 || parts[4] > 65535) return false;
    final a = parts[0], b = parts[1];
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }
}

/// The sign-in sealed for the TV with the QR's key (AES-GCM, the one-time
/// path bound in): only that TV opens it.
Future<String> sealSignIn(YtmLinkCode code, Map<String, String> cookies) async {
  final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode({'c': cookies})),
      secretKey: SecretKey(code.key),
      aad: utf8.encode('vesper-ytm|${code.token}'));
  return base64Url.encode([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
}

/// The cookies in a [sealSignIn] box, or null (another key, damaged).
Future<Map<String, String>?> openSignIn(
    List<int> key, String token, String sealed) async {
  try {
    final raw = base64Url.decode(base64Url.normalize(sealed));
    if (raw.length <= 12 + 16) return null;
    final clear = await AesGcm.with256bits().decrypt(
        SecretBox(raw.sublist(12, raw.length - 16),
            nonce: raw.sublist(0, 12), mac: Mac(raw.sublist(raw.length - 16))),
        secretKey: SecretKey(key),
        aad: utf8.encode('vesper-ytm|$token'));
    final json = jsonDecode(utf8.decode(clear));
    final cookies = json is Map ? json['c'] : null;
    if (cookies is! Map) return null;
    return {
      for (final e in cookies.entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String
    };
  } catch (_) {
    return null;
  }
}

/// The TV answered the phone with something else than "kept": 403 = YouTube
/// Music said the sign-in isn't signed in, 400 = not this TV's QR any more.
class YtmLinkRefused implements Exception {
  const YtmLinkRefused(this.status);

  final int status;

  bool get google => status == HttpStatus.forbidden;

  @override
  String toString() => 'YtmLinkRefused($status)';
}

/// Phone: sends the sign-in to the TV of [code] over the Wi-Fi. The
/// account's name once the TV kept it; throws [YtmLinkRefused], or a
/// network error when the TV can't be reached.
Future<String> sendSignInToTv(YtmLinkCode code, Map<String, String> cookies,
    {http.Client? client}) async {
  final sealed = await sealSignIn(code, cookies);
  final sender = client ?? http.Client();
  try {
    final response = await sender
        .post(code.endpoint,
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'box': sealed}))
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != HttpStatus.ok) {
      throw YtmLinkRefused(response.statusCode);
    }
    final json = jsonDecode(response.body);
    return json is Map ? '${json['name'] ?? ''}' : '';
  } finally {
    if (client == null) sender.close();
  }
}

/// TV: V-Musik settings > Use your phone. Serves the QR's page on the Wi-Fi,
/// takes one sealed sign-in from the phone app, checks it with YouTube Music
/// and keeps it for the profile that asked ([viewerId]). Stops after that,
/// after 5 bad tries, or after 10 minutes.
class YtmLinkServer {
  YtmLinkServer({
    required this.viewerId,
    required this.tvName,
    Future<YtmSignIn?> Function(Map<String, String> cookies)? link,
    Future<InternetAddress?> Function()? lanAddress,
  })  : _link = link ??
            ((cookies) => linkYouTubeMusic(cookies, viewerId: viewerId)),
        _lanAddress = lanAddress ?? privateLanIpv4;

  static const preferredPort = 8934;

  final String viewerId;
  final String tvName;
  final Future<YtmSignIn?> Function(Map<String, String> cookies) _link;
  final Future<InternetAddress?> Function() _lanAddress;

  final String _token = _randomToken(24);
  final List<int> _key = _randomBytes(32);
  final _done = Completer<YtmSignIn?>();
  HttpServer? _server;
  Timer? _idle;
  int _bad = 0;
  bool _busy = false;

  /// The kept sign-in, or null when it stopped without one.
  Future<YtmSignIn?> get result => _done.future;

  @visibleForTesting
  String get debugToken => _token;

  @visibleForTesting
  List<int> get debugKey => _key;

  /// The QR's address, its key after the `#`; null when this device has no
  /// home-network address (or the port can't be opened).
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
        debugPrint('YtmLink: could not open the local server: $e');
        return null;
      }
    }
    _server = server;
    server.listen(_handle, onError: (Object e) {
      debugPrint('YtmLink: server error $e');
    });
    _idle = Timer(const Duration(minutes: 10), () => unawaited(stop()));
    final key = base64Url.encode(_key).replaceAll('=', '');
    return 'http://${ip.address}:${server.port}/y/$_token#$key';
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
      final base = '/y/$_token';
      if (req.method == 'GET' && req.uri.path == base) {
        res.headers.contentType = ContentType.html;
        res.write(_page());
        return;
      }
      if (req.method == 'POST' && req.uri.path == '$base/in') {
        if (_busy || _done.isCompleted) {
          res.statusCode = HttpStatus.conflict;
          return;
        }
        final body = await _readLimited(req, 64 * 1024);
        final box = body == null ? null : _boxOf(body);
        final cookies =
            box == null ? null : await openSignIn(_key, _token, box);
        if (cookies == null || !YtmSignIn.signedIn(cookies)) {
          res.statusCode = HttpStatus.badRequest;
          if (++_bad >= 5) unawaited(stop());
          return;
        }
        _busy = true;
        try {
          final signIn = await _link(cookies);
          if (signIn == null) {
            res.statusCode = HttpStatus.forbidden;
            return;
          }
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'name': signIn.name ?? ''}));
          if (!_done.isCompleted) _done.complete(signIn);
          // Once the answer is out.
          Timer(const Duration(seconds: 1), () => unawaited(stop()));
        } on MusicUnavailable {
          res.statusCode = HttpStatus.badGateway;
        } finally {
          _busy = false;
        }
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

  static String? _boxOf(String body) {
    try {
      final json = jsonDecode(body);
      final box = json is Map ? json['box'] : null;
      return box is String && box.isNotEmpty ? box : null;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _readLimited(HttpRequest req, int limit) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > limit) return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// The page the QR opens in the phone's browser: its button opens
  /// VesperTV (this build's own app: the alpha opens the alpha) with the
  /// link; without the app Chrome comes back here with `#noapp`.
  String _page() {
    const esc = HtmlEscape();
    final config = jsonEncode({
      't': _token,
      'n': tvName,
      's': kAlphaBuild ? 'vespertv-alpha' : 'vespertv',
      'p': kAlphaBuild ? 'com.nox.nox_iptv.alpha' : 'com.nox.nox_iptv',
    }).replaceAll('<', r'<');
    final title = esc.convert(tr('Link YouTube Music on {tv}', {'tv': tvName}));
    final body = esc.convert(tr(
        'Open Afterglow TV on this phone and sign in with Google there. The sign-in goes straight to the TV over your Wi-Fi.'));
    final button = esc.convert(tr('Open Afterglow TV'));
    final noApp = esc.convert(tr(
        "Afterglow TV isn't on this phone. Install it, or use Sign in on this TV."));
    final iphone = esc.convert(tr('On an iPhone, use Sign in on this TV.'));
    return '''<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Afterglow TV</title>
<style>
body{background:#050505;color:#eee;font-family:system-ui,-apple-system,sans-serif;margin:0;padding:32px 22px;line-height:1.45}
h1{font-size:23px;margin:0 0 14px}
p{color:#bbb;font-size:16px}
a.b{display:block;text-align:center;background:#d4af37;color:#111;padding:15px;border-radius:14px;font-weight:600;font-size:17px;text-decoration:none;margin:26px 0 14px}
a.s{color:#d4af37}
.n{display:none;color:#f2c94c}
</style></head><body>
<h1>$title</h1>
<p>$body</p>
<a class="b" id="open" href="#">$button</a>
<p class="n" id="none">$noApp</p>
<p>$iphone</p>
<p><a class="s" id="plain" href="#">Afterglow TV</a></p>
<script>
(function(){
var c=$config;
var h=location.hash.slice(1);
if(!h||h==='noapp'){document.getElementById('none').style.display='block';return;}
var q='h='+encodeURIComponent(location.host)+'&t='+encodeURIComponent(c.t)+'&k='+encodeURIComponent(h)+'&n='+encodeURIComponent(c.n);
var back=location.origin+location.pathname+'#noapp';
document.getElementById('open').href='intent://ytm?'+q+'#Intent;scheme='+c.s+';package='+c.p+';S.browser_fallback_url='+encodeURIComponent(back)+';end';
document.getElementById('plain').href=c.s+'://ytm?'+q;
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

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return [for (var i = 0; i < length; i++) random.nextInt(256)];
  }
}

/// Phone: links from a TV's "Use your phone" page (`YtmLinkBridge.kt`).
/// main.dart sets [open] and calls [openPending] once the screens are up,
/// like [SyncLinks]. Android only.
class YtmLinks {
  YtmLinks._();
  static final instance = YtmLinks._();

  static const _channel = MethodChannel('vespertv/ytm_link');

  Future<void> Function(YtmLinkCode code)? open;
  bool Function() canOpen = () => false;
  bool _attached = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  /// A link that arrives while the app runs opens at once.
  void attach() {
    if (_attached || !_supported) return;
    _attached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'link') unawaited(openPending());
    });
  }

  Future<void> openPending() async {
    final show = open;
    if (show == null || !_supported || !canOpen()) return;
    String? link;
    try {
      link = await _channel.invokeMethod<String>('take');
    } catch (_) {
      return;
    }
    if (link == null) return;
    final code = YtmLinkCode.parse(link);
    if (code == null) {
      debugPrint('YtmLink: not a TV link on the home network');
      return;
    }
    debugPrint('YtmLink: opened from a TV QR');
    await show(code);
  }
}
