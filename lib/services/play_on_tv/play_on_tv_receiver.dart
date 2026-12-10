// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'play_on_tv_protocol.dart';

/// Plays what a message asks for (resolves it in this TV's playlists, the
/// PIN, the player): play_on_tv_host.dart. [via] is 'wifi' or 'sync'.
typedef PlayOnTvHandler = Future<PlayOnTvAnswer>
    Function(PlayOnTvMessage message, {required String via});

/// "Allow <phone> to play on this TV?" on screen: true = Allow, false =
/// Don't allow, null = no answer (nothing is remembered).
typedef PlayOnTvAsk = Future<bool?> Function(String phoneName);

/// The phones allowed on this TV (device-only storage).
abstract interface class PlayOnTvTrust {
  List<PlayOnTvAllowed> load();
  Future<void> save(List<PlayOnTvAllowed> allowed);
}

/// The TV half of Play on TV (play_on_tv_protocol.dart): while VesperTV is
/// open on a TV box, an Apple TV or a computer with Play on TV on, it
///
/// - answers discovery probes on UDP [discoveryPort] (phones on the Wi-Fi),
/// - runs a small HTTP server ([httpPort], any port when taken) for the
///   Wi-Fi messages, and
/// - holds one long-poll on the relay for its own place on the sync (when
///   the sync lives on VesperTV's relay): messages from the sync's phones
///   anywhere.
///
/// [stop] closes all three (the app going to the background): nothing runs
/// while idle but that one poll, no timers.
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

  /// This TV's name on the phones ("Homatics Box R 4K Plus"), and 'tv' or
  /// 'computer'.
  final String Function() name;
  final String kind;

  /// What this TV takes now ([kPlayOnTvMusicFeature]); null = send no list
  /// (tests: an older build).
  final List<String>? Function() features;
  final PlayOnTvTrust trust;
  final Future<PlayOnTvSyncAccess?> Function() syncAccess;
  final PlayOnTvHandler handler;
  final PlayOnTvAsk askAllow;

  /// Whether VesperTV can play now: past the splash, a profile chosen.
  final bool Function() ready;

  /// A phone asked while not [ready] (at most one call in 10 s).
  final void Function(String phoneName)? onNotReady;

  /// The longest a question counts as open, whatever [askAllow] does.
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

  /// Why the relay poll last didn't run (logged once per change).
  String? _relayIdle;

  /// The generation whose relay poll runs, and whether it still does.
  int _loopGen = -1;
  bool _loopActive = false;

  /// The HTTP server's port while running (null = not listening).
  int? get port => _http?.port;

  bool get running => _running;

  /// Message ids already handled (the relay path; the Wi-Fi path is
  /// bound to one-time challenges).
  final _seen = <String>[];

  /// Challenges handed out by `hello`: one use, 60 s.
  final _challenges = <String, DateTime>{};

  /// Requests per address in the current minute.
  final _hits = <String, int>{};
  int _hitsMinute = 0;

  /// A phone the viewer said no to, by key: not asked again for 10 min.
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
      // Taken (another app) or not allowed: the phones still reach this TV
      // through its sync label's address and the relay.
      log('PlayOnTv: discovery port $discoveryPort unavailable '
          '(${e.runtimeType})');
    }
    // Stopped (the app went to the background) while binding: close them.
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

  /// The sync changed (linked, stopped, moved): the relay poll follows.
  void syncChanged() {
    if (!_running || _loopActive) return;
    unawaited(_relayLoop(_generation));
  }

  // ------------------------------------------------------------- discovery

  void _listenUdp(RawDatagramSocket socket) {
    var answered = 0, second = 0;
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null || !isLocalAddress(d.address)) return;
      if (!PlayOnTvBeacon.isProbe(d.data)) return;
      // At most 20 answers a second: never a flood source.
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
      // A socket error (network gone) must not end up uncaught.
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

  // ------------------------------------------------------------------ Wi-Fi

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

  /// Asks the viewer about a phone not allowed yet. Null = allowed now.
  Future<PlayOnTvAnswer?> _askFor(String key, String phoneName) async {
    final now = DateTime.now();
    final until = _blocked[key];
    if (until != null && now.isBefore(until)) {
      return const PlayOnTvAnswer(PlayOnTvResult.refused);
    }
    _askTimes.removeWhere((t) => now.difference(t).inMinutes >= 10);
    if (_asking) return const PlayOnTvAnswer(PlayOnTvResult.busy);
    // A few questions per 10 minutes at most: nobody on the network can
    // keep the TV asking.
    if (_askTimes.length >= 5) {
      return const PlayOnTvAnswer(PlayOnTvResult.busy);
    }
    _askTimes.add(now);
    _asking = true;
    bool? ok;
    try {
      log('PlayOnTv: asking the viewer about a new phone');
      // Its own future: [askAllow]'s may be a Future<bool>, whose timeout
      // can't give null.
      Future<bool?> question() async =>
          await askAllow(phoneName.isEmpty ? 'Phone' : phoneName);
      ok = await question().timeout(askTimeout, onTimeout: () => null);
    } catch (_) {
      ok = null;
    } finally {
      _asking = false;
    }
    // Taken down without an answer: nothing is remembered. Who's watching?
    // taking over counts as not ready, and not as a question either.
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
    // A handful at most: the oldest goes first.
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

  // ------------------------------------------------------------------ relay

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
          // A message taken just before a restart is still played.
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
            // Not a place of this sync (yet): the next sync, or a change of
            // sync, starts it again (syncChanged).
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

  /// Logged once per reason: the sync's every change asks again.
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

/// Loopback, private (10/8, 172.16/12, 192.168/16), link-local or IPv6
/// unique-local / link-local: someone on this network, never the internet.
bool isLocalAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4 && b.length == 4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }
  if (a.type == InternetAddressType.IPv6 && b.length == 16) {
    // An IPv4 client on a dual-stack socket: ::ffff:a.b.c.d.
    final mapped =
        b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mapped) {
      return isLocalAddress(InternetAddress.fromRawAddress(b.sublist(12)));
    }
    return (b[0] & 0xfe) == 0xfc;
  }
  return false;
}
