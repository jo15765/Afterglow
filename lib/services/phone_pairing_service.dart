import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'home_wallpaper.dart';
import 'profile_photos.dart';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

const String kPairRelayBase = 'https://pair.afterglow.invalid';

const Map<String, String> kRelayAppHeaders = {'X-AfterglowTV-App': '1'};

enum PairingKind {
  playlist,
  link,
  mediaServer,
  photo,

  wallpaper,

  apiKey,

  poster,

  badges,

  networkFolder,

  dispatcharr,

  tuliprox,

  styles,

  wireguard;

  static const stylesMaxChars = 200 * 1024;
  static const wireguardMaxChars = 32 * 1024;

  bool get isWifiOnly => this != playlist;

  bool get isLink =>
      this == link ||
      this == apiKey ||
      this == poster ||
      this == badges ||
      this == styles ||
      this == wireguard;

  String? get mode => switch (this) {
        playlist => null,
        link || apiKey || poster || badges => 'link',
        mediaServer || dispatcharr || tuliprox => 'server',
        photo || wallpaper => 'photo',
        networkFolder => 'smb',
        styles => 'styles',
        wireguard => 'wireguard',
      };
}

class PairingResult {
  const PairingResult({
    required this.mode,
    this.link = '',
    this.name = '',
    this.server = '',
    this.username = '',
    this.password = '',
    this.m3uUrl = '',
    this.epgUrl = '',
    this.apiKey = '',
    this.photo,
  });

  final String mode;

  final String link;
  final String name;
  final String server;
  final String username;
  final String password;
  final String m3uUrl;
  final String epgUrl;

  final String apiKey;
  final Uint8List? photo;

  static PairingResult? fromJson(Object? json) {
    if (json is! Map) return null;
    String s(String k, int max) {
      final v = json[k];
      if (v is! String) return '';
      final t = v.trim();
      return t.length > max ? t.substring(0, max) : t;
    }

    final mode = s('mode', 10);
    if (mode == 'photo') {
      final encoded = json['photo'];
      if (encoded is! String ||
          encoded.length > (ProfilePhotos.maxBytes * 4 / 3).ceil() + 4) {
        return null;
      }
      try {
        final bytes = base64Decode(encoded);
        final mime = ProfilePhotos.mime(bytes);
        if (bytes.length > ProfilePhotos.maxBytes ||
            mime == null ||
            mime != json['mime']) {
          return null;
        }
        return PairingResult(mode: mode, photo: bytes);
      } catch (_) {
        return null;
      }
    }
    final r = PairingResult(
      mode: mode,
      name: s('name', 80),
      server: s('server', 500),
      username: s('username', 200),
      password: s('password', 200),
      m3uUrl: s('m3u', 2000),
      epgUrl: s('epg', 2000),
      link: s(
          'link',
          switch (mode) {
            'styles' => PairingKind.stylesMaxChars,
            'wireguard' => PairingKind.wireguardMaxChars,
            _ => 4000,
          }),
      apiKey: s('key', 200),
    );
    if (mode == 'link' || mode == 'styles' || mode == 'wireguard') {
      return r.link.isNotEmpty ? r : null;
    }
    if (mode == 'smb') return r.server.isNotEmpty ? r : null;
    if (mode == 'server') {
      return r.server.isNotEmpty &&
              (r.username.isNotEmpty || r.apiKey.isNotEmpty)
          ? r
          : null;
    }
    if (mode == 'xtream' &&
        r.server.isNotEmpty &&
        r.username.isNotEmpty &&
        r.password.isNotEmpty) {
      return r;
    }
    if (mode == 'm3u' && r.m3uUrl.isNotEmpty) return r;
    return null;
  }
}

class PhonePairingSession {
  PhonePairingSession(
      {this.lifetime = const Duration(minutes: 10),
      this.kind = PairingKind.playlist});

  final Duration lifetime;

  final PairingKind kind;

  String get _kindSuffix => switch (kind) {
        PairingKind.playlist => '',
        PairingKind.link => 'link',
        PairingKind.mediaServer => 'server',
        PairingKind.photo => 'photo',
        PairingKind.wallpaper => 'wallpaper',
        PairingKind.apiKey => 'key',
        PairingKind.poster => 'poster',
        PairingKind.badges => 'badges',
        PairingKind.networkFolder => 'smb',
        PairingKind.dispatcharr => 'dispatcharr',
        PairingKind.tuliprox => 'tuliprox',
        PairingKind.styles => 'styles',
        PairingKind.wireguard => 'wireguard',
      };

  bool _accepts(PairingResult r) => kind.mode == null
      ? r.mode == 'xtream' || r.mode == 'm3u'
      : r.mode == kind.mode;

  final _results = StreamController<PairingResult>.broadcast();
  Stream<PairingResult> get results => _results.stream;

  HttpServer? _server;
  String? _lanUrl;
  late final String _token = _randomToken(8);
  late final List<int> _key = _randomBytes(32);
  late final String _sessionId = _b64url(_randomBytes(16));
  Timer? _relayPoll;
  Timer? _expiry;
  bool _done = false;
  String? _pageHtml;

  String? get lanUrl => _lanUrl;

  String get relayUrl => '$kPairRelayBase/p#$_sessionId.${_b64url(_key)}'
      '${_kindSuffix.isEmpty ? '' : '.$_kindSuffix'}';

  bool get isExpired => _done;

  Future<void> start() async {
    _expiry = Timer(lifetime, stop);
    _pageHtml = await rootBundle.loadString('assets/pair/pair.html');
    final ip = await _privateIpv4();
    if (ip == null) return;
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      _lanUrl = 'http://${ip.address}:${server.port}/p/$_token'
          '${_kindSuffix.isEmpty ? '' : '#$_kindSuffix'}';
      server.listen(_handle, onError: (Object e) {
        debugPrint('PhonePairing: server error $e');
      });
    } catch (e) {
      debugPrint('PhonePairing: could not open the local server: $e');
    }
  }

  void startRelayPolling() {
    if (kind.isWifiOnly || _done || _relayPoll != null) return;
    _relayPoll =
        Timer.periodic(const Duration(seconds: 2), (_) => _pollRelay());
  }

  void stopRelayPolling() {
    _relayPoll?.cancel();
    _relayPoll = null;
  }

  Future<void> stop() async {
    _done = true;
    stopRelayPolling();
    _expiry?.cancel();
    final server = _server;
    _server = null;
    await server?.close(force: true);
    if (!_results.isClosed) await _results.close();
  }

  void _deliver(PairingResult r) {
    if (_done || !_accepts(r)) return;
    _results.add(r);
    unawaited(stop());
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    PairingResult? received;
    res.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff');
    try {
      if (req.uri.path != '/p/$_token') {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      if (_done) {
        res.statusCode = HttpStatus.gone;
        return;
      }
      if (req.method == 'GET') {
        res.headers.contentType = ContentType.html;
        res.write(_pageHtml ?? '');
        return;
      }
      if (req.method != 'POST') {
        res.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      final body = await _readLimited(
          req,
          switch (kind) {
            PairingKind.photo || PairingKind.wallpaper => 2800000,

            PairingKind.styles => PairingKind.stylesMaxChars * 2,
            PairingKind.wireguard => PairingKind.wireguardMaxChars * 2,
            _ => 16 * 1024,
          });
      final result = body == null ? null : _decodeResult(body);
      if (result == null || !_accepts(result)) {
        res.statusCode = HttpStatus.badRequest;
        return;
      }
      if (result.photo case final photo?) {
        try {
          await compute(
              kind == PairingKind.wallpaper
                  ? HomeWallpaper.normalize
                  : ProfilePhotos.normalize,
              photo);
        } catch (_) {
          res.statusCode = HttpStatus.badRequest;
          return;
        }
      }
      res.statusCode = HttpStatus.noContent;
      received = result;
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
    } finally {
      await res.close();
    }

    if (received != null) _deliver(received);
  }

  static Future<String?> _readLimited(HttpRequest req, int max) async {
    final bytes = <int>[];
    var tooLarge = false;
    await for (final chunk in req.timeout(const Duration(seconds: 20))) {
      if (!tooLarge && bytes.length + chunk.length > max) {
        tooLarge = true;
        bytes.clear();
      }

      if (!tooLarge) bytes.addAll(chunk);
    }
    return tooLarge ? null : utf8.decode(bytes, allowMalformed: true);
  }

  static PairingResult? _decodeResult(String json) {
    try {
      return PairingResult.fromJson(jsonDecode(json));
    } catch (_) {
      return null;
    }
  }

  static Future<InternetAddress?> _privateIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      InternetAddress? fallback;
      for (final i in interfaces) {

        final name = i.name.toLowerCase();
        final virtual = name.contains('docker') ||
            name.contains('veth') ||
            name.contains('vethernet') ||
            isVpnInterfaceName(name) ||
            name.contains('virtualbox') ||
            name.contains('vmware');
        for (final a in i.addresses) {
          if (!_isPrivate(a)) continue;
          if (!virtual) return a;
          fallback ??= a;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static bool _isPrivate(InternetAddress a) {
    final b = a.rawAddress;
    if (b.length != 4) return false;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }

  bool _polling = false;

  Future<void> _pollRelay() async {
    if (_polling || _done) return;
    _polling = true;
    try {
      final res = await http
          .get(Uri.parse('$kPairRelayBase/api/s/$_sessionId'),
              headers: kRelayAppHeaders)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final result = await decryptRelayPayload(res.body, _key);
      if (result != null) _deliver(result);
    } catch (_) {

    } finally {
      _polling = false;
    }
  }

  @visibleForTesting
  static Future<PairingResult?> decryptRelayPayload(
      String body, List<int> key) async {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      final iv = base64.decode(json['iv'] as String);
      final ct = base64.decode(json['ct'] as String);
      if (ct.length < 16) return null;

      final box = SecretBox(ct.sublist(0, ct.length - 16),
          nonce: iv, mac: Mac(ct.sublist(ct.length - 16)));
      final clear =
          await AesGcm.with256bits().decrypt(box, secretKey: SecretKey(key));
      return _decodeResult(utf8.decode(clear));
    } catch (e) {
      debugPrint('PhonePairing: relay payload rejected: $e');
      return null;
    }
  }

  static final _rng = Random.secure();

  static List<int> _randomBytes(int n) =>
      List<int>.generate(n, (_) => _rng.nextInt(256));

  static String _b64url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _randomToken(int n) {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    return List.generate(n, (_) => alphabet[_rng.nextInt(alphabet.length)])
        .join();
  }
}

Future<InternetAddress?> privateLanIpv4() => PhonePairingSession._privateIpv4();

bool isVpnInterfaceName(String name) {
  final n = name.toLowerCase();
  return n.contains('tun') ||
      RegExp(r'^(?:ppp|wg|ipsec|tap|nordlynx|proton|vpn)\d*').hasMatch(n);
}

Future<bool> deviceOnVpn() async {
  try {

    final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false);
    return interfaces.any((i) => isVpnInterfaceName(i.name));
  } catch (_) {
    return false;
  }
}
