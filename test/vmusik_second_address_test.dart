// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/music/music_catalog.dart';
import 'package:nox_iptv/services/music/music_proof.dart';
import 'package:nox_iptv/services/music/music_server_catalog.dart';

/// A V-Musik server with two addresses (owner, 2026-12-07: the home address
/// is useless away from home, the Tailscale one works there): the iPhone
/// moves to whichever answers and proves to be the box (the sign-in never
/// goes to an address before that), and learns the box's other addresses.
const _home = 'http://10.0.0.64:8097';
const _tailscale = 'http://100.101.1.2:8097';
const _cafe = 'http://203.0.113.9:8097';
const _token = 'tok-123';
const _id = 'box-id-1';

/// How an address answers.
enum _At {
  /// Gone (no route).
  down,

  /// The box, with the proof.
  box,

  /// The box before the proof: /prove = 401, its public id.
  oldBox,

  /// Another device: answers /prove with a wrong HMAC, its own public id
  /// copying the box's.
  impostor,

  /// Takes the request, never answers.
  silent,
}

class _Net {
  _Net(this.at, {this.addrs = const []});

  final Map<String, _At> at;
  final List<String> addrs;
  static const infoV = 2;
  final asked = <String, int>{};

  /// The `t` of every /prove ask.
  final lookups = <String>[];

  /// Addresses the token reached (header or api_key).
  final tokenTo = <String>{};

  late final http.Client client = MockClient((request) async {
    final where = '${request.url.scheme}://${request.url.host}:'
        '${request.url.port}';
    asked[where] = (asked[where] ?? 0) + 1;
    final h = request.headers;
    if ((h['x-emby-token'] ?? '').isNotEmpty ||
        (h['authorization'] ?? '').contains(_token) ||
        request.url.queryParameters.containsKey('api_key')) {
      tokenTo.add(where);
    }
    final kind = at[where] ?? _At.down;
    if (kind == _At.down) throw const SocketException('No route to host');
    if (kind == _At.silent) {
      await Future<void>.delayed(const Duration(days: 1));
    }
    final path = request.url.path;
    if (path.endsWith('/System/Info/Public')) {
      return http.Response(jsonEncode({'Id': _id, 'VesperMusic': 1}), 200);
    }
    if (path.endsWith('/VesperMusic/v1/prove')) {
      if (kind == _At.oldBox) return http.Response('', 401);
      final n = request.url.queryParameters['n']!;
      expect(request.url.queryParameters['t'], MusicProof.lookup(_token, n));
      lookups.add(request.url.queryParameters['t']!);
      final p = kind == _At.impostor
          ? MusicProof.answer('guessed', n, _id)
          : MusicProof.answer(_token, n, _id);
      return http.Response(jsonEncode({'id': _id, 'p': p}), 200);
    }
    if (kind == _At.impostor) return http.Response('{}', 200);
    if (path.endsWith('/info')) {
      return http.Response(
          jsonEncode({'v': infoV, 'signedIn': false, 'addrs': addrs}), 200);
    }
    if (request.method == 'POST') {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return http.Response(jsonEncode({'sh': []}), 200);
  });
}

ServerMusicCatalog _catalog(_Net net,
        {List<String> others = const [_tailscale],
        String? serverId = _id,
        bool proves = true,
        DateTime Function()? now}) =>
    ServerMusicCatalog(
        base: _home,
        token: _token,
        others: others,
        serverId: serverId,
        proves: proves,
        client: net.client,
        now: now);

void main() {
  test(
      'away from home: the box proves itself on Tailscale, then gets the '
      'token', () async {
    final net = _Net({_tailscale: _At.box});
    final music = _catalog(net);
    expect(await music.home(), isEmpty);
    expect(music.base, _tailscale);
    await music.charts();
    expect(net.asked[_home], 1);
    expect(net.tokenTo, {_home, _tailscale});
  });

  test('the lookup changes with every ask (nothing links the phone)', () async {
    final net = _Net({_tailscale: _At.box});
    final music = _catalog(net);
    await music.home();
    net.at
      ..clear()
      ..[_home] = _At.box
      ..[_tailscale] = _At.box;
    await music.recheck();
    expect(net.lookups.length, greaterThanOrEqualTo(2));
    expect(net.lookups.toSet().length, net.lookups.length);
    expect(net.lookups.any((t) => t.contains(_token)), isFalse);
  });

  test('a wrong proof: never this box, the token never goes there', () async {
    final net = _Net({_tailscale: _At.impostor});
    final music = _catalog(net);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(music.base, _home);
    expect(net.tokenTo, isNot(contains(_tailscale)));
  });

  test('an older box (no proof): its id on a home / Tailscale address only',
      () async {
    final net = _Net({_tailscale: _At.oldBox, _cafe: _At.oldBox});
    final music = _catalog(net, others: [_cafe], proves: false);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(net.tokenTo, isNot(contains(_cafe)), reason: 'a public address');

    final again = _Net({_tailscale: _At.oldBox});
    final tailscale = _catalog(again, proves: false);
    await tailscale.home();
    expect(tailscale.base, _tailscale);
  });

  test('a box seen proving itself: no going back to the public id', () async {
    final net = _Net({_tailscale: _At.oldBox});
    final music = _catalog(net, proves: true);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(net.tokenTo, isNot(contains(_tailscale)));
  });

  test('no id kept and no proof: no other address', () async {
    final net = _Net({_tailscale: _At.oldBox});
    final music = _catalog(net, serverId: null, proves: false);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(music.base, _home);
  });

  test('one address only: no answer = V-Musik says so, nothing else asked',
      () async {
    final net = _Net({});
    final music = _catalog(net, others: const []);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(net.asked.keys, [_home]);
  });

  test('none answers: the next requests fail at once for 30 s', () async {
    var clock = DateTime(2026, 12, 7, 20);
    final net = _Net({});
    final music = _catalog(net, now: () => clock);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    final before = Map.of(net.asked);
    await expectLater(music.charts(), throwsA(isA<MusicUnavailable>()));
    expect(net.asked, before, reason: 'nothing asked in the 30 s');
    clock = clock.add(const Duration(seconds: 31));
    net.at[_tailscale] = _At.box;
    expect(await music.charts(), isEmpty);
    expect(music.base, _tailscale);
  });

  test('a POST whose answer was lost is not sent again elsewhere', () async {
    final net = _Net({_home: _At.silent, _tailscale: _At.box});
    final music = ServerMusicCatalog(
        base: _home,
        token: _token,
        others: const [_tailscale],
        serverId: _id,
        proves: true,
        client: net.client);
    // The like reached the box (silent = it took it): no second like on
    // the other address. Its 15 s timeout is shortened by fake async.
    await expectLater(
        music
            .rate('abcdefghijk', like: true)
            .timeout(const Duration(seconds: 20)),
        throwsA(anything));
    expect(net.asked[_tailscale], isNull);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('a POST that never connected goes to the proven other address',
      () async {
    final net = _Net({_tailscale: _At.box});
    final music = _catalog(net);
    await music.rate('abcdefghijk', like: true);
    expect(music.base, _tailscale);
  });

  test('the box names its Tailscale address and proves itself: kept', () async {
    final net = _Net({_home: _At.box}, addrs: [_home, _tailscale]);
    List<String>? kept;
    (String?, bool)? identity;
    final music = ServerMusicCatalog(
        base: _home,
        token: _token,
        client: net.client,
        onAddresses: (others) => kept = others,
        onIdentity: (id, proves) => identity = (id, proves));
    await music.info();
    expect(kept, [_tailscale]);
    expect(music.addresses, [_home, _tailscale]);
    expect(identity, (_id, true));
    kept = null;
    identity = null;
    await music.info();
    expect(kept, isNull);
    expect(identity, isNull);
  });

  test('back home: the first address that proves itself on resume', () async {
    final net = _Net({_tailscale: _At.box});
    final music = _catalog(net);
    await music.home();
    expect(music.base, _tailscale);
    net.at
      ..clear()
      ..[_home] = _At.box;
    await music.recheck();
    expect(music.base, _home);
  });

  test('a typed address gets http:// and the first address\'s port', () {
    String? n(String typed) =>
        ServerMusicCatalog.normalizeAddress(typed, like: _home);
    expect(n('100.101.1.2'), _tailscale);
    expect(n(' 100.101.1.2:9000 '), 'http://100.101.1.2:9000');
    expect(n('box.tail1234.ts.net'), 'http://box.tail1234.ts.net:8097');
    expect(n('https://music.example/'), 'https://music.example:8097');
    expect(n(''), isNull);
    expect(n('ftp://x'), isNull);
  });

  test('the source keeps its addresses, id and proof (older ones: none)', () {
    const login = MediaServerLogin(
        kind: MediaServerKind.jellyfin,
        userId: 'u',
        token: 't',
        deviceId: 'd',
        music: true,
        addresses: [_tailscale],
        serverId: _id,
        proves: true);
    final back =
        MediaServerLogin.fromJson(jsonDecode(jsonEncode(login.toJson())))!;
    expect(back.addresses, [_tailscale]);
    expect(back.serverId, _id);
    expect(back.proves, isTrue);
    final renewed = back.withTokens('t2', null);
    expect(renewed.addresses, [_tailscale]);
    expect(renewed.serverId, _id);
    final old = MediaServerLogin.fromJson(
        {'kind': 'jellyfin', 'userId': 'u', 'token': 't'})!;
    expect(old.addresses, isEmpty);
    expect(old.serverId, isNull);
    expect(old.proves, isFalse);
  });
}
