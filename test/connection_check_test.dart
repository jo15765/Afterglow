import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/connection_check.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';

Channel ch(String playlist, String name, {String raw = 'tsn1'}) => Channel(
      id: '$playlist::$raw',
      rawId: raw,
      playlistId: playlist,
      name: name,
      group: 'Sports',
      url: 'http://$playlist.example/live/u/p/1.ts',
    );

/// A provider account answering [active] of [max] (asks counted).
class _Account {
  _Account(this.key, this.name, {this.max = 2});
  final String key, name;
  int max;
  int active = 0;
  Duration delay = Duration.zero;
  int asks = 0;
  bool m3u = false;
  bool unlimited = false;

  ConnectionAccount get account => m3u
      ? ConnectionAccount(key: key, name: name)
      : ConnectionAccount(
          key: key,
          name: name,
          max: unlimited ? null : max,
          unlimited: unlimited,
          status: () async {
            asks++;
            await Future<void>.delayed(delay);
            return (max: unlimited ? 0 : max, active: active);
          });
}

void main() {
  late Map<String, _Account> accounts;
  late Map<String, int> mine;
  late bool on;
  late DateTime clock;
  final check = ConnectionCheck.instance;

  setUp(() {
    on = true;
    clock = DateTime(2026, 12, 2, 20);
    mine = {};
    accounts = {
      'a': _Account('a.example|u', 'Provider A', max: 2),
      'b': _Account('b.example|u', 'Provider B', max: 1),
    };
    TopNotice.current.value = null;
    check
      ..reset()
      ..enabled = (() => on)
      ..accountOf = ((id) => accounts[id]?.account)
      ..copiesOf = ((c) => [
            for (final id in accounts.keys)
              if (id != c.playlistId) ch(id, '${c.name} (copy)', raw: c.rawId)
          ])
      ..myStreams = (() => mine)
      ..serverInMiddle = ((_) => false)
      ..timeout = const Duration(milliseconds: 800)
      ..now = (() => clock);
  });

  test('off: nothing is asked, the channel opens as picked', () async {
    on = false;
    accounts['a']!.active = 2;
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
    expect(accounts['a']!.asks, 0);
  });

  test('movies, catch-up and channels with no copy elsewhere: never asked',
      () async {
    accounts['a']!.active = 2;
    expect(await check.pick(ch('a', 'Movie', raw: 'xt_vod_1')), isNull);
    accounts.remove('b');
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
    expect(accounts['a']!.asks, 0);
  });

  test('room on the account: the channel opens from it', () async {
    accounts['a']!.active = 1;
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
    expect(accounts['a']!.asks, 1);
  });

  test('full: the same channel from the account with room, id kept', () async {
    accounts['a']!.active = 2; // two other TVs
    final picked = await check.pick(ch('a', 'TSN 1'));
    expect(picked, isNotNull);
    expect(picked!.id, 'a::tsn1');
    expect(picked.name, 'TSN 1');
    expect(picked.url, startsWith('http://b.example/'));
    expect(TopNotice.current.value?.text,
        'Provider A is full (2 of 2 in use): playing from Provider B');
  });

  test('a channel change on a 1-connection account stays on it', () async {
    accounts['b']!.active = 1; // this device's own stream
    mine = {'b': 1};
    expect(await check.pick(ch('b', 'TSN 2'), replacingPlaylist: 'b'), isNull);
  });

  test('another TV on the 1-connection account: moved, without cutting it',
      () async {
    accounts['b']!.active = 1; // someone else
    accounts['a']!.active = 0;
    final picked = await check.pick(ch('b', 'TSN 2'));
    expect(picked?.url, startsWith('http://a.example/'));
  });

  test('the answer is kept 15 s; this device\'s own streams are counted',
      () async {
    accounts['a']!.active = 1; // another TV
    expect(await check.pick(ch('a', 'TSN 1')), isNull); // 1 of 2: room
    // This device now plays it in Multiview: the second connection is used.
    mine = {'a': 1};
    clock = clock.add(const Duration(seconds: 10));
    final picked = await check.pick(ch('a', 'TSN 3', raw: 'tsn3'));
    expect(picked?.url, startsWith('http://b.example/'));
    expect(accounts['a']!.asks, 1);
    clock = clock.add(const Duration(seconds: 10));
    await check.pick(ch('a', 'TSN 3', raw: 'tsn3'));
    expect(accounts['a']!.asks, 2);
  });

  test('a provider slower than the limit: opens as usual', () async {
    accounts['a']!
      ..active = 2
      ..delay = const Duration(seconds: 2);
    check.timeout = const Duration(milliseconds: 50);
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
  });

  test('full everywhere it can ask: an M3U copy is the last resort', () async {
    accounts['a']!.active = 2;
    accounts['b']!.active = 1;
    accounts['c'] = _Account('playlist:c', 'Free M3U')..m3u = true;
    final picked = await check.pick(ch('a', 'TSN 1'));
    expect(picked?.url, startsWith('http://c.example/'));
    accounts.remove('c');
    check.reset();
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
  });

  test('an unlimited account takes the copy without being asked', () async {
    accounts['a']!.active = 2;
    accounts['b']!.unlimited = true;
    final picked = await check.pick(ch('a', 'TSN 1'));
    expect(picked?.url, startsWith('http://b.example/'));
    expect(accounts['b']!.asks, 0);
  });

  test('behind Tuliprox or Dispatcharr: their counts aren\'t asked', () async {
    accounts['a']!.active = 2;
    check.serverInMiddle = (c) => c.playlistId == 'a';
    expect(await check.pick(ch('a', 'TSN 1')), isNull);
    expect(accounts['a']!.asks, 0);
  });

  test('Playlist Manager: in use now, and the answer is shared', () async {
    accounts['a']!.active = 2;
    expect(await check.inUse('a'), (active: 2, max: 2));
    await check.pick(ch('a', 'TSN 1'));
    expect(accounts['a']!.asks, 1);
    // B was asked for that pick too (kept 15 s); later it says no limit.
    clock = clock.add(const Duration(seconds: 16));
    accounts['b']!.unlimited = true;
    accounts['b']!.active = 3;
    expect(await check.inUse('b'), (active: 3, max: 0));
    accounts['c'] = _Account('playlist:c', 'Free M3U')..m3u = true;
    expect(await check.inUse('c'), isNull);
  });

  test(
      'in use: streams this device closed since the answer no longer count '
      '(Apple TV 1144: 3/3 after leaving Multiview)', () async {
    accounts['a']!.max = 3;
    // Multiview: two screens on A, and another TV in the house.
    mine = {'a': 2};
    accounts['a']!.active = 3;
    expect(await check.inUse('a'), (active: 3, max: 3));
    // Back to the guide: Multiview's screens closed, the preview plays.
    mine = {'a': 1};
    clock = clock.add(const Duration(seconds: 5));
    expect(await check.inUse('a'), (active: 2, max: 3));
    expect(accounts['a']!.asks, 1, reason: 'still the kept answer');
    // Nothing of this device plays: the other TV alone.
    mine = {};
    expect(await check.inUse('a'), (active: 1, max: 3));
    // A new answer: the provider's own count again.
    clock = clock.add(const Duration(seconds: 16));
    accounts['a']!.active = 1;
    expect(await check.inUse('a'), (active: 1, max: 3));
    expect(accounts['a']!.asks, 2);
  });
}
