import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';

/// Play on TV over real loopback sockets (discovery + the TV's HTTP server)
/// and the relay path against a fake relay: who may make the TV play.
void main() {
  final syncSecret = List<int>.generate(16, (i) => i * 3);
  final otherSecret = List<int>.generate(16, (i) => 255 - i);
  const item = PlayOnTvItem(
      kind: PlayOnTvKind.live, name: 'TSN 1', rawId: 'xt_live_100');

  Future<int> freeUdpPort() async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    s.close();
    return port;
  }

  Future<PlayOnTvSyncAccess> access(List<int> secret, String device,
          {String? relayRoot}) async =>
      PlayOnTvSyncAccess(
          syncId: 'sync-${secret.first}',
          token: 'token',
          deviceId: device,
          keys: await PlayOnTvSyncKeys.fromSecret(secret),
          relayRoot: relayRoot);

  late PlayOnTvReceiver tv;
  late List<PlayOnTvMessage> played;
  late List<String> asked;
  late bool allowAnswer;
  late List<PlayOnTvAllowed> allowedStore;
  late int udpPort;
  PlayOnTvSyncAccess? tvAccess;

  setUp(() async {
    HttpOverrides.global = null;
    played = [];
    asked = [];
    allowAnswer = false;
    allowedStore = [];
    udpPort = await freeUdpPort();
    final identity = PlayOnTvIdentity.fromSeed('tv-id-1', List.filled(32, 7));
    tvAccess = await access(syncSecret, 'tv-device-0001');
    tv = PlayOnTvReceiver(
      identity: () => identity,
      name: () => 'Living room',
      trust: _Trust(() => allowedStore, (l) => allowedStore = l),
      syncAccess: () async => tvAccess,
      handler: (m, {required via}) async {
        played.add(m);
        return PlayOnTvAnswer(PlayOnTvResult.playing, title: m.item.name);
      },
      askAllow: (phone) async {
        asked.add(phone);
        return allowAnswer;
      },
      appHeaders: const {'X-VesperTV-App': 'test'},
      discoveryPort: udpPort,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      log: (_) {},
    );
    await tv.start();
  });

  tearDown(() => tv.stop());

  PlayOnTvSender phone(
          {PlayOnTvSyncAccess? sync,
          List<int>? seed,
          List<PlayOnTvSyncedDevice> devices = const [],
          http.Client? client}) =>
      PlayOnTvSender(
        identity: () =>
            PlayOnTvIdentity.fromSeed('phone', seed ?? List.filled(32, 9)),
        name: () => 'Pixel 8',
        syncAccess: () async => sync,
        syncedDevices: () async => devices,
        appHeaders: const {'X-VesperTV-App': 'test'},
        discoveryPort: udpPort,
        probeTargets: () async => [InternetAddress.loopbackIPv4],
        client: client,
        log: (_) {},
      );

  test('a phone finds the TV on the Wi-Fi (UDP probe on loopback)', () async {
    final found = await phone().discover(wait: const Duration(seconds: 1));
    expect(found, hasLength(1));
    final t = found.single;
    expect((t.id, t.name, t.port, t.onWifi),
        ('tv-id-1', 'Living room', tv.port, true));
    // The TV's tag says "on a sync" without saying which.
    expect(t.syncTag, tvAccess!.keys.tagFor('tv-id-1'));
  });

  test('a phone not on the sync plays only after the TV allows it', () async {
    final sender = phone();
    final target =
        (await sender.discover(wait: const Duration(seconds: 1))).single;
    var hinted = false;
    // Refused on the TV: nothing plays, and it isn't asked again for a while.
    var answer = await sender.send(target, item, asking: () => hinted = true);
    expect(answer.result, PlayOnTvResult.refused);
    expect(asked, ['Pixel 8']);
    expect(played, isEmpty);
    expect(allowedStore, isEmpty);
    answer = await sender.send(target, item);
    expect(answer.result, PlayOnTvResult.refused);
    expect(asked, hasLength(1), reason: 'blocked 10 min after a no');
    expect(hinted, isFalse, reason: 'the TV answered quickly');

    // Another phone (new key): allowed this time, then remembered.
    final second = phone(seed: List.filled(32, 11));
    allowAnswer = true;
    answer = await second.send(target, item, positionMs: 5000);
    expect(answer.result, PlayOnTvResult.playing);
    expect(asked, hasLength(2));
    expect(played.single.fromName, 'Pixel 8');
    expect(allowedStore.single.name, 'Pixel 8');
    allowAnswer = false;
    answer = await second.send(target, item);
    expect(answer.result, PlayOnTvResult.playing);
    expect(asked, hasLength(2), reason: 'an allowed phone is not asked again');
    expect(played, hasLength(2));
  });

  test('a phone on the same sync plays at once; another sync must ask',
      () async {
    final synced = phone(sync: await access(syncSecret, 'phone-device-01'));
    final target =
        (await synced.discover(wait: const Duration(seconds: 1))).single;
    final answer = await synced.send(target, item);
    expect(answer.result, PlayOnTvResult.playing);
    expect(asked, isEmpty);
    expect(played.single.item.rawId, 'xt_live_100');

    // A phone of another sync can't use the sync path: it pairs (asked).
    final stranger = phone(
        sync: await access(otherSecret, 'phone-device-02'),
        seed: List.filled(32, 13));
    expect((await stranger.send(target, item)).result, PlayOnTvResult.refused);
    expect(asked, hasLength(1));
    expect(played, hasLength(1));
  });

  test('a copied Wi-Fi message is never played again', () async {
    final keys = tvAccess!.keys;
    final base = 'http://127.0.0.1:${tv.port}/vtv-play/';
    final hello = jsonDecode((await http.get(Uri.parse('${base}hello'))).body);
    final challenge = hello['c'] as String;
    final body = jsonEncode({
      'm': 'sync',
      'c': challenge,
      'b': await sealPlayOnTvJson(
          keys.key,
          PlayOnTvMessage(item: item, fromName: 'Pixel').toJson(),
          PlayOnTvAad.lan('sync', 'tv-id-1', challenge)),
    });
    final first = await http.post(Uri.parse('${base}send'), body: body);
    expect(jsonDecode(first.body)['r'], 'playing');
    final again = await http.post(Uri.parse('${base}send'), body: body);
    expect(jsonDecode(again.body)['r'], 'refused');
    // Made up challenge, or sealed for another TV: refused.
    final hello2 = jsonDecode((await http.get(Uri.parse('${base}hello'))).body);
    final c2 = hello2['c'] as String;
    final wrongTv = await http.post(Uri.parse('${base}send'),
        body: jsonEncode({
          'm': 'sync',
          'c': c2,
          'b': await sealPlayOnTvJson(
              keys.key,
              PlayOnTvMessage(item: item, fromName: 'Pixel').toJson(),
              PlayOnTvAad.lan('sync', 'another-tv', c2)),
        }));
    expect(jsonDecode(wrongTv.body)['r'], 'refused');
    expect(played, hasLength(1));
  });

  test('through the relay: sealed both ways, the TV answers', () async {
    await tv.stop();
    const root = 'https://relay.test/api/sync';
    tvAccess = await access(syncSecret, 'tv-device-0001', relayRoot: root);
    final tvSlot = tvAccess!.slot;
    final phoneAccess =
        await access(syncSecret, 'phone-device-01', relayRoot: root);
    // The phone's message, as the relay would hand it to the TV's poll.
    final message = PlayOnTvMessage(item: item, fromName: 'Pixel 8');
    final sealed = await sealPlayOnTv(phoneAccess.keys.key,
        utf8.encode(jsonEncode(message.toJson())), PlayOnTvAad.relay(tvSlot));
    final replied = Completer<Map>();
    var polls = 0;
    final relay = MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/play')) {
        expect(req.headers['X-Sync-Device'], 'tv-device-0001');
        expect(req.headers['X-Vault-Token'], 'token');
        if (polls++ == 0) {
          return http.Response(
              jsonEncode({
                'id': 'r1',
                'from': phoneAccess.slot,
                'b': base64Url.encode(sealed)
              }),
              200);
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('', 204);
      }
      if (req.method == 'POST' && req.url.path.endsWith('/play/reply')) {
        replied.complete(jsonDecode(req.body) as Map);
        return http.Response('', 204);
      }
      return http.Response('', 404);
    });
    tv = PlayOnTvReceiver(
      identity: () => PlayOnTvIdentity.fromSeed('tv-id-1', List.filled(32, 7)),
      name: () => 'Living room',
      trust: _Trust(() => allowedStore, (l) => allowedStore = l),
      syncAccess: () async => tvAccess,
      handler: (m, {required via}) async {
        expect(via, 'sync');
        played.add(m);
        return const PlayOnTvAnswer(PlayOnTvResult.playing, title: 'TSN 1');
      },
      askAllow: (_) async => fail('a synced phone is never asked about'),
      appHeaders: const {},
      discoveryPort: udpPort,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      client: relay,
      log: (_) {},
    );
    await tv.start();
    final reply = await replied.future.timeout(const Duration(seconds: 5));
    expect(reply['id'], 'r1');
    expect(played.single.id, message.id);
    final answer = await openPlayOnTvJson(
        tvAccess!.keys.key, reply['b'], PlayOnTvAad.answer(message.id));
    expect(answer!['r'], 'playing');

    // The phone side of the relay: the sealed answer read back, "offline"
    // when VesperTV isn't open there.
    final phoneRelay = MockClient((req) async {
      final m = PlayOnTvMessage.fromJson(await openPlayOnTvJson(
          phoneAccess.keys.key,
          base64Url.encode(req.bodyBytes),
          PlayOnTvAad.relay(req.url.pathSegments.last)));
      if (req.url.pathSegments.last == 'offline00000000000000000000000000') {
        return http.Response('', 409, headers: {'x-play-error': 'offline'});
      }
      return http.Response.bytes(
          await sealPlayOnTv(
              phoneAccess.keys.key,
              utf8.encode(jsonEncode({'r': 'missing'})),
              PlayOnTvAad.answer(m!.id)),
          200);
    });
    final sender = phone(sync: phoneAccess, client: phoneRelay);
    final viaSync = PlayOnTvTv(name: 'Bedroom', slot: tvSlot, synced: true)
      ..relayOnline = true;
    expect((await sender.send(viaSync, item)).result, PlayOnTvResult.missing);
    final closed = PlayOnTvTv(
        name: 'Basement',
        slot: 'offline00000000000000000000000000',
        synced: true);
    expect((await sender.send(closed, item)).result, PlayOnTvResult.offline);
    // Neither a Wi-Fi address nor a sync place: nothing to try.
    expect((await phone().send(PlayOnTvTv(name: 'Gone'), item)).result,
        PlayOnTvResult.unreachable);
  });
}

class _Trust implements PlayOnTvTrust {
  _Trust(this._load, this._save);
  final List<PlayOnTvAllowed> Function() _load;
  final void Function(List<PlayOnTvAllowed>) _save;

  @override
  List<PlayOnTvAllowed> load() => List.of(_load());

  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async => _save(allowed);
}
