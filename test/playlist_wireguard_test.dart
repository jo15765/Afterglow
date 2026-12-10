// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_wireguard.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WireGuard per playlist (owner, 2026-12-04: "Wired guard. Per playlist.
/// Your recommended. Import on each device."): a wg-quick file imported on
/// this device; a playlist's connections go through its tunnel's relays
/// (the engine is faked here by a small control server), never direct.
void main() {
  final wg = PlaylistWireGuard.instance;
  final dns = PlaylistDns.instance;
  final key1 = base64.encode(List.filled(32, 1));
  final key2 = base64.encode(List.filled(32, 2));
  final key3 = base64.encode(List.filled(32, 3));

  String file({String endpoint = 'nl-ams-wg-001.example.net:51820'}) => '''
[Interface]
# Device: living room
PrivateKey = $key1
Address = 10.64.222.21/32, fc00:bbbb:bbbb:bb01::1:de14/128
DNS = 10.64.0.1, vpn.lan

[Peer]
PublicKey = $key2
PresharedKey = $key3
AllowedIPs = 0.0.0.0/0
AllowedIPs = ::/0
Endpoint = $endpoint # Amsterdam
PersistentKeepalive = 25
''';

  group('wg-quick files', () {
    test('a provider file', () {
      final c = WgQuickConfig.parse(file());
      expect(c.privateKey, key1);
      expect(
          c.addresses, ['10.64.222.21/32', 'fc00:bbbb:bbbb:bb01::1:de14/128']);
      // A search domain isn't a DNS server.
      expect(c.dns, ['10.64.0.1']);
      expect(c.peers, hasLength(1));
      final p = c.peers.single;
      expect(p.allowedIps, ['0.0.0.0/0', '::/0']);
      expect(p.presharedKey, key3);
      expect(p.keepalive, 25);
      expect(p.endpoint, 'nl-ams-wg-001.example.net:51820');
      expect(p.server, 'nl-ams-wg-001.example.net');
      final json = c.engineJson({p.endpoint: '203.0.113.7:51820'});
      expect((json['peers'] as List).single['endpoint'], '203.0.113.7:51820');
    });

    test('endpoints', () {
      expect(
          WgPeer.splitEndpoint('[2001:db8::1]:51820'), ('2001:db8::1', 51820));
      expect(WgPeer.splitEndpoint('vpn.example.com:443'),
          ('vpn.example.com', 443));
      expect(WgPeer.splitEndpoint('vpn.example.com'), isNull);
      expect(WgPeer.splitEndpoint('2001:db8::1:51820'), isNull);
    });

    test('what a file is missing is said', () {
      String reason(String text) {
        try {
          WgQuickConfig.parse(text);
          return 'ok';
        } on WgQuickError catch (e) {
          return e.message;
        }
      }

      expect(reason('hello'), contains('not a WireGuard file'));
      expect(reason(file().replaceFirst(key1, 'abc')), contains('key'));
      expect(reason(file().replaceFirst(RegExp(r'Address = .*'), '')),
          contains('no Address'));
      expect(reason(file().replaceFirst(RegExp(r'Endpoint = .*'), '')),
          contains('no [Peer] with an Endpoint'));
      expect(
          reason(file(endpoint: 'vpn.example.com')), contains('server:51820'));
      expect(reason(file().replaceAll(RegExp(r'AllowedIPs = .*'), '')),
          contains('AllowedIPs'));
      expect(reason(file()), 'ok');
    });
  });

  group('the service', () {
    late StorageService storage;
    late HttpServer provider;
    late HttpServer engine;
    final startedWith = <String>[];
    final forwards = <String>[];
    var handshake = true;
    var reachable = true;

    PlaylistProfile playlist(String id, String server) => PlaylistProfile(
        id: id,
        name: id,
        mode: 'xtream',
        xtreamServer: server,
        xtreamUsername: 'u',
        xtreamPassword: 'p',
        enabled: true,
        sortOrder: 0,
        createdAt: DateTime(2026));

    setUp(() async {
      wg.debugReset();
      dns.debugReset();
      PlaylistWireGuard.debugSupported = true;
      startedWith.clear();
      forwards.clear();
      handshake = true;
      reachable = true;
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      dns.attach(storage);
      wg.attach(storage);
      provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      provider.listen((r) {
        r.response.write('provider: ${r.headers.host}${r.uri.path}');
        r.response.close();
      });
      // The engine's control API (android/wireguard/main.go).
      engine = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      engine.listen((r) {
        final res = r.response..headers.contentType = ContentType.json;
        if (r.headers.value('X-VesperTV-Token') != 'secret') {
          res.statusCode = 403;
          res.close();
          return;
        }
        final host = r.uri.queryParameters['host'];
        switch (r.uri.path) {
          case '/forward':
            forwards.add('$host:${r.uri.queryParameters['port']}');
            res.write(jsonEncode({'port': provider.port}));
          case '/status':
            res.write(jsonEncode({
              'handshake':
                  handshake ? DateTime.now().millisecondsSinceEpoch ~/ 1000 : 0
            }));
          case '/check':
            res.write(jsonEncode(reachable
                ? {'ok': true, 'ms': 40}
                : {'ok': false, 'error': 'timeout'}));
        }
        res.close();
      });
      wg.debugStart = (id, config) async {
        startedWith.add(config);
        return (engine.port, 'secret');
      };
      wg.debugLookup = (host) async => '203.0.113.7';
    });

    tearDown(() async {
      await provider.close(force: true);
      await engine.close(force: true);
      wg.debugReset();
      dns.debugReset();
      PlaylistWireGuard.debugSupported = null;
    });

    Future<String> get(String url) async {
      final client = PlaylistDnsOverrides().createHttpClient(null);
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        return await response.transform(const SystemEncoding().decoder).join();
      } finally {
        client.close(force: true);
      }
    }

    test('kept on this device only: never synced, transferred or backed up',
        () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      expect(t.name, 'nl-ams-wg-001.example.net');
      expect(wg.tunnelFor('p1')?.id, t.id);
      expect(storage.getWireGuardTunnels(), hasLength(1));
      expect(storage.getWireGuardPlaylists(), {'p1': t.id});
      for (final export in [
        storage.exportForSync(),
        storage.exportForTransfer(),
        storage.exportForBackup(),
      ]) {
        expect(export.keys.where((k) => k.contains('wireguard')), isEmpty);
      }
      expect(AppConstants.keyWireGuardTunnels, startsWith('vesper_'));
    });

    test("a playlist's server goes through the tunnel's relay, by name",
        () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      dns.notePlaylists([playlist('p1', 'http://blocked-provider.test:8080')]);
      // The name only exists inside the tunnel: the relay is the way in.
      expect(await get('http://blocked-provider.test:8080/player_api.php'),
          'provider: blocked-provider.test/player_api.php');
      expect(forwards, ['blocked-provider.test:8080']);
      // The endpoint was looked up here, the keys went as they are.
      final config = jsonDecode(startedWith.single) as Map;
      expect((config['peers'] as List).single['endpoint'], '203.0.113.7:51820');
      expect(config['dns'], ['10.64.0.1']);
      // One relay per host: asked once.
      await get('http://blocked-provider.test:8080/xmltv.php');
      expect(forwards, hasLength(1));
      // Another playlist, or none: as always.
      expect(await get('http://127.0.0.1:${provider.port}/x'),
          startsWith('provider:'));
      expect(forwards, hasLength(1));
    });

    test("a background isolate's download (M3U lists) goes through it too",
        () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      dns.debugInstalled = true;
      final route = await dns.routeFor('p1');
      expect(route?.tunnel?['control'], engine.port);
      // Isolates don't share HttpOverrides.global: the route carries it. A
      // host the playlist never named (a redirect) goes through it there too.
      final body = await _fetchInIsolate(route);
      expect(body, 'provider: other-cdn.test/list.m3u');
      expect(forwards, ['other-cdn.test:9000']);
    });

    test('an address host goes through it too', () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      dns.notePlaylists([playlist('p1', 'http://198.51.100.20:25461')]);
      await get('http://198.51.100.20:25461/get.php');
      expect(forwards, ['198.51.100.20:25461']);
    });

    test("the player's header: the engine, or a closed door", () async {
      final channel = Channel(
          id: 'p1::1',
          rawId: '1',
          group: 'G',
          name: 'One',
          url: 'http://blocked-provider.test:8080/live/u/p/1.ts',
          playlistId: 'p1');
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header], isNull);
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      // Not started yet: the stream fails rather than going direct.
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header], '0 down');
      expect(
          await wg.prepareToPlay('p1', Uri.parse(channel.url),
              ask: (_, __) async => fail('the tunnel answers')),
          isTrue);
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header],
          '${engine.port} secret');
    });

    test('a tunnel that does not answer: asked, and the answer kept', () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      handshake = false;
      final channel = Uri.parse('http://blocked-provider.test:8080/live/1.ts');
      final asked = <String>[];
      Future<bool> no(WireGuardTunnel tunnel, String reason) async {
        asked.add(reason);
        return false;
      }

      final played = await PlaylistWireGuard.instance
          .prepareToPlay('p1', channel, ask: no);
      expect(played, isFalse);
      expect(asked.single, contains("didn't answer"));
      // Play without it: this run, until the tunnel answers again.
      expect(await wg.prepareToPlay('p1', channel, ask: (_, __) async => true),
          isTrue);
      expect(await wg.prepareToPlay('p1', channel, ask: no), isTrue);
      expect(asked, hasLength(1));
      expect(
          dns.streamHeaders(Channel(
              id: 'p1::1',
              rawId: '1',
              group: 'G',
              name: 'One',
              url: '$channel',
              playlistId: 'p1'))[PlaylistWireGuard.header],
          isNull);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test("the tunnel is up but the playlist's server isn't reached", () async {
      final t = await wg.add(file());
      reachable = false;
      final health =
          await wg.health(t, host: 'blocked-provider.test', port: 80);
      expect(health.up, isFalse);
      expect(health.reason, contains("didn't answer through it"));
      reachable = true;
      expect((await wg.health(t, host: 'blocked-provider.test', port: 80)).up,
          isTrue);
    });

    test('removing a tunnel frees its playlists', () async {
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      await wg.assign('p2', t.id);
      expect(wg.playlistsOf(t.id), ['p1', 'p2']);
      // Both in the manager once, then p2 deleted.
      await wg.keepPlaylists(['p1', 'p2']);
      await wg.keepPlaylists(['p1']);
      expect(wg.playlistsOf(t.id), ['p1']);
      await wg.keepPlaylists(const []);
      expect(wg.playlistsOf(t.id), ['p1'], reason: 'nothing to judge by');
      await wg.remove(t.id);
      expect(wg.tunnels, isEmpty);
      expect(wg.tunnelFor('p1'), isNull);
      expect(storage.getWireGuardPlaylists(), isEmpty);
    });

    // Alpha 1195 review W8: Add Playlist picks the tunnel before the
    // playlist is in PlaylistManager, and every manager notification runs
    // keepPlaylists meanwhile.
    test('a tunnel picked for a playlist being added is kept until it shows',
        () async {
      final t = await wg.add(file());
      await wg.assign('new', t.id);
      await wg.keepPlaylists(['p-other']);
      expect(wg.tunnelFor('new')?.id, t.id);
      // Saved: in the manager now.
      await wg.keepPlaylists(['p-other', 'new']);
      expect(wg.tunnelFor('new')?.id, t.id);
      // Deleted later: its assignment goes.
      await wg.keepPlaylists(['p-other']);
      expect(wg.tunnelFor('new'), isNull);
      expect(storage.getWireGuardPlaylists(), isEmpty);
    });

    // Alpha 1195 review W2: a good answer from before the server died must
    // not override the viewer's Play without WireGuard.
    test('Play without WireGuard after the tunnel was healthy: no header',
        () async {
      PlaylistWireGuard.goodFor = const Duration(milliseconds: 200);
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      final url = Uri.parse('http://blocked-provider.test:8080/live/1.ts');
      final channel = Channel(
          id: 'p1::1',
          rawId: '1',
          group: 'G',
          name: 'One',
          url: '$url',
          playlistId: 'p1');
      expect(
          await wg.prepareToPlay('p1', url,
              ask: (_, __) async => fail('the tunnel answers')),
          isTrue);
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header],
          '${engine.port} secret');
      // The playlist's server stops answering through the tunnel; the good
      // answer runs out.
      reachable = false;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      var asked = 0;
      expect(
          await wg.prepareToPlay('p1', url, ask: (_, __) async {
            asked++;
            return true; // Play without WireGuard
          }),
          isTrue);
      expect(asked, 1);
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header], isNull);
    });

    // Alpha 1195 review W7: a server that stops answering gets its name
    // looked up again on the next try (a home server on dynamic DNS).
    test('no answer from the server: the next try starts and looks up again',
        () async {
      var lookups = 0;
      wg.debugLookup = (host) async {
        lookups++;
        return '203.0.113.7';
      };
      final t = await wg.add(file());
      handshake = false;
      expect((await wg.health(t, wait: Duration.zero)).up, isFalse);
      expect(wg.isRunning(t.id), isFalse);
      handshake = true;
      expect((await wg.health(t, wait: Duration.zero)).up, isTrue);
      expect(startedWith, hasLength(2));
      expect(lookups, 2);
    });

    // Alpha 1195 review W3: two playlists on one server, one tunneled: its
    // Dart requests go through the tunnel whichever was noted last.
    test('two playlists on one host: the tunneled one decides', () async {
      final t = await wg.add(file());
      await wg.assign('a', t.id);
      dns.notePlaylists([
        playlist('a', 'http://blocked-provider.test:8080'),
        playlist('b', 'http://blocked-provider.test:8080'),
      ]);
      expect(await get('http://blocked-provider.test:8080/player_api.php'),
          'provider: blocked-provider.test/player_api.php');
      expect(forwards, ['blocked-provider.test:8080']);
    });

    // Alpha 1195 review part 2, W10: quick zaps while the tunnel is down
    // share one check and one question; a play left meanwhile asks nothing.
    test('a tunnel that is down: one question for quick zaps', () async {
      PlaylistWireGuard.firstAnswerWait = const Duration(milliseconds: 300);
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      handshake = false;
      final url = Uri.parse('http://blocked-provider.test:8080/live/1.ts');
      var asked = 0;
      final answer = Completer<bool>();
      Future<bool> ask(WireGuardTunnel tunnel, String reason) {
        asked++;
        return answer.future;
      }

      final first = wg.prepareToPlay('p1', url, ask: ask);
      final second = wg.prepareToPlay('p1', url, ask: ask);
      // A third zap that is already left when the check ends.
      final left = wg.prepareToPlay('p1', url,
          ask: (_, __) async => fail('asked for a channel already left'),
          wanted: () => false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      answer.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(await left, isFalse);
      expect(asked, 1);
    });

    // W11: after Play without WireGuard, plays don't wait for the tunnel; it
    // is checked again behind them and used again once it answers.
    test('played without the tunnel: no wait, and back once it answers',
        () async {
      PlaylistWireGuard.firstAnswerWait = const Duration(milliseconds: 300);
      PlaylistWireGuard.recheckEvery = Duration.zero;
      final t = await wg.add(file());
      await wg.assign('p1', t.id);
      final url = Uri.parse('http://blocked-provider.test:8080/live/1.ts');
      final channel = Channel(
          id: 'p1::1',
          rawId: '1',
          group: 'G',
          name: 'One',
          url: '$url',
          playlistId: 'p1');
      handshake = false;
      expect(await wg.prepareToPlay('p1', url, ask: (_, __) async => true),
          isTrue);
      // Down, but the viewer chose to play without it: no wait at all.
      PlaylistWireGuard.firstAnswerWait = const Duration(seconds: 5);
      final watch = Stopwatch()..start();
      expect(
          await wg.prepareToPlay('p1', url,
              ask: (_, __) async => fail('already answered')),
          isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header], isNull);
      // The tunnel answers again: the check behind the next play finds it.
      handshake = true;
      await wg.prepareToPlay('p1', url,
          ask: (_, __) async => fail('already answered'));
      for (var i = 0; i < 40; i++) {
        if (dns.streamHeaders(channel)[PlaylistWireGuard.header] != null) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(dns.streamHeaders(channel)[PlaylistWireGuard.header],
          '${engine.port} secret');
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('a bad file is refused with its reason', () async {
      await expectLater(wg.add('[Interface]\nPrivateKey = nope'),
          throwsA(isA<WgQuickError>()));
      expect(wg.tunnels, isEmpty);
    });
  });
}

/// A background isolate's download, as M3uParser's: its own function, so the
/// isolate only gets [route] (a closure in the test would carry the servers).
Future<String> _fetchInIsolate(PlaylistNetRoute? route) =>
    Isolate.run(() async {
      PlaylistWireGuard.debugSupported = true;
      PlaylistDns.installRoute(route);
      final client = HttpClient();
      try {
        final request = await client
            .getUrl(Uri.parse('http://other-cdn.test:9000/list.m3u'));
        final response = await request.close();
        return await response.transform(utf8.decoder).join();
      } finally {
        client.close(force: true);
      }
    });
