import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import 'cloud_transfer.dart';
import 'device_transfer.dart' show TransferError, TransferException;
import 'phone_pairing_service.dart' show kRelayAppHeaders;
import 'sync_merge.dart';
import 'sync_profile_match.dart';
import '../utils/constants.dart';

const int kSyncSecretLength = 16;

const Duration kSyncLinkLifetime = Duration(minutes: 10);

const int _snapshotSchema = 1;
const Duration _timeout = Duration(seconds: 30);

List<int> newSyncSecret() {
  final rng = Random.secure();
  return List.generate(kSyncSecretLength, (_) => rng.nextInt(256));
}

const _crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

String syncRecoveryCode(List<int> secret) {
  var bits = 0, value = 0;
  final out = StringBuffer();
  for (final byte in secret) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out.write(_crockford[(value >> bits) & 31]);
    }
    value &= (1 << bits) - 1;
  }
  if (bits > 0) out.write(_crockford[(value << (5 - bits)) & 31]);
  final s = out.toString();
  return [
    for (var i = 0; i < s.length; i += 4) s.substring(i, min(i + 4, s.length))
  ].join('-');
}

List<int>? parseSyncRecoveryCode(String code) {
  final clean = code
      .toUpperCase()
      .replaceAll(RegExp(r'[\s-]'), '')
      .replaceAll('O', '0')
      .replaceAll(RegExp('[IL]'), '1');
  const need = (kSyncSecretLength * 8 + 4) ~/ 5;
  if (clean.length != need) return null;
  var bits = 0, value = 0;
  final out = <int>[];
  for (final ch in clean.split('')) {
    final d = _crockford.indexOf(ch);
    if (d < 0) return null;
    value = (value << 5) | d;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.add((value >> bits) & 255);
    }
    value &= (1 << bits) - 1;
  }
  return out.length == kSyncSecretLength ? out : null;
}

Future<CloudTransfer> uploadSyncLink(List<int> secret, {SyncServer? server}) =>
    uploadCloudTransfer({
      'secret': base64Url.encode(secret),
      if (server != null) 'server': server.toJson(),
    }, kSyncLinkLifetime, kind: 'sync-link', once: true);

Future<({List<int> secret, SyncServer? server})> downloadSyncLink(
    String code) async {
  final data = await downloadCloudTransfer(code, kind: 'sync-link');
  try {
    final secret = base64Url.decode(data['secret'] as String);
    if (secret.length == kSyncSecretLength) {
      return (secret: secret, server: SyncServer.fromJson(data['server']));
    }
  } catch (_) {}
  throw const TransferException(TransferError.invalid);
}

class SyncRemote {
  const SyncRemote(this.version, this.snapshot);
  final int version;

  final SyncSnapshot? snapshot;
}

class SyncRevoked implements Exception {
  const SyncRevoked();
}

class SyncDeviceLimit implements Exception {
  const SyncDeviceLimit(this.max);
  final int max;
}

const int kSyncMaxDevices = 4;

class SyncRemoved implements Exception {
  const SyncRemoved();
}

String syncDeviceSlot(String deviceId) =>
    sha256.convert(ascii.encode(deviceId)).toString().substring(0, 32);

class SyncDeviceLabel {
  const SyncDeviceLabel(
      {required this.name,
      this.kind = 'other',
      this.app = '',
      this.playId,
      this.lanHost,
      this.lanPort,
      this.features});

  final String name;

  final String kind;

  final String app;

  final String? playId;
  final String? lanHost;
  final int? lanPort;

  final List<String>? features;

  SyncDeviceLabel withPlayOnTv(
          {String? playId,
          String? lanHost,
          int? lanPort,
          List<String>? features}) =>
      SyncDeviceLabel(
          name: name,
          kind: kind,
          app: app,
          playId: playId,
          lanHost: playId == null ? null : lanHost,
          lanPort: playId == null ? null : lanPort,
          features: playId == null ? null : features);

  String encode() => jsonEncode({
        'n': name.length > 60 ? name.substring(0, 60) : name,
        'k': kind,
        if (app.isNotEmpty) 'a': app,
        if (playId != null) 'r': playId,
        if (playId != null && lanHost != null) 'h': lanHost,
        if (playId != null && lanPort != null) 'p': lanPort,
        if (playId != null && features != null) 'f': features,
      });

  static SyncDeviceLabel? decode(String text) {
    try {
      final m = jsonDecode(text);
      if (m is! Map || m['n'] is! String) return null;
      return SyncDeviceLabel(
          name: m['n'] as String,
          kind: m['k'] is String ? m['k'] as String : 'other',
          app: m['a'] is String ? m['a'] as String : '',
          playId: m['r'] is String ? m['r'] as String : null,
          lanHost: m['h'] is String ? m['h'] as String : null,
          lanPort: m['p'] is num ? (m['p'] as num).toInt() : null,
          features: m['f'] is List
              ? [
                  for (final f in m['f'] as List)
                    if (f is String) f
                ]
              : null);
    } catch (_) {
      return null;
    }
  }
}

class SyncDeviceSlot {
  const SyncDeviceSlot(
      {required this.id,
      required this.seen,
      this.you = false,
      this.label,
      this.playOnline = false});

  final String id;

  final DateTime seen;

  final bool you;

  final SyncDeviceLabel? label;

  final bool playOnline;
}

class SyncDeviceSlots {
  const SyncDeviceSlots(this.max, this.devices);
  final int max;
  final List<SyncDeviceSlot> devices;
}

final _sealedLabels = <String, String>{};

String newSyncDeviceId() => base64Url
    .encode(List.generate(16, (_) => Random.secure().nextInt(256)))
    .replaceAll('=', '');

class SyncConflict implements Exception {
  const SyncConflict(this.current);
  final int current;
}

class SyncServer {
  const SyncServer(this.root,
      {this.tuliprox = false,
      this.dispatcharr = false,
      this.base = '',
      this.user = '',
      this.pass = ''});

  factory SyncServer.dispatcharrAt(String server,
      {required String apiKey, String user = ''}) {
    final base = server.replaceFirst(RegExp(r'/+$'), '');
    return SyncServer('$base/api/accounts/users/me/app-data',
        dispatcharr: true, base: base, user: user, pass: apiKey);
  }

  final String root;

  final bool tuliprox;

  final bool dispatcharr;

  final String base, user, pass;

  String get host => Uri.tryParse(root)?.host ?? '';

  static String get relayRoot => '$cloudTransferBase/api/sync';

  static Future<Map<String, String>> Function(SyncServer server, {bool fresh})?
      authFor;

  Map<String, Object?> toJson() => dispatcharr
      ? {
          'root': 'dispatcharr:$base',
          'dispatcharr': true,
          'base': base,
          'user': user,
          'pass': pass,
        }
      : {
          'root': root,
          if (tuliprox) ...{
            'tuliprox': true,
            'base': base,
            'user': user,
            'pass': pass,
          },
        };

  static SyncServer? fromJson(Object? json) {
    if (json is! Map) return null;
    String text(String k) => json[k] is String ? json[k] as String : '';
    if (json['dispatcharr'] == true && json['tuliprox'] != true) {
      if (!_isWebRoot(text('base')) || text('pass').isEmpty) return null;
      return SyncServer.dispatcharrAt(text('base'),
          apiKey: text('pass'), user: text('user'));
    }
    final root = json['root'];
    if (root is! String || !_isWebRoot(root)) return null;
    final tuliprox = json['tuliprox'] == true;
    if (tuliprox && (!_isWebRoot(text('base')) || text('user').isEmpty)) {
      return null;
    }
    return SyncServer(root.replaceFirst(RegExp(r'/+$'), ''),
        tuliprox: tuliprox,
        base: text('base').replaceFirst(RegExp(r'/+$'), ''),
        user: text('user'),
        pass: text('pass'));
  }

  static bool _isWebRoot(String s) {
    final u = Uri.tryParse(s);
    return u != null &&
        (u.scheme == 'https' || u.scheme == 'http') &&
        u.host.isNotEmpty;
  }

  @override
  bool operator ==(Object other) =>
      other is SyncServer &&
      other.root == root &&
      other.tuliprox == tuliprox &&
      other.dispatcharr == dispatcharr &&
      other.base == base &&
      other.user == user &&
      other.pass == pass;

  @override
  int get hashCode =>
      Object.hash(root, tuliprox, dispatcharr, base, user, pass);

  @override
  String toString() => tuliprox
      ? 'Tuliprox on $host'
      : dispatcharr
          ? 'Dispatcharr on $host'
          : 'sync server $host';
}

enum SyncServerProblem {

  off,

  signIn,

  full,

  tooBig,

  network,
}

class SyncServerRefused implements Exception {
  const SyncServerRefused(this.problem, {this.size, this.limit});
  final SyncServerProblem problem;

  final int? size, limit;

  @override
  String toString() => 'SyncServerRefused(${problem.name}'
      '${size != null ? ', $size of ${limit ?? '?'} bytes' : ''})';
}

class SyncMoved implements Exception {
  const SyncMoved(this.server, this.version);
  final SyncServer? server;

  final int version;
}

class SyncClient {
  SyncClient(this.keys,
      {this.deviceId,
      this.label,
      http.Client? client,
      String? root,
      this.auth = const {},
      this.reauth,
      this.appData = false,
      Duration? settle})
      : _http = client ?? http.Client(),
        root = root ?? SyncServer.relayRoot,
        _settle = settle ?? appDataSettle;

  final VaultKeys keys;

  final String? deviceId;

  final String? label;
  final http.Client _http;

  final String root;

  Map<String, String> auth;

  final Future<Map<String, String>> Function()? reauth;

  final bool appData;

  final Duration _settle;

  static Duration appDataSettle = const Duration(milliseconds: 1500);

  static Future<SyncClient> forSecret(List<int> secret,
      {String? deviceId,
      String? label,
      http.Client? client,
      SyncServer? server}) async {
    final keys = await VaultKeys.fromMaster(secret);
    String? sealed;
    if (label != null && deviceId != null) {
      final cacheKey = '${keys.id}|$label';
      sealed = _sealedLabels[cacheKey] ??= base64Url
          .encode(await sealVaultBlob(keys, utf8.encode(label)))
          .replaceAll('=', '');
    }
    final authFor = SyncServer.authFor;
    final appData = server != null && server.dispatcharr;
    final auth = appData
        ? {'X-API-Key': server.pass}
        : server == null || authFor == null
            ? const <String, String>{}
            : await authFor(server);
    return SyncClient(keys,
        deviceId: deviceId,
        label: sealed,
        client: client,
        root: server?.root,
        auth: auth,
        appData: appData,
        reauth: server != null && server.tuliprox
            ? () async => authFor == null
                ? const <String, String>{}
                : await authFor(server, fresh: true)
            : null);
  }

  Uri get _uri => Uri.parse('$root/${keys.id}');

  Map<String, String> get _headers => {
        ...kRelayAppHeaders,
        ...auth,
        if (deviceId != null) 'X-Sync-Device': deviceId!,
        if (deviceId != null && label != null) 'X-Sync-Label': label!,
      };

  Uri get _devicesUri => Uri.parse('$root/${keys.id}/devices');

  Future<SyncDeviceSlots> devices() async {
    if (appData) return _appDevices();
    final res = await _call(() => _http
        .get(_devicesUri, headers: {..._headers, 'X-Vault-Token': keys.token}));

    if (res.statusCode == 410) throw const SyncRevoked();
    if (res.statusCode != 200) {
      throw const TransferException(TransferError.unreachable);
    }
    final Map<String, Object?> body;
    try {
      body = (jsonDecode(res.body) as Map).cast<String, Object?>();
    } catch (_) {
      throw const TransferException(TransferError.invalid);
    }
    final slots = <SyncDeviceSlot>[];
    for (final d in body['devices'] as List? ?? const []) {
      if (d is! Map || d['id'] is! String || d['seen'] is! num) continue;
      slots.add(SyncDeviceSlot(
          id: d['id'] as String,
          seen: DateTime.fromMillisecondsSinceEpoch(
              ((d['seen'] as num) * 1000).round()),
          you: d['you'] == true,
          playOnline: d['play'] == true,
          label: d['label'] is String
              ? await _openLabel(d['label'] as String)
              : null));
    }
    return SyncDeviceSlots(
        (body['max'] as num?)?.toInt() ?? kSyncMaxDevices, slots);
  }

  Future<SyncDeviceLabel?> _openLabel(String sealed) async {
    try {
      final clear = await openVaultBlob(
          keys, base64Url.decode(base64Url.normalize(sealed)));
      return clear == null ? null : SyncDeviceLabel.decode(utf8.decode(clear));
    } catch (_) {
      return null;
    }
  }

  Future<void> removeDevice(String slot) async {
    if (appData) return _appRemoveDevice(slot);
    final res = await _call(() => _http.delete(Uri.parse('$_devicesUri/$slot'),
        headers: {...kRelayAppHeaders, ...auth, 'X-Vault-Token': keys.token}));
    if (res.statusCode == 410) throw const SyncRevoked();
    if (res.statusCode != 204 && res.statusCode != 404) {
      throw const TransferException(TransferError.unreachable);
    }
  }

  Future<SyncRemote> fetch({int? knownVersion}) async {
    if (appData) return _appFetch(knownVersion);
    final res = await _call(() => _http.get(_uri, headers: {
          ..._headers,
          if (knownVersion != null && knownVersion > 0)
            'If-None-Match': '"$knownVersion"',
        }));
    if (res.statusCode == 404) return const SyncRemote(0, SyncSnapshot.empty);
    final version = _etag(res);
    if (res.statusCode == 304 && version != null) {
      return SyncRemote(version, null);
    }
    if (res.statusCode != 200 || version == null) {
      throw const TransferException(TransferError.unreachable);
    }
    return SyncRemote(version, await _open(res.bodyBytes, version));
  }

  Future<SyncSnapshot> _open(Uint8List blob, int version) async {
    final snapshot = await _openSyncBlob(keys, blob);
    if (snapshot == null) throw const TransferException(TransferError.invalid);
    if (snapshot is _Revoked) throw const SyncRevoked();
    if (snapshot is _Moved) throw SyncMoved(snapshot.server, version);
    return snapshot;
  }

  int lastPutBytes = 0;

  Future<int> put(SyncSnapshot snapshot, int expected) async {
    final blob = await _sealSyncBlob(keys,
        {'kind': 'sync', 'schema': _snapshotSchema, ...snapshot.toJson()});
    lastPutBytes = blob.length;
    if (appData) return _appPut(blob, expected);
    final res = await _call(() => _http.put(_uri,
        headers: {
          ..._headers,
          'Content-Type': 'application/octet-stream',
          'X-Vault-Token': keys.token,
          'If-Match': '"$expected"',
        },
        body: blob));
    final version = _etag(res);
    switch (res.statusCode) {
      case 204 when version != null:
        return version;
      case 412:
        throw SyncConflict(version ?? 0);
      case 413:
      case 507:
        throw const TransferException(TransferError.tooBig);
      default:
        throw const TransferException(TransferError.unreachable);
    }
  }

  Future<void> revoke() async {
    final blob = await _sealSyncBlob(
        keys, {'kind': 'sync', 'schema': _snapshotSchema, 'revoked': true});
    if (appData) {
      await _appWrite((_) => {'b': _b64(blob)}, bump: true, confirm: false);
      return;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      final current = await _currentVersion();
      final res = await _call(() => _http.put(_uri,
          headers: {
            ..._headers,
            'Content-Type': 'application/octet-stream',
            'X-Vault-Token': keys.token,
            'If-Match': '"$current"',
            'X-Sync-Revoke': '1',
          },
          body: blob));

      if (res.statusCode == 204 || res.statusCode == 410) return;
      if (res.statusCode != 412) break;
    }
    throw const TransferException(TransferError.unreachable);
  }

  Future<int> _currentVersion() async {
    final res = await _call(
        () => _http.get(_uri, headers: {..._headers, 'If-None-Match': '"0"'}));
    if (res.statusCode == 404) return 0;
    return _etag(res) ?? 0;
  }

  Future<void> delete() async {
    if (appData) {
      final res =
          await _call(() => _http.delete(_appUri, headers: _appHeaders));
      _appRefusal(res);
      if (res.statusCode != 204 && res.statusCode != 404) {
        throw const TransferException(TransferError.unreachable);
      }
      return;
    }
    final res = await _call(() => _http.delete(_uri,
        headers: {...kRelayAppHeaders, ...auth, 'X-Vault-Token': keys.token}));
    if (res.statusCode != 204 && res.statusCode != 404) {
      throw const TransferException(TransferError.unreachable);
    }
  }

  Future<void> leave() async {
    if (deviceId == null) return;
    if (appData) return _appLeave();
    final res = await _call(() => _http.delete(
        Uri.parse('$root/${keys.id}/device'),
        headers: {..._headers, 'X-Vault-Token': keys.token}));
    if (res.statusCode != 204 && res.statusCode != 404) {
      throw const TransferException(TransferError.unreachable);
    }
  }

  Uri get _appUri => Uri.parse('$root/vespertv.sync.${keys.id}/');

  Map<String, String> get _appHeaders => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'AfterglowTV',
        ...auth,
      };

  void _appRefusal(http.Response res) {
    if (res.statusCode == 401) {
      throw const SyncServerRefused(SyncServerProblem.signIn);
    }
    if (res.statusCode == 403) {
      throw const SyncServerRefused(SyncServerProblem.network);
    }
    if (res.statusCode == 404 && _appCode(res) == null) {
      throw const SyncServerRefused(SyncServerProblem.off);
    }
  }

  static String? _appCode(http.Response res) {
    try {
      final m = jsonDecode(utf8.decode(res.bodyBytes));
      return m is Map && m['code'] is String ? m['code'] as String : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> _appRead() async {
    final res = await _call(() => _http.get(_appUri, headers: _appHeaders));
    if (res.statusCode == 404 && _appCode(res) == 'key_not_found') return null;
    _appRefusal(res);
    if (res.statusCode != 200) {
      throw const TransferException(TransferError.unreachable);
    }
    try {
      final m = jsonDecode(utf8.decode(res.bodyBytes));
      if (m is Map) return m.cast<String, Object?>();
    } catch (_) {}
    throw const TransferException(TransferError.invalid);
  }

  static int _appVersion(Map<String, Object?>? value) =>
      (value?['v'] as num?)?.toInt() ?? 0;

  String? get _slot => deviceId == null ? null : syncDeviceSlot(deviceId!);

  static int _appNextVersion(int now) => max(
      now + 1,
      DateTime.now().millisecondsSinceEpoch * 1000 +
          Random.secure().nextInt(1000));

  static String _b64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  void _appCheckGone(Map<String, Object?> value) {
    final gone = value['g'];
    if (gone is List && _slot != null && gone.contains(_slot)) {
      throw const SyncRemoved();
    }
  }

  Future<SyncRemote> _appFetch(int? knownVersion) async {
    final value = await _appRead();
    if (value == null) return const SyncRemote(0, SyncSnapshot.empty);
    _appCheckGone(value);
    final version = _appVersion(value);
    if (knownVersion != null && knownVersion > 0 && version == knownVersion) {
      return SyncRemote(version, null);
    }
    final b = value['b'];
    if (b is! String) throw const TransferException(TransferError.invalid);
    final Uint8List blob;
    try {
      blob = base64Url.decode(base64Url.normalize(b));
    } catch (_) {
      throw const TransferException(TransferError.invalid);
    }
    return SyncRemote(version, await _open(blob, version));
  }

  Future<int> _appPut(Uint8List blob, int expected) => _appWrite((current) {
        final devices = <String, Object?>{
          if (current?['d'] case final Map d) ...d.cast<String, Object?>(),
        };
        final slot = _slot;
        if (slot != null) {
          devices[slot] = {
            's': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            if (label != null) 'l': label,
          };
        }
        return {
          'b': _b64(blob),
          if (devices.isNotEmpty) 'd': devices,
          if (current?['g'] case final List g) 'g': g,
        };
      }, expected: expected, bump: true, confirm: true);

  Future<int> _appWrite(
      Map<String, Object?> Function(Map<String, Object?>? current) build,
      {int? expected,
      required bool bump,
      required bool confirm}) async {
    final current = await _appRead();
    final now = _appVersion(current);
    if (expected != null && now != expected) throw SyncConflict(now);
    if (expected != null && current != null) _appCheckGone(current);
    final version = bump ? _appNextVersion(now) : now;
    final nonce = _b64(List.generate(9, (_) => Random.secure().nextInt(256)));
    final body = jsonEncode({...build(current), 'v': version, 'w': nonce});
    final bytes = utf8.encode(body).length;
    await _appCheckRoom(bytes);
    final res =
        await _call(() => _http.put(_appUri, headers: _appHeaders, body: body));
    if (res.statusCode == 413 || res.statusCode == 409) {
      final code = _appCode(res);
      final limits = await _appLimits();
      throw SyncServerRefused(
          code == 'value_too_large' || code == 'body_too_large'
              ? SyncServerProblem.tooBig
              : SyncServerProblem.full,
          size: bytes,
          limit: limits?.perApp);
    }
    _appRefusal(res);
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw const TransferException(TransferError.unreachable);
    }
    if (confirm) {
      await Future<void>.delayed(_settle);
      final back = await _appRead();
      if (back == null || back['w'] != nonce) {
        debugPrint('Sync: another device wrote to Dispatcharr at the same '
            'moment: merging again');
        throw SyncConflict(_appVersion(back));
      }
    }
    return version;
  }

  ({int perApp, int? room})? _limits;

  Future<({int perApp, int? room})?> _appLimits() async {
    if (_limits != null) return _limits;
    try {
      final res = await _call(
          () => _http.get(Uri.parse('$root/'), headers: _appHeaders));
      if (res.statusCode != 200) return null;
      final m = jsonDecode(utf8.decode(res.bodyBytes));
      if (m is! Map || m['limits'] is! Map) return null;
      final limits = m['limits'] as Map;
      final perApp = (limits['max_value_bytes'] as num?)?.toInt();
      if (perApp == null) return null;
      final maxTotal = (limits['max_total_bytes'] as num?)?.toInt();
      final total = (m['total_bytes'] as num?)?.toInt();
      var ours = 0;
      for (final a in m['apps'] as List? ?? const []) {
        if (a is Map && a['key'] == 'vespertv.sync.${keys.id}') {
          ours = (a['bytes'] as num?)?.toInt() ?? 0;
        }
      }
      return _limits = (
        perApp: perApp,
        room:
            maxTotal == null || total == null ? null : maxTotal - total + ours,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _appCheckRoom(int bytes) async {
    final limits = await _appLimits();
    if (limits == null) return;
    if (bytes > limits.perApp) {
      throw SyncServerRefused(SyncServerProblem.tooBig,
          size: bytes, limit: limits.perApp);
    }
    final room = limits.room;
    if (room != null && bytes > room) {
      throw SyncServerRefused(SyncServerProblem.full, size: bytes, limit: room);
    }
  }

  Future<void> checkRoomFor(SyncSnapshot snapshot) async {
    if (!appData) return;
    final blob = await _sealSyncBlob(keys,
        {'kind': 'sync', 'schema': _snapshotSchema, ...snapshot.toJson()});

    final bytes = jsonEncode({
      'b': _b64(blob),
      'v': _appNextVersion(0),
      'w': 'x' * 12,
      'd': {
        'x' * 32: {'s': 0, 'l': label ?? ''}
      },
    }).length;

    await _appCheckRoom(bytes + 1024);
  }

  Future<void> markMoved(SyncServer? server) async {
    if (!appData) return;
    final blob = await _sealSyncBlob(keys, {
      'kind': 'sync',
      'schema': _snapshotSchema,
      'moved': {'server': server?.toJson()},
    });
    await _appWrite((_) => {'b': _b64(blob)}, bump: true, confirm: false);
  }

  Future<SyncDeviceSlots> _appDevices() async {
    final value = await _appRead();
    final slots = <SyncDeviceSlot>[];
    if (value?['d'] case final Map d) {
      for (final e in d.entries) {
        final row = e.value;
        if (e.key is! String || row is! Map || row['s'] is! num) continue;
        slots.add(SyncDeviceSlot(
            id: e.key as String,
            seen: DateTime.fromMillisecondsSinceEpoch(
                (row['s'] as num).toInt() * 1000),
            you: e.key == _slot,
            label: row['l'] is String
                ? await _openLabel(row['l'] as String)
                : null));
      }
    }
    slots.sort((a, b) => b.seen.compareTo(a.seen));
    return SyncDeviceSlots(0, slots);
  }

  Future<void> _appRemoveDevice(String slot) async {
    if (await _appRead() == null) return;
    await _appWrite((current) {
      final devices = <String, Object?>{
        if (current?['d'] case final Map d) ...d.cast<String, Object?>(),
      }..remove(slot);
      final gone = [
        if (current?['g'] case final List g) ...g.whereType<String>(),
      ];
      if (!gone.contains(slot)) gone.add(slot);
      return {
        ...?current,
        'd': devices,

        'g': gone.length > 50 ? gone.sublist(gone.length - 50) : gone,
      };
    }, bump: false, confirm: false);
  }

  Future<void> _appLeave() async {
    final current = await _appRead();
    final d = current?['d'];
    if (d is! Map || !d.containsKey(_slot)) return;
    await _appWrite(
        (now) => {
              ...?now,
              'd': <String, Object?>{
                if (now?['d'] case final Map d) ...d.cast<String, Object?>(),
              }..remove(_slot),
            },
        bump: false,
        confirm: false);
  }

  void close() => _http.close();

  static int? _etag(http.Response res) {
    final m = RegExp(r'(\d+)').firstMatch(res.headers['etag'] ?? '');
    return m == null ? null : int.parse(m.group(1)!);
  }

  Future<http.Response> _call(Future<http.Response> Function() send) async {
    try {
      var res = await send().timeout(_timeout);
      final again = reauth;
      if (again != null) {

        if (res.statusCode == 401) {
          auth = await again();
          res = await send().timeout(_timeout);
          if (res.statusCode == 401) {
            throw const SyncServerRefused(SyncServerProblem.signIn);
          }
        }
        if (res.statusCode == 403 &&
            res.headers['x-sync-error'] == null &&
            res.body.trim() == 'feature_disabled') {
          throw const SyncServerRefused(SyncServerProblem.off);
        }
        if (res.statusCode == 507) {
          throw const SyncServerRefused(SyncServerProblem.full);
        }
      }
      if (res.statusCode == 429) {
        throw const TransferException(TransferError.unreachable);
      }
      if (res.statusCode == 403 &&
          res.headers['x-sync-error'] == 'device-limit') {
        throw SyncDeviceLimit(
            int.tryParse(res.headers['x-sync-max-devices'] ?? '') ??
                kSyncMaxDevices);
      }
      if (res.statusCode == 403 &&
          res.headers['x-sync-error'] == 'device-removed') {
        throw const SyncRemoved();
      }
      return res;
    } on TransferException {
      rethrow;
    } on SyncDeviceLimit {
      rethrow;
    } on SyncRemoved {
      rethrow;
    } on SyncServerRefused {
      rethrow;
    } catch (e) {

      final why = switch (e) {
        SocketException(:final osError?) => 'network: ${osError.message}',
        SocketException(:final message) => 'network: $message',
        http.ClientException(:final message) => 'connection: $message',
        TimeoutException() => 'no answer in ${_timeout.inSeconds} s',
        _ => '${e.runtimeType}',
      };
      debugPrint('Sync: ${Uri.tryParse(root)?.host ?? '?'} not reached ($why)');
      throw const TransferException(TransferError.unreachable);
    }
  }
}

class _Revoked extends SyncSnapshot {
  const _Revoked() : super(const {}, const {});
}

class _Moved extends SyncSnapshot {
  const _Moved(this.server) : super(const {}, const {});
  final SyncServer? server;
}

Future<Uint8List> _sealSyncBlob(VaultKeys keys, Map<String, Object?> json) =>
    Isolate.run(
        () => sealVaultBlob(keys, gzip.encode(utf8.encode(jsonEncode(json)))));

Future<SyncSnapshot?> _openSyncBlob(VaultKeys keys, Uint8List blob) =>
    Isolate.run(() async {
      final clear = await openVaultBlob(keys, blob);
      if (clear == null) return null;
      try {
        final env = jsonDecode(utf8.decode(gzip.decode(clear)));
        if (env is! Map || env['kind'] != 'sync') return null;
        if (env['revoked'] == true) return const _Revoked();
        if (env['moved'] case final Map moved) {
          return _Moved(SyncServer.fromJson(moved['server']));
        }
        return SyncSnapshot.fromJson(env);
      } catch (_) {
        return null;
      }
    });

class SyncState {
  const SyncState({
    required this.secret,
    this.deviceId,
    this.version = 0,
    this.base,
    this.pending = const {},
    this.deferred = const {},
    this.lastSync,
    this.server,
    this.relayChecked,
  });

  final List<int> secret;

  final SyncServer? server;

  final String? deviceId;
  final int version;

  final SyncSnapshot? base;
  final Map<String, int> pending;

  final Map<String, Object?> deferred;
  final DateTime? lastSync;

  final DateTime? relayChecked;

  SyncState copyWith({
    int? version,
    SyncSnapshot? base,
    Map<String, int>? pending,
    Map<String, Object?>? deferred,
    DateTime? lastSync,
    Object? server = _keep,
    DateTime? relayChecked,
  }) =>
      SyncState(
        secret: secret,
        deviceId: deviceId,
        version: version ?? this.version,
        base: base ?? this.base,
        pending: pending ?? this.pending,
        deferred: deferred ?? this.deferred,
        lastSync: lastSync ?? this.lastSync,
        server: identical(server, _keep)
            ? this.server
            : (identical(server, relay) ? null : server as SyncServer?),
        relayChecked: relayChecked ?? this.relayChecked,
      );

  SyncState movedTo(SyncServer? server,
          {required int version, required SyncSnapshot? base}) =>
      SyncState(
        secret: secret,
        deviceId: deviceId,
        version: version,
        base: base,
        pending: pending,
        deferred: deferred,
        lastSync: lastSync,
        server: server,
      );

  static const _keep = Object();

  static const relay = _Relay();

  Map<String, Object?> toJson() => {
        'secret': base64Url.encode(secret),
        if (deviceId != null) 'device': deviceId,
        'version': version,
        if (base != null) 'base': base!.toJson(),
        'pending': pending,
        if (deferred.isNotEmpty) 'deferred': deferred,
        if (lastSync != null) 'lastSync': lastSync!.millisecondsSinceEpoch,
        if (server != null) 'server': server!.toJson(),
        if (relayChecked != null)
          'relayChecked': relayChecked!.millisecondsSinceEpoch,
      };

  static SyncState? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final secret = base64Url.decode(json['secret'] as String);
      if (secret.length != kSyncSecretLength) return null;
      final pending = json['pending'];
      final deferred = json['deferred'];
      final last = json['lastSync'];
      final device = json['device'];
      final checked = json['relayChecked'];
      return SyncState(
        secret: secret,
        deviceId: device is String ? device : null,
        version: json['version'] as int? ?? 0,
        base: json['base'] == null ? null : SyncSnapshot.fromJson(json['base']),
        pending: pending is Map
            ? {
                for (final e in pending.entries)
                  if (e.value is int) '${e.key}': e.value as int
              }
            : const {},
        deferred:
            deferred is Map ? Map<String, Object?>.from(deferred) : const {},
        lastSync:
            last is int ? DateTime.fromMillisecondsSinceEpoch(last) : null,
        server: SyncServer.fromJson(json['server']),
        relayChecked: checked is int
            ? DateTime.fromMillisecondsSinceEpoch(checked)
            : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class _Relay {
  const _Relay();
}

abstract class SyncStore {
  Future<SyncState?> load();

  Future<void> save(SyncState? state);
}

class FileSyncStore implements SyncStore {
  FileSyncStore(this.path);
  final String path;

  SyncState? _cached;
  bool _loaded = false;

  @override
  Future<SyncState?> load() async {
    if (_loaded) return _cached;
    try {
      final target = path;
      final json = await Isolate.run(() {
        final file = File(target);
        return file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;
      });
      _cached = json == null ? null : SyncState.fromJson(json);
    } catch (_) {
      _cached = null;
    }
    _loaded = true;
    return _cached;
  }

  @override
  Future<void> save(SyncState? state) async {
    _cached = state;
    _loaded = true;
    final target = path;
    if (state == null) {
      final file = File(target);
      if (await file.exists()) await file.delete();
      _markHeld(false);
      return;
    }
    final json = state.toJson();
    await Isolate.run(() {
      final tmp = File('$target.tmp');
      tmp.writeAsStringSync(jsonEncode(json), flush: true);
      tmp.renameSync(target);
    });
    _markHeld(state.deferred.isNotEmpty);
    markChecked();
  }

  File get _heldMarker => File('$path.held');

  void _markHeld(bool held) {
    try {
      final marker = _heldMarker;
      if (held == marker.existsSync()) return;
      if (held) {
        marker.writeAsStringSync('');
      } else {
        marker.deleteSync();
      }
    } catch (_) {

    }
  }

  File get _checkedMarker => File('$path.held-checked');

  bool hasHeld() {
    try {
      if (_heldMarker.existsSync()) return true;
      return !_checkedMarker.existsSync() && File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  void markChecked() {
    try {
      final checked = _checkedMarker;
      if (!checked.existsSync()) checked.writeAsStringSync('');
    } catch (_) {}
  }
}

abstract class SyncData {
  Future<Map<String, Object?>> exportForSync();

  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed);
}

class SyncResult {
  const SyncResult(
      {required this.pulled,
      required this.pushed,
      this.applied = const {},
      this.deferred = 0,
      this.busy = false,
      this.bytes = 0,
      this.pushLater = false});

  final bool pushLater;

  final int pulled;

  final bool pushed;

  final Set<String> applied;

  final int deferred;

  final bool busy;

  final int bytes;
}

class SyncEngine {
  SyncEngine(this.store, this.data,
      {DateTime Function()? clock,
      this.newestFirst,
      this.keepWhenMissing,
      this.keepWhenServerMissing})
      : _now = clock ?? DateTime.now;

  final SyncStore store;
  final SyncData data;
  final DateTime Function() _now;

  final bool Function(String key)? newestFirst;

  final bool Function(String key)? keepWhenMissing;

  final bool Function(String key, Map<String, Object?> serverValues)?
      keepWhenServerMissing;

  Future<void>? _running;

  String? deviceLabel;

  Future<void> start(List<int> secret,
          {String? deviceId, SyncServer? server}) =>
      store.save(SyncState(
          secret: secret,
          deviceId: deviceId ?? newSyncDeviceId(),
          server: server));

  Future<String> homeNote(SyncServer? server) async {
    final state = await store.load();
    final id =
        state == null ? '' : (await VaultKeys.fromMaster(state.secret)).id;
    return jsonEncode({'id': id, 'server': server?.toJson()});
  }

  Future<({SyncServer? server})?> movedElsewhere() async {
    final state = await store.load();
    if (state == null) return null;
    final note = await _noteIn(state.base?.values, state.secret);
    if (note == null || note.server == state.server) return null;
    return note;
  }

  static Future<({SyncServer? server})?> _noteIn(
      Map<String, Object?>? values, List<int> secret) async {
    final v = values?[AppConstants.keySyncHome];
    final text = v is Map ? v['v'] : v;
    if (text is! String) return null;
    try {
      final m = jsonDecode(text);
      if (m is! Map) return null;
      if (m['id'] != (await VaultKeys.fromMaster(secret)).id) return null;
      final server = SyncServer.fromJson(m['server']);
      if (m['server'] != null && server == null) return null;
      return (server: server);
    } catch (_) {
      return null;
    }
  }

  Future<void> switchTo(SyncServer? target,
      {required bool follow, http.Client? httpClient}) async {
    final state = await store.load();
    if (state == null || state.server == target) return;
    var version = 0;
    SyncSnapshot? base = state.base;
    if (!follow) {
      final client = await SyncClient.forSecret(state.secret,
          client: httpClient, server: target);
      try {
        final there = await client.fetch();
        final note = await _noteIn(there.snapshot?.values, state.secret);
        final arrived = note != null && note.server == target;
        if (there.version > 0 && !arrived) {
          version = there.version;
          base = there.snapshot;
        }
      } on SyncMoved catch (e) {

        version = e.version;
        base = SyncSnapshot.empty;
      } finally {
        if (httpClient == null) client.close();
      }
    }
    await store.save(state.movedTo(target, version: version, base: base));
    debugPrint('Sync: ${follow ? 'following the sync' : 'moving the sync'} to '
        '${target ?? "Afterglow TV's server"}');
    final old = await SyncClient.forSecret(state.secret,
        deviceId: state.deviceId, client: httpClient, server: state.server);
    try {
      await old.leave();
    } catch (_) {

    } finally {
      if (httpClient == null) old.close();
    }
  }

  Future<void> keepRelayCopy({http.Client? httpClient}) async {
    final state = await store.load();
    if (state == null || state.server == null) return;
    final checked = state.relayChecked;
    if (checked != null &&
        _now().difference(checked) < const Duration(days: 20)) {
      return;
    }
    final client = await SyncClient.forSecret(state.secret, client: httpClient);
    try {
      await client.fetch();
    } catch (_) {

    } finally {
      if (httpClient == null) client.close();
    }
    final now = await store.load();
    if (now != null && now.server == state.server) {
      await store.save(now.copyWith(relayChecked: _now()));
    }
  }

  Future<void> stop({bool leave = false, http.Client? client}) async {
    final state = leave ? await store.load() : null;
    if (state != null && state.deviceId != null) {
      final c = await SyncClient.forSecret(state.secret,
          deviceId: state.deviceId, client: client, server: state.server);
      try {
        await c.leave();
      } catch (_) {
      } finally {
        if (client == null) c.close();
      }
    }
    await store.save(null);
  }

  Future<SyncResult?> sync(
      {http.Client? client,
      bool Function(String key)? applyNow,
      bool pushLocal = true}) async {
    final running = _running;
    if (running != null) {
      await running;
      return const SyncResult(pulled: 0, pushed: false);
    }
    final done = Completer<void>();
    _running = done.future;
    try {
      return await _sync(client, applyNow, pushLocal, false);
    } finally {
      _running = null;
      done.complete();
    }
  }

  Future<SyncResult?> applyHeld() async {
    final running = _running;
    if (running != null) await running;
    final done = Completer<void>();
    _running = done.future;
    try {
      return await _sync(null, null, false, true);
    } finally {
      _running = null;
      done.complete();
    }
  }

  Future<bool> hasLocalChanges() async {
    final state = await store.load();
    if (state == null) return false;
    final local = _effectiveLocal(state, await data.exportForSync());
    final base = state.base?.values ?? const {};
    for (final key in {...local.keys, ...base.keys}) {
      if (!syncValuesEqual(local[key], base[key])) return true;
    }
    return false;
  }

  Map<String, Object?> _effectiveLocal(
      SyncState state, Map<String, Object?> local) {
    final base = state.base?.values ?? const {};
    final keep = keepWhenMissing;
    final missing = keep == null
        ? const <String>[]
        : [
            for (final k in base.keys)
              if (!local.containsKey(k) && keep(k)) k
          ];
    if (state.deferred.isEmpty && missing.isEmpty) return local;
    final out = {...local};
    for (final k in missing) {
      out[k] = base[k];
    }
    for (final e in state.deferred.entries) {

      final v = syncValuesEqual(local[e.key], e.value)
          ? base[e.key]
          : rebaseHeldEdit(e.value, local[e.key], base[e.key], key: e.key);
      if (v == null) {
        out.remove(e.key);
      } else {
        out[e.key] = v;
      }
    }
    return out;
  }

  SyncSnapshot _withKeptKeys(
      SyncSnapshot? base, SyncSnapshot remote, Map<String, Object?> local) {
    final keep = keepWhenServerMissing;
    if (keep == null || base == null) return remote;
    final kept = [
      for (final e in base.values.entries)
        if (!remote.values.containsKey(e.key) &&
            local.containsKey(e.key) &&
            keep(e.key, remote.values))
          e.key
    ];
    if (kept.isEmpty) return remote;
    debugPrint('Sync: kept ${kept.length} list(s) another device left out: '
        '${kept.take(6).map(syncKeyLabel).join(', ')}'
        '${kept.length > 6 ? ' +${kept.length - 6} more' : ''}');
    return SyncSnapshot({
      ...remote.values,
      for (final k in kept) k: base.values[k],
    }, {
      ...remote.stamps,
      for (final k in kept)
        if (base.stamps[k] != null) k: base.stamps[k]!,
    });
  }

  Future<SyncResult?> _sync(http.Client? httpClient,
      bool Function(String key)? applyNow, bool pushLocal, bool offline) async {
    var state = await store.load();
    if (state == null) return null;
    if (offline && (state.base == null || state.deferred.isEmpty)) {
      return SyncResult(
          pulled: 0, pushed: false, deferred: state.deferred.length);
    }
    if (state.deviceId == null) {

      state = SyncState(
          secret: state.secret,
          deviceId: newSyncDeviceId(),
          version: state.version,
          base: state.base,
          pending: state.pending,
          deferred: state.deferred,
          lastSync: state.lastSync);
    }
    final local = await data.exportForSync();

    final effective = _effectiveLocal(state, local);

    final deferred = {
      for (final e in state.deferred.entries)
        if (syncValuesEqual(local[e.key], e.value)) e.key: e.value
    };
    state = state.copyWith(
        pending: stampLocalChanges(state.base, effective, state.pending,
            _now().millisecondsSinceEpoch));
    await store.save(state);

    final client = offline
        ? null
        : await SyncClient.forSecret(state.secret,
            deviceId: state.deviceId,
            label: deviceLabel,
            client: httpClient,
            server: state.server);
    try {
      for (var attempt = 0;; attempt++) {
        final remote = client == null
            ? SyncRemote(state!.version, null)
            : await client.fetch(
                knownVersion: state!.base == null ? null : state.version);

        if (!offline &&
            !pushLocal &&
            remote.snapshot == null &&
            remote.version != 0 &&
            deferred.isEmpty) {
          return SyncResult(
              pulled: 0,
              pushed: false,
              deferred: state.deferred.length,
              pushLater: true);
        }

        final remoteSnap = remote.snapshot ?? state.base!;

        final base = remote.version == 0 && !offline ? null : state.base;
        final pendingJoin = deferred.containsKey(AppConstants.keyPlaylists) ||
            deferred.containsKey(AppConstants.keyViewerProfiles);
        final matched = base == null || pendingJoin
            ? matchSyncJoin(effective, remoteSnap.values, source: local)
            : effective;
        final remapped = !syncValuesEqual(matched, effective);
        final merged = mergeSync(
            base: base,
            local: matched,
            remote: _withKeptKeys(base, remoteSnap, matched),
            pending: remapped
                ? stampLocalChanges(
                    base, matched, const {}, _now().millisecondsSinceEpoch)
                : state.pending,
            newestFirst: newestFirst);

        final holdJoin = applyNow != null &&
            (!applyNow(AppConstants.keyPlaylists) ||
                !applyNow(AppConstants.keyViewerProfiles)) &&
            (remapped ||
                (pendingJoin &&
                    !syncValuesEqual(
                        matchSyncJoin(local, remoteSnap.values), local)));

        final changed = <String, Object?>{};
        final removed = <String>{};
        final hold = <String, Object?>{};
        for (final key in {...merged.values.keys, ...local.keys}) {
          final v = merged.values[key];
          if (syncValuesEqual(v, local[key])) continue;
          if (holdJoin || (applyNow != null && !applyNow(key))) {
            hold[key] = local[key];
          } else if (v == null) {
            removed.add(key);
          } else {
            changed[key] = v;
          }
        }

        var version = remote.version;
        var pushed = false;
        if (client != null &&
            (remote.version == 0 ||
                !syncValuesEqual(merged.toJson(), remoteSnap.toJson()))) {

          final names = [
            for (final k in {...merged.values.keys, ...remoteSnap.values.keys})
              if (!syncValuesEqual(merged.values[k], remoteSnap.values[k])) k
          ];
          debugPrint('Sync: upload for ${names.length} changed '
              '${names.isEmpty ? '(timestamps only)' : names.take(8).map(syncKeyLabel).join(', ')}');
          try {
            version = await client.put(merged, remote.version);
            pushed = true;
          } on SyncConflict {
            if (attempt >= 2) rethrow;
            continue;
          }
        }

        if (!offline) {
          final now = await data.exportForSync();
          if ([...changed.keys, ...removed]
              .any((k) => !syncValuesEqual(now[k], local[k]))) {
            return SyncResult(pulled: 0, pushed: pushed, busy: true);
          }
        }
        if (changed.isNotEmpty || removed.isNotEmpty) {

          final written = [...changed.keys, ...removed];
          debugPrint('Sync: in ${written.take(12).map(syncKeyLabel).join(', ')}'
              '${written.length > 12 ? ' +${written.length - 12} more' : ''}');
          for (final key in written) {
            if (!key.startsWith(AppConstants.keyFavorites)) continue;
            debugPrint('Sync: ${syncKeyLabel(key)} '
                '${syncListChange(local[key], changed[key])}');
          }
          await data.applySyncChanges(changed, removed);
        }
        state = offline

            ? state.copyWith(deferred: const {})
            : state.copyWith(
                version: version,
                base: merged,
                pending: const {},
                deferred: {
                  for (final e in deferred.entries)
                    if (!changed.containsKey(e.key) && !removed.contains(e.key))
                      e.key: e.value,
                  ...hold,
                },
                lastSync: _now());
        await store.save(state);
        return SyncResult(
            pulled: changed.length + removed.length,
            pushed: pushed,
            applied: {...changed.keys, ...removed},
            deferred: state.deferred.length,
            bytes: pushed ? client!.lastPutBytes : 0);
      }
    } finally {
      if (httpClient == null) client?.close();
    }
  }
}
