// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'play_on_tv_protocol.dart';

typedef PlayOnTvHandler = Future<PlayOnTvAnswer>
    Function(PlayOnTvMessage message, {required String via});

typedef PlayOnTvAsk = Future<bool?> Function(String phoneName);

abstract interface class PlayOnTvTrust {
  List<PlayOnTvAllowed> load();
  Future<void> save(List<PlayOnTvAllowed> allowed);
}

class PlayOnTvReceiver {
  PlayOnTvReceiver({
    required this.identity,
    required this.name,
    this.kind = 'tv',
    this.features = _noFeatures,
    required this.trust,
    required this.syncAccess,
    required this.handler,
    required this.askAllow,
    this.ready = _always,
    this.onNotReady,
    this.askTimeout = const Duration(seconds: 75),
    required this.appHeaders,
    this.discoveryPort = kPlayOnTvDiscoveryPort,
    this.httpPort = kPlayOnTvHttpPort,
    InternetAddress? bindAddress,
    http.Client? client,
    this.log = _print,
  })  : _bind = bindAddress ?? InternetAddress.anyIPv4,
        _client = client ?? http.Client();

  final Future<PlayOnTvIdentity> Function() identity;

  final String Function() name;
  final String kind;

  final List<String>? Function() features;
  final PlayOnTvTrust trust;
  final Future<PlayOnTvSyncAccess?> Function() syncAccess;
  final PlayOnTvHandler handler;
  final PlayOnTvAsk askAllow;

  final bool Function() ready;

  final void Function(String phoneName)? onNotReady;

  final Duration askTimeout;
  final Map<String, String> appHeaders;
  final int discoveryPort, httpPort;
  final InternetAddress _bind;
  final http.Client _client;
  final void Function(String line) log;

  static void _print(String line) => debugPrint(line);
  static List<String>? _noFeatures() => const [];
  static bool _always() => true;

  RawDatagramSocket? _udp;
  HttpServer? _http;
  bool _running = false;
  int _generation = 0;

  String? _relayIdle;

  int _loopGen = -1;
  bool _loopActive = false;

  int? get port => _http?.port;

  bool get running => _running;

  final _seen = <String>[];

  final _challenges = <String, DateTime>{};

  final _hits = <String, int>{};
  int _hitsMinute = 0;

  final _blocked = <String, DateTime>{};
  bool _asking = false;
  final _askTimes = <DateTime>[];
  DateTime? _toldNotReady;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    final gen = ++_generation;
    HttpServer? server;
    RawDatagramSocket? udp;
    try {
      server = await _bindHttp();
    } catch (e) {
      log('PlayOnTv: Wi-Fi listener failed (${e.runtimeType})');
    }
    try {
      udp = await RawDatagramSocket.bind(_bind, discoveryPort);
    } catch (e) {

      log('PlayOnTv: discovery port $discoveryPort unavailable '
          '(${e.runtimeType})');
    }

    if (gen != _generation) {
      udp?.close();
      await server?.close(force: true);
      return;
    }
    _http = server;
    _udp = udp;
    server?.listen((req) => unawaited(_serve(req)), onError: (_) {});
    if (udp != null) _listenUdp(udp);
    log('PlayOnTv: listening (Wi-Fi port ${_http?.port ?? 'none'}, '
        'discovery ${_udp == null ? 'off' : 'on'})');
    unawaited(_relayLoop(gen));
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _generation++;
    _udp?.close();
    _udp = null;
    final server = _http;
    _http = null;
    await server?.close(force: true);
    log('PlayOnTv: stopped listening');
  }

  void syncChanged() {
    if (!_running || _loopActive) return;
    unawaited(_relayLoop(_generation));
  }

  void _listenUdp(RawDatagramSocket socket) {
    var answered = 0, second = 0;
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null || !isLocalAddress(d.address)) return;
      if (!PlayOnTvBeacon.isProbe(d.data)) return;

      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (now != second) {
        second = now;
        answered = 0;
      }
      if (++answered > 20) return;
      unawaited(_beacon().then((b) {
        try {
          socket.send(b.encode(), d.address, d.port);
        } catch (_) {}
      }));

    }, onError: (Object _) {});
  }

  Future<PlayOnTvBeacon> _beacon() async {
    final me = await identity();
    final access = await _access();
    return PlayOnTvBeacon(
        id: me.id,
        name: name(),
        kind: kind,
        port: _http?.port ?? 0,
        syncTag: access?.keys.tagFor(me.id) ?? '',
        features: features());
  }

  Future<PlayOnTvSyncAccess?> _access() async {
    try {
      return await syncAccess();
    } catch (_) {
      return null;
    }
  }

  Future<HttpServer> _bindHttp() async {
    HttpServer server;
    try {
      server = await HttpServer.bind(_bind, httpPort);
    } on SocketException {
      server = await HttpServer.bind(_bind, 0);
    }
    server.idleTimeout = const Duration(seconds: 10);
    return server;
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Cache-Control', 'no-store');
    try {
      final from = req.connectionInfo?.remoteAddress;
      if (from == null || !isLocalAddress(from)) {
        return await _reply(res, 403, null);
      }
      if (!_count(from.address)) return await _reply(res, 429, null);
      if (req.method == 'GET' && req.uri.path == '/vtv-play/hello') {
        return await _reply(res, 200, await _hello());
      }
      if (req.method == 'POST' && req.uri.path == '/vtv-play/send') {
        final body = await _readBody(req, 32 * 1024);
        if (body == null) return await _reply(res, 413, null);
        final answer = await _lanMessage(body, from.address);
        return await _reply(res, 200, answer.toJson());
      }
      await _reply(res, 404, null);
    } catch (e) {
      log('PlayOnTv: Wi-Fi request failed (${e.runtimeType})');
      try {
        await _reply(res, 500, null);
      } catch (_) {}
    }
  }

  Future<void> _reply(
      HttpResponse res, int status, Map<String, Object?>? json) async {
    res.statusCode = status;
    if (json != null) {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(json));
    }
    await res.close();
  }

  bool _count(String address) {
    final minute = DateTime.now().millisecondsSinceEpoch ~/ 60000;
    if (minute != _hitsMinute) {
      _hitsMinute = minute;
      _hits.clear();
    }
    final n = (_hits[address] ?? 0) + 1;
    _hits[address] = n;
    return n <= 60;
  }

  static Future<String?> _readBody(HttpRequest req, int limit) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > limit) return null;
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>> _hello() async {
    final me = await identity();
    final access = await _access();
    final now = DateTime.now();
    _challenges.removeWhere((_, t) => now.difference(t).inSeconds > 60);
    if (_challenges.length >= 64) {
      _challenges.remove(_challenges.keys.first);
    }
    final challenge = randomPlayOnTvId();
    _challenges[challenge] = now;
    return {
      'v': kPlayOnTvVersion,
      'id': me.id,
      'n': name(),
      'k': kind,
      'pub': me.publicKeyText,
      if (access != null) 'st': access.keys.tagFor(me.id),
      'c': challenge,
      if (features() case final list?) 'f': list,
    };
  }

  Future<PlayOnTvAnswer> _lanMessage(String body, String address) async {
    final Map<String, Object?> req;
    try {
      req = (jsonDecode(body) as Map).cast<String, Object?>();
    } catch (_) {
      return const PlayOnTvAnswer(PlayOnTvResult.failed);
    }
    final challenge = req['c'];
    final issued = challenge is String ? _challenges.remove(challenge) : null;
    if (issued == null ||
        DateTime.now().difference(issued) > const Duration(seconds: 60)) {
      log('PlayOnTv: Wi-Fi message with an unknown or old challenge');
      return const PlayOnTvAnswer(PlayOnTvResult.refused);
    }
    final me = await identity();
    final mode = req['m'];
    if (mode == 'sync') {
      final access = await _access();
      final opened = access == null
          ? null
          : await openPlayOnTvJson(access.keys.key, req['b'],
              PlayOnTvAad.lan('sync', me.id, challenge as String));
      final message = PlayOnTvMessage.fromJson(opened);
      if (message == null) {
        log('PlayOnTv: Wi-Fi message not from this TV\'s sync');
        return const PlayOnTvAnswer(PlayOnTvResult.refused);
      }
      return _handle(message, via: 'wifi', trust: 'sync');
    }
    if (mode != 'pair') return const PlayOnTvAnswer(PlayOnTvResult.failed);
    final phoneKey = decodePlayOnTvB64(req['pk']);
    if (phoneKey == null || phoneKey.length != 32) {
      return const PlayOnTvAnswer(PlayOnTvResult.failed);
    }
    final key = await me.pairKey(phoneKey);
    final message = PlayOnTvMessage.fromJson(await openPlayOnTvJson(
        key, req['b'], PlayOnTvAad.lan('pair', me.id, challenge as String)));
    if (message == null) return const PlayOnTvAnswer(PlayOnTvResult.refused);
    final keyText = req['pk'] as String;
    final allowed = trust.load();
    if (!allowed.any((a) => a.key == keyText)) {
      if (!ready()) return _notReady(message.fromName);
      final verdict = await _askFor(keyText, message.fromName);
      if (verdict != null) return verdict;
    }
    return _handle(message, via: 'wifi', trust: 'allowed');
  }

  Future<PlayOnTvAnswer?> _askFor(String key, String phoneName) async {
    final now = DateTime.now();
    final until = _blocked[key];
    if (until != null && now.isBefore(until)) {
      return const PlayOnTvAnswer(PlayOnTvResult.refused);
    }
    _askTimes.removeWhere((t) => now.difference(t).inMinutes >= 10);
    if (_asking) return const PlayOnTvAnswer(PlayOnTvResult.busy);

    if (_askTimes.length >= 5) {
      return const PlayOnTvAnswer(PlayOnTvResult.busy);
    }
    _askTimes.add(now);
    _asking = true;
    bool? ok;
    try {
      log('PlayOnTv: asking the viewer about a new phone');

      Future<bool?> question() async =>
          await askAllow(phoneName.isEmpty ? 'Phone' : phoneName);
      ok = await question().timeout(askTimeout, onTimeout: () => null);
    } catch (_) {
      ok = null;
    } finally {
      _asking = false;
    }

    if (ok == null) {
      log('PlayOnTv: the question got no answer');
      if (ready()) return const PlayOnTvAnswer(PlayOnTvResult.refused);
      _askTimes.remove(now);
      return _notReady(phoneName);
    }
    if (!ok) {
      _blocked[key] = DateTime.now().add(const Duration(minutes: 10));
      log('PlayOnTv: the viewer did not allow the phone');
      return const PlayOnTvAnswer(PlayOnTvResult.refused);
    }
    final list = trust.load()..removeWhere((a) => a.key == key);
    list.add(PlayOnTvAllowed(key: key, name: phoneName, since: DateTime.now()));

    while (list.length > 20) {
      list.removeAt(0);
    }
    await trust.save(list);
    log('PlayOnTv: phone allowed (${list.length} allowed)');
    return null;
  }

  PlayOnTvAnswer _notReady(String phoneName) {
    log('PlayOnTv: not ready (no profile chosen yet)');
    final now = DateTime.now();
    final last = _toldNotReady;
    if (last == null || now.difference(last).inSeconds >= 10) {
      _toldNotReady = now;
      onNotReady?.call(phoneName);
    }
    return const PlayOnTvAnswer(PlayOnTvResult.notready);
  }

  Future<PlayOnTvAnswer> _handle(PlayOnTvMessage message,
      {required String via, required String trust}) async {
    if (_seen.contains(message.id)) {
      return const PlayOnTvAnswer(PlayOnTvResult.refused);
    }
    _seen.add(message.id);
    if (_seen.length > 200) _seen.removeAt(0);
    if (!ready()) return _notReady(message.fromName);
    log('PlayOnTv: ${message.item.kind.name} from a ${message.fromKind} '
        'via $via ($trust)');
    try {
      final answer = await handler(message, via: via);
      log('PlayOnTv: answered ${answer.result.name}');
      return answer;
    } catch (e) {
      log('PlayOnTv: play failed (${e.runtimeType})');
      return const PlayOnTvAnswer(PlayOnTvResult.failed);
    }
  }

  Future<void> _relayLoop(int gen) async {
    if (_loopActive && _loopGen == gen) return;
    _loopGen = gen;
    _loopActive = true;
    var failures = 0;
    try {
      while (_running && gen == _generation && _loopGen == gen) {
        final access = await _access();
        final root = access?.relayRoot;
        if (access == null || root == null) {
          _idle(access == null
              ? 'not syncing'
              : 'the sync is not on Afterglow TV\'s server');
          return;
        }
        Duration? wait;
        try {
          final res = await _client
              .get(Uri.parse('$root/${access.syncId}/play'),
                  headers: access.headers(appHeaders))
              .timeout(const Duration(seconds: 75));

          if (!_running) return;
          if (res.statusCode == 200 || res.statusCode == 204) {
            if (_relayIdle != null || failures > 0) {
              log('PlayOnTv: listening through the sync');
            }
            _relayIdle = null;
          }
          if (res.statusCode == 200) {
            failures = 0;
            final item = jsonDecode(utf8.decode(res.bodyBytes));
            if (item is Map && item['id'] is String) {
              unawaited(_relayMessage(access, root, item));
            }
            if (gen != _generation) return;
          } else if (res.statusCode == 204) {
            failures = 0;
          } else if (res.statusCode == 403 ||
              res.statusCode == 404 ||
              res.statusCode == 410) {

            _idle('the relay refused the poll (${res.statusCode})');
            return;
          } else if (res.statusCode == 503) {
            wait = const Duration(seconds: 60);
          } else {
            failures++;
          }
        } catch (_) {
          failures++;
        }
        if (wait == null && failures > 0) {
          wait = Duration(seconds: min(60, 2 << min(failures, 5)));
        }
        if (wait != null) await Future<void>.delayed(wait);
      }
    } finally {
      if (_loopGen == gen) _loopActive = false;
    }
  }

  void _idle(String why) {
    if (_relayIdle == why) return;
    _relayIdle = why;
    log('PlayOnTv: no relay path ($why)');
  }

  Future<void> _relayMessage(
      PlayOnTvSyncAccess access, String root, Map item) async {
    final id = item['id'] as String;
    final message = PlayOnTvMessage.fromJson(await openPlayOnTvJson(
        access.keys.key, item['b'], PlayOnTvAad.relay(access.slot)));
    final answer = message == null
        ? const PlayOnTvAnswer(PlayOnTvResult.refused)
        : await _handle(message, via: 'sync', trust: 'sync');
    try {
      final sealed = await sealPlayOnTvJson(access.keys.key, answer.toJson(),
          PlayOnTvAad.answer(message?.id ?? id));
      await _client
          .post(Uri.parse('$root/${access.syncId}/play/reply'),
              headers: {
                ...access.headers(appHeaders),
                'content-type': 'application/json'
              },
              body: jsonEncode({'id': id, 'b': sealed}))
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      log('PlayOnTv: answer through the relay failed (${e.runtimeType})');
    }
  }
}

bool isLocalAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4 && b.length == 4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }
  if (a.type == InternetAddressType.IPv6 && b.length == 16) {

    final mapped =
        b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mapped) {
      return isLocalAddress(InternetAddress.fromRawAddress(b.sublist(12)));
    }
    return (b[0] & 0xfe) == 0xfc;
  }
  return false;
}
