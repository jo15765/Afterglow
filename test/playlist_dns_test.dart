import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final dns = PlaylistDns.instance;
  late StorageService storage;
  late HttpServer server;
  final asked = <String>[];

  setUp(() async {
    dns.debugReset();
    asked.clear();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    dns.attach(storage);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      r.response.write('hello from ${r.headers.host}');
      r.response.close();
    });

    dns.debugAsk = (service, host) async {
      asked.add('${service.name}:$host');
      return ([InternetAddress.loopbackIPv4], const Duration(minutes: 5));
    };
  });
  tearDown(() async {
    await server.close(force: true);
    dns.debugReset();
  });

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

  test("Cloudflare for a playlist: its server's name goes there", () async {
    final port = server.port;
    dns.notePlaylists([playlist('p1', 'http://blocked-provider.test:$port')]);
    await dns.setChoice('p1', PlaylistDnsChoice.cloudflare);
    expect(storage.getPlaylistDns(), {'p1': 'cloudflare'});
    expect(await get('http://blocked-provider.test:$port/player_api.php'),
        'hello from blocked-provider.test');
    expect(asked, ['cloudflare:blocked-provider.test']);

    await get('http://blocked-provider.test:$port/again');
    expect(asked, hasLength(1));

    expect(await get('http://127.0.0.1:$port/'), startsWith('hello'));
    expect(asked, hasLength(1));
  });

  test(
      'System: a name the system can\'t find goes to Cloudflare / Google, '
      'and its channels tell the player "auto"', () async {
    final port = server.port;
    dns.notePlaylists([playlist('p1', 'http://gone.test:$port')]);
    dns.debugSystemLookup =
        (host) async => throw const SocketException('Failed host lookup');
    expect(await get('http://gone.test:$port/'), 'hello from gone.test');
    expect(asked, ['cloudflare:gone.test']);
    final channel = Channel(
        id: 'p1::1',
        rawId: '1',
        playlistId: 'p1',
        name: 'One',
        group: 'G',
        url: 'http://gone.test:$port/live/u/p/1.ts',
        httpHeaders: const {'Referer': 'x'});
    expect(dns.streamHeaders(channel),
        {'Referer': 'x', PlaylistDns.header: 'auto'});
  });

  test('System: a failed lookup nobody answered is asked again next time',
      () async {
    final port = server.port;
    dns.notePlaylists([playlist('p1', 'http://flaky.test:$port')]);
    var systemUp = false;
    var systemAsked = 0;
    dns.debugSystemLookup = (host) async {
      systemAsked++;
      if (!systemUp) throw const SocketException('Failed host lookup');
      return [InternetAddress.loopbackIPv4];
    };
    dns.debugAsk = (service, host) async {
      asked.add('${service.name}:$host');
      return (<InternetAddress>[], const Duration(minutes: 5));
    };
    await expectLater(
        get('http://flaky.test:$port/'), throwsA(isA<SocketException>()));
    expect(systemAsked, 1);
    final channel = Channel(
        id: 'p1::1',
        rawId: '1',
        playlistId: 'p1',
        name: 'One',
        group: 'G',
        url: 'http://flaky.test:$port/live/u/p/1.ts');
    expect(dns.streamHeaders(channel)[PlaylistDns.header], isNull,
        reason: 'nothing latched: nobody found the name');

    systemUp = true;
    asked.clear();
    await expectLater(
        get('http://flaky.test:$port/'), throwsA(isA<SocketException>()),
        reason: 'the system found it: Dart connects by name, as always');
    expect(systemAsked, 2);
    expect(asked, isEmpty);
  });

  test("a slow lookup is inside the client's connection timeout", () async {
    final port = server.port;
    dns.notePlaylists([playlist('p1', 'http://slow.test:$port')]);
    dns.debugSystemLookup = (host) async {
      await Future<void>.delayed(const Duration(seconds: 5));
      return [InternetAddress.loopbackIPv4];
    };
    final client = PlaylistDnsOverrides().createHttpClient(null)
      ..connectionTimeout = const Duration(milliseconds: 300);
    final watch = Stopwatch()..start();
    try {
      await expectLater(client.getUrl(Uri.parse('http://slow.test:$port/')),
          throwsA(isA<SocketException>()));
    } finally {
      client.close(force: true);
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('two playlists on one host: the one with a DNS choice decides',
      () async {
    final port = server.port;
    dns.notePlaylists([
      playlist('a', 'http://shared.test:$port'),
      playlist('b', 'http://shared.test:$port'),
    ]);
    await dns.setChoice('a', PlaylistDnsChoice.google);
    dns.debugSystemLookup = (host) async => fail('System was not chosen');
    expect(await get('http://shared.test:$port/'), 'hello from shared.test');
    expect(asked, ['google:shared.test']);
  });

  test('stream headers: the choice, nothing for System', () async {
    Channel on(String playlistId) => Channel(
        id: '$playlistId::1',
        rawId: '1',
        playlistId: playlistId,
        name: 'One',
        group: 'G',
        url: 'http://cdn.provider.test/live/1.ts');
    expect(dns.streamHeaders(on('p1')), isEmpty);
    await dns.setChoice('p1', PlaylistDnsChoice.google);
    expect(dns.streamHeaders(on('p1')), {PlaylistDns.header: 'google'});
    await dns.setChoice('p2', PlaylistDnsChoice.cloudflare);
    expect(dns.streamHeaders(on('p2')), {PlaylistDns.header: 'cloudflare'});
    await dns.setChoice('p1', PlaylistDnsChoice.system);
    expect(dns.streamHeaders(on('p1')), isEmpty);
    expect(storage.getPlaylistDns(), {'p2': 'cloudflare'},
        reason: 'System is not stored');

    dns.debugReset();
    dns.attach(storage);
    expect(dns.choiceFor('p2'), PlaylistDnsChoice.cloudflare);
  });

  test('Google first for Google; the other one when it fails', () async {
    final order = <String>[];
    dns.debugAsk = (service, host) async {
      order.add(service.name);
      if (service == PlaylistDnsChoice.google) {
        throw const HandshakeException('not trusted');
      }
      return ([InternetAddress.loopbackIPv4], const Duration(minutes: 5));
    };
    final found = await dns.resolve('x.test', PlaylistDnsChoice.google);
    expect(order, ['google', 'cloudflare']);
    expect(found, [InternetAddress.loopbackIPv4]);
  });

  test("DNS over HTTPS answers: A records and the shortest TTL", () {
    final (addresses, ttl) = dohAnswer('{"Status":0,"Answer":['
        '{"name":"p.test","type":5,"TTL":300,"data":"cdn.p.test."},'
        '{"name":"cdn.p.test","type":1,"TTL":120,"data":"203.0.113.7"},'
        '{"name":"cdn.p.test","type":1,"TTL":600,"data":"203.0.113.8"}]}');
    expect(addresses.map((a) => a.address), ['203.0.113.7', '203.0.113.8']);
    expect(ttl, const Duration(seconds: 120));
    expect(dohAnswer('{"Status":3}').$1, isEmpty);
    expect(dohAnswer('{"Answer":[{"type":1,"TTL":5,"data":"203.0.113.9"}]}').$2,
        const Duration(seconds: 60),
        reason: 'kept at least a minute');
  });
}
