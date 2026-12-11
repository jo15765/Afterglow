// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'playlist_dns.dart';
import 'storage_service.dart';

class WgQuickError implements Exception {
  const WgQuickError(this.message);
  final String message;
  @override
  String toString() => message;
}

class WgPeer {
  const WgPeer({
    required this.publicKey,
    this.presharedKey = '',
    required this.endpoint,
    required this.allowedIps,
    this.keepalive = 0,
  });

  final String publicKey;
  final String presharedKey;

  final String endpoint;
  final List<String> allowedIps;
  final int keepalive;

  static (String, int)? splitEndpoint(String endpoint) {
    final text = endpoint.trim();
    String host;
    String port;
    if (text.startsWith('[')) {
      final close = text.indexOf(']:');
      if (close < 0) return null;
      host = text.substring(1, close);
      port = text.substring(close + 2);
    } else {
      final colon = text.lastIndexOf(':');
      if (colon <= 0 || text.indexOf(':') != colon) return null;
      host = text.substring(0, colon);
      port = text.substring(colon + 1);
    }
    final p = int.tryParse(port);
    if (host.isEmpty || p == null || p <= 0 || p > 65535) return null;
    return (host, p);
  }

  String get server => splitEndpoint(endpoint)?.$1 ?? endpoint;
}

class WgQuickConfig {
  const WgQuickConfig({
    required this.privateKey,
    required this.addresses,
    required this.dns,
    required this.mtu,
    required this.peers,
  });

  final String privateKey;
  final List<String> addresses;

  final List<String> dns;
  final int mtu;
  final List<WgPeer> peers;

  static bool _isKey(String value) {
    try {
      return base64.decode(value.trim()).length == 32;
    } on FormatException {
      return false;
    }
  }

  static List<String> _list(String value) => [
        for (final part in value.split(','))
          if (part.trim().isNotEmpty) part.trim()
      ];

  static WgQuickConfig parse(String text) {
    var section = '';
    String? privateKey;
    final addresses = <String>[];
    final dns = <String>[];
    var mtu = 0;
    final peers = <Map<String, String>>[];
    for (var raw in text.replaceAll('﻿', '').split(RegExp(r'\r?\n'))) {
      final hash = raw.indexOf('#');
      if (hash >= 0) raw = raw.substring(0, hash);
      final line = raw.trim();
      if (line.isEmpty || line.startsWith(';')) continue;
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.substring(1, line.length - 1).trim().toLowerCase();
        if (section == 'peer') peers.add({});
        continue;
      }
      final eq = line.indexOf('=');
      if (eq <= 0) continue;

      final key = line.substring(0, eq).trim().toLowerCase();
      final value = line.substring(eq + 1).trim();
      if (section == 'interface') {
        switch (key) {
          case 'privatekey':
            privateKey = value;
          case 'address':
            addresses.addAll(_list(value));
          case 'dns':
            dns.addAll(
                _list(value).where((d) => InternetAddress.tryParse(d) != null));
          case 'mtu':
            mtu = int.tryParse(value) ?? 0;
        }
      } else if (section == 'peer' && peers.isNotEmpty) {
        final peer = peers.last;
        if (key == 'allowedips' && peer['allowedips'] != null) {
          peer['allowedips'] = '${peer['allowedips']},$value';
        } else {
          peer[key] = value;
        }
      }
    }
    if (privateKey == null) {
      throw const WgQuickError(
          'This is not a WireGuard file: it has no [Interface] with a PrivateKey.');
    }
    if (!_isKey(privateKey)) {
      throw const WgQuickError('A key in the WireGuard file is not valid.');
    }
    if (addresses.isEmpty) {
      throw const WgQuickError('The WireGuard file has no Address.');
    }
    final out = <WgPeer>[];
    for (final p in peers) {
      final pub = p['publickey'] ?? '';
      final psk = p['presharedkey'] ?? '';
      if (!_isKey(pub) || (psk.isNotEmpty && !_isKey(psk))) {
        throw const WgQuickError('A key in the WireGuard file is not valid.');
      }
      final endpoint = p['endpoint'] ?? '';
      if (endpoint.isEmpty) continue;
      if (WgPeer.splitEndpoint(endpoint) == null) {
        throw const WgQuickError(
            "The WireGuard file's Endpoint should look like server:51820.");
      }
      final allowed = _list(p['allowedips'] ?? '');
      if (allowed.isEmpty) {
        throw const WgQuickError('The WireGuard file has no AllowedIPs.');
      }
      final keepalive = p['persistentkeepalive'] ?? '';
      out.add(WgPeer(
        publicKey: pub,
        presharedKey: psk,
        endpoint: endpoint,
        allowedIps: allowed,
        keepalive: int.tryParse(keepalive) ?? 0,
      ));
    }
    if (out.isEmpty) {
      throw const WgQuickError(
          'The WireGuard file has no [Peer] with an Endpoint.');
    }
    return WgQuickConfig(
      privateKey: privateKey,
      addresses: addresses,
      dns: dns,
      mtu: mtu,
      peers: out,
    );
  }

  Map<String, Object?> engineJson(Map<String, String> endpoints) => {
        'private_key': privateKey,
        'addresses': addresses,
        'dns': dns,
        'mtu': mtu,
        'peers': [
          for (final p in peers)
            {
              'public_key': p.publicKey,
              'preshared_key': p.presharedKey,
              'endpoint': endpoints[p.endpoint] ?? p.endpoint,
              'allowed_ips': p.allowedIps,
              'keepalive': p.keepalive,
            }
        ],
      };
}

class WireGuardTunnel {
  const WireGuardTunnel(
      {required this.id, required this.name, required this.text});

  final String id;
  final String name;

  final String text;

  WgQuickConfig get config => WgQuickConfig.parse(text);

  String get server {
    try {
      return config.peers.first.server;
    } on WgQuickError {
      return '';
    }
  }

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'text': text};

  static WireGuardTunnel? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final text = json['text'];
    if (id is! String || text is! String) return null;
    return WireGuardTunnel(
        id: id, name: name is String ? name : id, text: text);
  }

  WireGuardTunnel renamed(String name) =>
      WireGuardTunnel(id: id, name: name, text: text);
}

class WireGuardHealth {
  const WireGuardHealth._(this.up, this.reason, this.handshakeAge);
  const WireGuardHealth.up(Duration? age) : this._(true, null, age);
  const WireGuardHealth.down(String reason) : this._(false, reason, null);

  final bool up;

  final String? reason;

  final Duration? handshakeAge;
}

class _Engine {
  _Engine(this.control, this.token);
  final int control;
  final String token;
  final Map<String, int> relays = {};
  DateTime? goodUntil;
}

class _EngineGone implements Exception {}

class PlaylistWireGuard extends ChangeNotifier {
  PlaylistWireGuard._();
  static final instance = PlaylistWireGuard._();

  static const header = 'X-VesperTV-Tunnel';

  static const _channel = MethodChannel('vespertv/wireguard');

  static bool get supported =>
      debugSupported ?? (!kIsWeb && Platform.isAndroid);

  @visibleForTesting
  static bool? debugSupported;

  StorageService? _storage;
  List<WireGuardTunnel> _tunnels = const [];
  Map<String, String> _assigned = const {};
  final Map<String, _Engine> _engines = {};
  final Map<String, Future<_Engine>> _starting = {};

  final Set<String> _directOk = {};

  final Set<String> _pending = {};

  bool? _available;

  @visibleForTesting
  Future<(int, String)> Function(String id, String config)? debugStart;

  @visibleForTesting
  Future<String?> Function(String host)? debugLookup;

  @visibleForTesting
  static Duration goodFor = const Duration(minutes: 1);

  void attach(StorageService storage) {
    _storage = storage;
    _tunnels = [
      for (final t in storage.getWireGuardTunnels())
        if (WireGuardTunnel.fromJson(t) case final tunnel?) tunnel
    ];
    _assigned = storage.getWireGuardPlaylists();

    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(_fromEngine);
    }
  }

  Future<Object?> _fromEngine(MethodCall call) async {
    final args = call.arguments is Map ? call.arguments as Map : const {};
    final id = args['id']?.toString() ?? '';
    switch (call.method) {
      case 'log':
        debugPrint('WireGuard ${_label(id)}: ${args['line']}');
      case 'ended':
        _engines.remove(id);
        debugPrint('WireGuard ${_label(id)}: engine ended');
    }
    return null;
  }

  String _label(String id) {
    final i = _tunnels.indexWhere((t) => t.id == id);
    return i < 0 ? 'tunnel' : 'tunnel ${i + 1}';
  }

  Future<bool> available() async {
    if (!supported) return false;
    if (debugStart != null) return true;
    return _available ??= await _channel
            .invokeMethod<bool>('available')
            .catchError((_) => false) ??
        false;
  }

  List<WireGuardTunnel> get tunnels => _tunnels;

  WireGuardTunnel? tunnelById(String id) {
    for (final t in _tunnels) {
      if (t.id == id) return t;
    }
    return null;
  }

  WireGuardTunnel? tunnelFor(String playlistId) {
    final id = _assigned[playlistId];
    return id == null ? null : tunnelById(id);
  }

  List<String> playlistsOf(String tunnelId) => [
        for (final e in _assigned.entries)
          if (e.value == tunnelId) e.key
      ];

  Future<void> _save() async {
    await _storage?.setWireGuardTunnels([for (final t in _tunnels) t.toJson()]);
    await _storage?.setWireGuardPlaylists(_assigned);
  }

  Future<WireGuardTunnel> add(String text, {String name = ''}) async {
    final config = WgQuickConfig.parse(text);
    final id = _newId();
    final label = name.trim().isNotEmpty
        ? name.trim()
        : config.peers.first.server.isNotEmpty
            ? config.peers.first.server
            : 'WireGuard ${_tunnels.length + 1}';
    final tunnel = WireGuardTunnel(id: id, name: label, text: text.trim());
    _tunnels = [..._tunnels, tunnel];
    await _save();
    debugPrint('WireGuard: tunnel ${_tunnels.length} imported '
        '(${config.peers.length} peer(s), DNS ${config.dns.isNotEmpty})');
    notifyListeners();
    return tunnel;
  }

  static String _newId() {
    final r = Random.secure();
    return List.generate(
        8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> rename(String id, String name) async {
    if (name.trim().isEmpty) return;
    _tunnels = [
      for (final t in _tunnels) t.id == id ? t.renamed(name.trim()) : t
    ];
    await _save();
    notifyListeners();
  }

  Future<void> remove(String id) async {
    _tunnels = [
      for (final t in _tunnels)
        if (t.id != id) t
    ];
    _assigned = {
      for (final e in _assigned.entries)
        if (e.value != id) e.key: e.value
    };
    await _stop(id);
    await _save();
    notifyListeners();
  }

  Future<void> assign(String playlistId, String? tunnelId) async {
    final next = {..._assigned};
    if (tunnelId == null) {
      next.remove(playlistId);
      _pending.remove(playlistId);
    } else {
      next[playlistId] = tunnelId;
      _pending.add(playlistId);
    }
    _assigned = next;
    await _save();
    debugPrint(tunnelId == null
        ? 'WireGuard: a playlist goes without a tunnel'
        : 'WireGuard: a playlist goes through ${_label(tunnelId)}');
    notifyListeners();
  }

  Future<void> keepPlaylists(Iterable<String> playlistIds) async {
    final keep = playlistIds.toSet();

    if (keep.isEmpty) return;
    _pending.removeAll(keep);
    bool stays(String id) => keep.contains(id) || _pending.contains(id);
    if (_assigned.keys.every(stays)) return;
    _assigned = {
      for (final e in _assigned.entries)
        if (stays(e.key)) e.key: e.value
    };
    await _save();
  }

  Future<_Engine> _ensure(WireGuardTunnel tunnel) {
    final running = _engines[tunnel.id];
    if (running != null) return Future.value(running);

    return _starting[tunnel.id] ??= _start(tunnel).whenComplete(() {
      _starting.remove(tunnel.id);
    });
  }

  Future<_Engine> _start(WireGuardTunnel tunnel) async {
    final config = tunnel.config;
    final endpoints = <String, String>{};
    for (final p in config.peers) {
      endpoints[p.endpoint] = await _endpointAddress(p.endpoint);
    }
    final json = jsonEncode(config.engineJson(endpoints));
    final (int control, String token) started;
    if (debugStart != null) {
      started = await debugStart!(tunnel.id, json);
    } else {
      try {
        final answer = await _channel.invokeMapMethod<String, Object?>(
            'start', {'id': tunnel.id, 'config': json});
        started = (answer!['control'] as int, answer['token'] as String);
      } on PlatformException catch (e) {
        debugPrint('WireGuard ${_label(tunnel.id)}: engine did not start '
            '(${e.message})');
        throw WgQuickError(e.message == 'not_in_build'
            ? "WireGuard isn't in this build of Afterglow TV."
            : "The WireGuard tunnel didn't start: {reason}"
                .replaceAll('{reason}', e.message ?? ''));
      } on MissingPluginException {
        throw const WgQuickError("WireGuard isn't in this build of Afterglow TV.");
      }
    }
    final engine = _Engine(started.$1, started.$2);
    _engines[tunnel.id] = engine;
    debugPrint('WireGuard ${_label(tunnel.id)}: engine started');
    return engine;
  }

  Future<String> _endpointAddress(String endpoint) async {
    final split = WgPeer.splitEndpoint(endpoint);
    if (split == null) return endpoint;
    final (host, port) = split;
    String? address;
    if (InternetAddress.tryParse(host) != null) {
      address = host;
    } else if (debugLookup != null) {
      address = await debugLookup!(host);
    } else {
      try {
        final found = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 8));
        address = (found
                    .where((a) => a.type == InternetAddressType.IPv4)
                    .firstOrNull ??
                found.firstOrNull)
            ?.address;
      } catch (_) {

      }
      if (address == null) {
        final found = await PlaylistDns.instance
            .resolve(host, PlaylistDnsChoice.cloudflare);
        address = found.firstOrNull?.address;
      }
    }
    if (address == null) {
      throw const WgQuickError("Couldn't find the WireGuard server's address.");
    }
    return address.contains(':') ? '[$address]:$port' : '$address:$port';
  }

  Future<Map<String, Object?>> _control(_Engine engine, String path,
      [Map<String, String> query = const {}]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: engine.control,
          path: path,
          queryParameters: query.isEmpty ? null : query);
      final HttpClientResponse response;
      try {
        final request = await client.getUrl(uri);
        request.headers.set('X-VesperTV-Token', engine.token);
        response = await request.close().timeout(const Duration(seconds: 15));
      } on SocketException {
        throw _EngineGone();
      }
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      return json is Map ? json.cast<String, Object?>() : const {};
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _stop(String id) async {
    _engines.remove(id);
    if (!supported || debugStart != null) return;
    try {
      await _channel.invokeMethod<void>('stop', {'id': id});
    } catch (_) {}
  }

  Future<int> relayPort(WireGuardTunnel tunnel, String host, int port) async {
    for (var attempt = 0;; attempt++) {
      final engine = await _ensure(tunnel);
      final key = '$host:$port';
      final known = engine.relays[key];
      if (known != null) return known;
      try {
        var answer =
            await _control(engine, '/forward', {'host': host, 'port': '$port'});
        if (answer['error'] == 'no_dns') {

          final found = await InternetAddress.lookup(host);
          final address = found
                  .where((a) => a.type == InternetAddressType.IPv4)
                  .firstOrNull ??
              found.first;
          answer = await _control(
              engine, '/forward', {'host': address.address, 'port': '$port'});
        }
        final relay = answer['port'];
        if (relay is int && relay > 0) {
          engine.relays[key] = relay;
          return relay;
        }
        throw SocketException('WireGuard: ${answer['error'] ?? 'no relay'}');
      } on _EngineGone {
        _engines.remove(tunnel.id);
        if (attempt > 0) {
          throw const SocketException('WireGuard: the engine stopped');
        }
        debugPrint(
            'WireGuard ${_label(tunnel.id)}: engine gone, starting it again');
      }
    }
  }

  Future<WireGuardHealth> health(WireGuardTunnel tunnel,
      {String? host,
      int? port,
      Duration wait = const Duration(seconds: 8)}) async {
    final _Engine engine;
    try {
      engine = await _ensure(tunnel);
    } on WgQuickError catch (e) {
      return WireGuardHealth.down(e.message);
    } catch (e) {
      return WireGuardHealth.down("The WireGuard tunnel didn't start: {reason}"
          .replaceAll('{reason}', '$e'));
    }
    final good = engine.goodUntil;
    if (good != null && DateTime.now().isBefore(good)) {
      return const WireGuardHealth.up(null);
    }

    engine.goodUntil = null;
    final deadline = DateTime.now().add(wait);
    Duration? age;
    try {
      while (true) {
        final status = await _control(engine, '/status');
        final at = status['handshake'];
        if (at is int && at > 0) {
          age = DateTime.now()
              .difference(DateTime.fromMillisecondsSinceEpoch(at * 1000));
          if (age < const Duration(minutes: 3)) break;
        }
        if (DateTime.now().isAfter(deadline)) {
          debugPrint(
              'WireGuard ${_label(tunnel.id)}: no answer from the server');

          if (_engines[tunnel.id] == engine) await _stop(tunnel.id);
          return const WireGuardHealth.down(
              "The WireGuard server didn't answer: check the file and this device's internet.");
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      if (host != null && port != null) {
        final check =
            await _control(engine, '/check', {'host': host, 'port': '$port'});
        if (check['ok'] != true) {
          debugPrint('WireGuard ${_label(tunnel.id)}: playlist server not '
              'reached through the tunnel (${check['error']})');
          return const WireGuardHealth.down(
              "The tunnel is up, but this playlist's server didn't answer through it.");
        }
      }
    } on _EngineGone {
      _engines.remove(tunnel.id);
      return const WireGuardHealth.down("The WireGuard tunnel stopped.");
    }
    engine.goodUntil = DateTime.now().add(goodFor);
    return WireGuardHealth.up(age);
  }

  Future<bool> prepareToPlay(String playlistId, Uri? stream,
      {required Future<bool> Function(WireGuardTunnel tunnel, String reason)
          ask,
      bool Function()? wanted}) async {
    final tunnel = tunnelFor(playlistId);
    if (tunnel == null || !supported) return true;
    final port = stream == null
        ? null
        : stream.hasPort
            ? stream.port
            : (stream.isScheme('https') ? 443 : 80);
    if (_directOk.contains(tunnel.id)) {
      _recheckBehind(tunnel, stream?.host, port);
      return true;
    }
    final found = await _check(tunnel, stream?.host, port);
    if (found.up) {
      _directOk.remove(tunnel.id);
      return true;
    }

    if (_directOk.contains(tunnel.id)) return true;
    if (wanted != null && !wanted()) return false;
    return _asking[tunnel.id] ??= () async {
      final yes = await ask(tunnel, found.reason ?? '');
      if (yes) {
        _directOk.add(tunnel.id);
        _recheckedAt[tunnel.id] = DateTime.now();
        debugPrint(
            'WireGuard ${_label(tunnel.id)}: playing without it (viewer)');
      }
      return yes;
    }()
        .whenComplete(() {
      _asking.remove(tunnel.id);
    });
  }

  Future<WireGuardHealth> _check(
          WireGuardTunnel tunnel, String? host, int? port) =>

      _checking[tunnel.id] ??=
          health(tunnel, host: host, port: port, wait: firstAnswerWait)
              .whenComplete(() {
        _checking.remove(tunnel.id);
      });

  void _recheckBehind(WireGuardTunnel tunnel, String? host, int? port) {
    final last = _recheckedAt[tunnel.id];
    final now = DateTime.now();
    if (_checking.containsKey(tunnel.id) ||
        (last != null && now.difference(last) < recheckEvery)) {
      return;
    }
    _recheckedAt[tunnel.id] = now;
    _check(tunnel, host, port).then((found) {
      if (found.up && _directOk.remove(tunnel.id)) {
        debugPrint('WireGuard ${_label(tunnel.id)}: answers again, '
            'the next play goes through it');
      }
    }, onError: (Object _) {}).ignore();
  }

  final Map<String, Future<WireGuardHealth>> _checking = {};
  final Map<String, Future<bool>> _asking = {};

  final Map<String, DateTime> _recheckedAt = {};

  @visibleForTesting
  static Duration firstAnswerWait = const Duration(seconds: 8);

  @visibleForTesting
  static Duration recheckEvery = const Duration(seconds: 30);

  String? streamHeaderFor(String playlistId) {
    final tunnel = tunnelFor(playlistId);
    if (tunnel == null || !supported) return null;
    final engine = _engines[tunnel.id];

    final healthy = engine?.goodUntil != null;
    if (_directOk.contains(tunnel.id) && !healthy) return null;
    if (engine == null) return '0 down';
    return '${engine.control} ${engine.token}';
  }

  Future<Duration?> lastAnswer(WireGuardTunnel tunnel) async {
    final engine = _engines[tunnel.id];
    if (engine == null) return null;
    try {
      final at = (await _control(engine, '/status'))['handshake'];
      if (at is! int || at <= 0) return null;
      return DateTime.now()
          .difference(DateTime.fromMillisecondsSinceEpoch(at * 1000));
    } on _EngineGone {
      _engines.remove(tunnel.id);
      return null;
    }
  }

  bool isRunning(String tunnelId) => _engines.containsKey(tunnelId);

  Future<(int, String)> engineFor(WireGuardTunnel tunnel) async {
    final engine = await _ensure(tunnel);
    return (engine.control, engine.token);
  }

  void adopt(String playlistId, Map<String, Object?> tunnel) {
    final t = WireGuardTunnel(
      id: tunnel['id'] as String,
      name: tunnel['name'] as String? ?? '',
      text: tunnel['text'] as String,
    );
    _tunnels = [t];
    _assigned = {playlistId: t.id};
    _engines[t.id] =
        _Engine(tunnel['control'] as int, tunnel['token'] as String);
  }

  @visibleForTesting
  void debugReset() {
    _tunnels = const [];
    _assigned = const {};
    _engines.clear();
    _starting.clear();
    _directOk.clear();
    _pending.clear();
    _checking.clear();
    _asking.clear();
    _recheckedAt.clear();
    _available = null;
    goodFor = const Duration(minutes: 1);
    firstAnswerWait = const Duration(seconds: 8);
    recheckEvery = const Duration(seconds: 30);
    debugStart = null;
    debugLookup = null;
  }
}

String wireGuardReason(String reason) {
  const marker = "The WireGuard tunnel didn't start: ";
  if (reason.startsWith(marker)) {
    return tr("The WireGuard tunnel didn't start: {reason}",
        {'reason': reason.substring(marker.length)});
  }
  return tr(reason);
}
