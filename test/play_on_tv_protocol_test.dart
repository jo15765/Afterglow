import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart'
    show isLocalAddress;

/// Play on TV's wire format: items, messages, sealing with the sync key or
/// a phone's pairing key, the Wi-Fi tag and the sync label's extra part.
void main() {
  final secret = List<int>.generate(16, (i) => i + 1);
  final otherSecret = List<int>.generate(16, (i) => 200 - i);

  const episode = PlayOnTvItem(
    kind: PlayOnTvKind.episode,
    name: 'S02E05 - The Lake',
    playlist: PlayOnTvPlaylistRef(account: 'abc', id: 'p1', name: 'Home'),
    rawId: 'xt_ep_991',
    group: 'Drama',
    seriesId: 77,
    showName: 'Dark',
    season: 2,
    episode: 5,
  );

  test('items and messages round-trip; unknown kinds are refused', () {
    final back =
        PlayOnTvItem.fromJson(jsonDecode(jsonEncode(episode.toJson())));
    expect(back!.kind, PlayOnTvKind.episode);
    expect(back.playlist!.account, 'abc');
    expect(back.playlist!.id, 'p1');
    expect((back.rawId, back.seriesId, back.season, back.episode),
        ('xt_ep_991', 77, 2, 5));
    expect(back.title, 'Dark S02E05');

    const hub = PlayOnTvItem(
        kind: PlayOnTvKind.hub,
        name: 'Dune',
        hub: PlayOnTvHubRef(
            source: 'h', meta: {'id': 'tt1', 'type': 'movie', 'name': 'Dune'}));
    expect(PlayOnTvItem.fromJson(hub.toJson())!.hub!.meta['id'], 'tt1');
    // A hub item without its title can't be played.
    expect(PlayOnTvItem.fromJson({'k': 'hub', 'n': 'x'}), isNull);
    expect(PlayOnTvItem.fromJson({'k': 'radio', 'n': 'x'}), isNull);

    final m =
        PlayOnTvMessage(item: episode, fromName: 'Pixel 8', positionMs: 61000);
    final m2 = PlayOnTvMessage.fromJson(jsonDecode(jsonEncode(m.toJson())))!;
    expect((m2.id, m2.fromName, m2.positionMs), (m.id, 'Pixel 8', 61000));
    expect(
        PlayOnTvAnswer.fromJson({'r': 'nope'}).result, PlayOnTvResult.failed);
    expect(PlayOnTvAnswer.fromJson({'r': 'pin', 't': 'x'}).result,
        PlayOnTvResult.pin);
  });

  test('the playlist account is a hash, never the address or login', () {
    final h = PlayOnTvPlaylistRef.accountHash('xtream|http://host.tv|bob');
    expect(h, hasLength(32));
    expect(h.contains('host'), isFalse);
    expect(PlayOnTvPlaylistRef.accountHash(null), '');
  });

  test('devices of one sync share the keys; other syncs open nothing',
      () async {
    final tv = await PlayOnTvSyncKeys.fromSecret(secret);
    final phone = await PlayOnTvSyncKeys.fromSecret(List.of(secret));
    final stranger = await PlayOnTvSyncKeys.fromSecret(otherSecret);
    final message = PlayOnTvMessage(item: episode, fromName: 'Pixel');
    final aad = PlayOnTvAad.relay('slotA');
    final sealed = await sealPlayOnTvJson(phone.key, message.toJson(), aad);
    expect(sealed.contains('Dark'), isFalse, reason: 'sealed, not readable');
    final opened = await openPlayOnTvJson(tv.key, sealed, aad);
    expect(PlayOnTvMessage.fromJson(opened)!.item.name, episode.name);
    expect(await openPlayOnTvJson(stranger.key, sealed, aad), isNull);
    // Bound to its place: the same box doesn't open for another TV.
    expect(await openPlayOnTvJson(tv.key, sealed, PlayOnTvAad.relay('slotB')),
        isNull);
    // The Wi-Fi tag: equal on the same sync only.
    expect(phone.tagFor('tv-1'), tv.tagFor('tv-1'));
    expect(stranger.tagFor('tv-1'), isNot(tv.tagFor('tv-1')));
    expect(tv.tagFor('tv-2'), isNot(tv.tagFor('tv-1')));
  });

  test('a phone and a TV pair with X25519: only those two open it', () async {
    final tv =
        await PlayOnTvIdentity.fromSeed('tv', PlayOnTvIdentity.newSeed());
    final phone =
        await PlayOnTvIdentity.fromSeed('ph', PlayOnTvIdentity.newSeed());
    final other =
        await PlayOnTvIdentity.fromSeed('xx', PlayOnTvIdentity.newSeed());
    final phoneKey = await phone.pairKey(tv.publicKey);
    expect(await tv.pairKey(phone.publicKey), phoneKey);
    final aad = PlayOnTvAad.lan('pair', 'tv', 'challenge1');
    final sealed = await sealPlayOnTvJson(phoneKey, {'x': 1}, aad);
    expect(
        await openPlayOnTvJson(await tv.pairKey(phone.publicKey), sealed, aad),
        {'x': 1});
    expect(
        await openPlayOnTvJson(await tv.pairKey(other.publicKey), sealed, aad),
        isNull);
    // Another challenge (a copy sent again) doesn't open.
    expect(
        await openPlayOnTvJson(
            phoneKey, sealed, PlayOnTvAad.lan('pair', 'tv', 'challenge2')),
        isNull);
    // The same seed gives the same identity (kept on the device).
    final seed = PlayOnTvIdentity.newSeed();
    expect((await PlayOnTvIdentity.fromSeed('a', seed)).publicKey,
        (await PlayOnTvIdentity.fromSeed('a', seed)).publicKey);
  });

  test('discovery probe and answer', () {
    expect(PlayOnTvBeacon.isProbe(PlayOnTvBeacon.probe()), isTrue);
    expect(PlayOnTvBeacon.isProbe(utf8.encode('hello')), isFalse);
    const b = PlayOnTvBeacon(
        id: 'tv1', name: 'Living room', port: 47632, syncTag: 'tag');
    final back = PlayOnTvBeacon.decode(b.encode())!;
    expect((back.id, back.name, back.kind, back.port, back.syncTag),
        ('tv1', 'Living room', 'tv', 47632, 'tag'));
    expect(PlayOnTvBeacon.decode(PlayOnTvBeacon.probe()), isNull);
    expect(
        PlayOnTvBeacon.decode(utf8.encode(
            jsonEncode({'vtv': 'play', 'id': 'x', 'n': 'y', 'p': 70000}))),
        isNull);
  });

  test('allowed phones list round-trips', () {
    final list = [
      PlayOnTvAllowed(key: 'k1', name: 'Pixel', since: DateTime(2026, 12, 7)),
    ];
    final back = PlayOnTvAllowed.listFrom(PlayOnTvAllowed.listTo(list));
    expect((back.single.key, back.single.name), ('k1', 'Pixel'));
    expect(PlayOnTvAllowed.listFrom('garbage'), isEmpty);
  });

  test('sync label carries the Play on TV id and Wi-Fi address', () {
    const base = SyncDeviceLabel(name: 'Homatics', kind: 'tv', app: '1.0.76');
    final label = SyncDeviceLabel.decode(base
        .withPlayOnTv(playId: 'tv1', lanHost: '192.168.1.20', lanPort: 47632)
        .encode())!;
    expect((label.playId, label.lanHost, label.lanPort),
        ('tv1', '192.168.1.20', 47632));
    expect(label.name, 'Homatics');
    // Without the receiver: nothing extra (an older label reads the same).
    final plain = SyncDeviceLabel.decode(base.withPlayOnTv().encode())!;
    expect((plain.playId, plain.lanHost, plain.lanPort), (null, null, null));
    expect(jsonDecode(base.encode()), isNot(contains('r')));
  });

  test('only addresses of this network count as local', () {
    for (final a in [
      '127.0.0.1',
      '192.168.1.5',
      '10.0.0.64',
      '172.20.1.1',
      '169.254.3.3',
      '::1',
      'fd00::5'
    ]) {
      expect(isLocalAddress(InternetAddress(a)), isTrue, reason: a);
    }
    for (final a in ['8.8.8.8', '172.32.0.1', '100.64.1.1', '2001:db8::1']) {
      expect(isLocalAddress(InternetAddress(a)), isFalse, reason: a);
    }
  });
}
