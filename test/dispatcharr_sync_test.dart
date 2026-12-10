import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart' show isHistoryKey;
import 'package:nox_iptv/services/sync_merge.dart' show SyncSnapshot;

/// Dispatcharr's App Data as 0.33-0.34 answers it
/// (apps/accounts/app_data.py + api_views.py): one JSON object per key,
/// replace-only PUT, 404 `key_not_found`, 413 `value_too_large`, 401
/// without the API key, the limits on the list route.
class _FakeDispatcharr {
  _FakeDispatcharr({this.perApp = 128 * 1024});

  int perApp;
  final int total = 1024 * 1024;
  final values = <String, String>{};
  static const apiKey = 'key-1';
  static const prefix = '/api/accounts/users/me/app-data/';
  bool appData = true;

  /// Dispatcharr's Network Access letting this device's network in.
  bool networkAllowed = true;

  /// Runs before a PUT from [who] is stored (the race test).
  Future<void> Function(String who)? beforePut;

  /// Runs before a GET from [who] is answered (the race test).
  Future<void> Function(String who)? beforeGet;

  /// Runs once a PUT from [who] is stored (the race test).
  void Function(String who)? afterPut;

  int puts = 0;

  http.Client clientFor(String who) => MockClient((req) => handle(req, who));

  http.Response json(Object body, int status) =>
      http.Response(jsonEncode(body), status,
          headers: {'content-type': 'application/json'});

  Future<http.Response> handle(http.Request req, String who) async {
    if (!appData) return http.Response('<h1>Not Found</h1>', 404);
    if (!networkAllowed) {
      return json(
          {'detail': 'You do not have permission to perform this action.'},
          403);
    }
    if (req.headers['X-API-Key'] != apiKey) {
      return json(
          {'detail': 'Authentication credentials were not provided.'}, 401);
    }
    final path = req.url.path;
    if (!path.startsWith(prefix)) return http.Response('nope', 404);
    final key = path.substring(prefix.length).replaceAll('/', '');
    if (key.isEmpty) {
      if (req.method != 'GET') return http.Response('', 405);
      return json({
        'limits': {
          'max_value_bytes': perApp,
          'max_total_bytes': total,
          'max_apps': 25,
          'max_depth': 8,
        },
        'total_bytes':
            values.values.fold<int>(0, (n, v) => n + utf8.encode(v).length),
        'apps': [
          for (final e in values.entries)
            {'key': e.key, 'bytes': utf8.encode(e.value).length}
        ],
      }, 200);
    }
    switch (req.method) {
      case 'GET':
        await beforeGet?.call(who);
        final v = values[key];
        if (v == null) {
          return json({
            'detail': 'App data not found for this key.',
            'code': 'key_not_found'
          }, 404);
        }
        return http.Response(v, 200,
            headers: {'content-type': 'application/json'});
      case 'PUT':
        final value = jsonDecode(req.body);
        if (value is! Map) {
          return json({'detail': 'x', 'code': 'value_not_object'}, 400);
        }
        final compact = jsonEncode(value);
        if (utf8.encode(compact).length > perApp) {
          return json({'detail': 'x', 'code': 'value_too_large'}, 413);
        }
        await beforePut?.call(who);
        puts++;
        values[key] = compact;
        afterPut?.call(who);
        return http.Response(compact, 200,
            headers: {'content-type': 'application/json'});
      case 'DELETE':
        values.remove(key);
        return http.Response('', 204);
    }
    return http.Response('', 405);
  }

  Map<String, Object?> only() =>
      (jsonDecode(values.values.single) as Map).cast<String, Object?>();
}

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

class _Device implements SyncData {
  _Device(this.name, this.fake, this.values);
  final String name;
  final _FakeDispatcharr fake;
  final Map<String, Object?> values;
  final store = _MemoryStore();
  late final engine = SyncEngine(store, this, newestFirst: isHistoryKey)
    ..deviceLabel = SyncDeviceLabel(name: name, kind: 'tv').encode();
  late final http.Client client = fake.clientFor(name);

  @override
  Future<Map<String, Object?>> exportForSync() async => Map.of(values);

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    values
      ..removeWhere((k, _) => removed.contains(k))
      ..addAll(changed);
  }

  Future<SyncResult?> sync() => engine.sync(client: client);
}

Map<String, Object?> s(String v) => {'t': 's', 'v': v};

final _server = SyncServer.dispatcharrAt('https://disp.example.com:9191/',
    apiKey: _FakeDispatcharr.apiKey, user: 'nox');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SyncClient.appDataSettle = Duration.zero);
  tearDown(() => SyncClient.appDataSettle = const Duration(milliseconds: 1500));

  group('SyncServer for a Dispatcharr', () {
    test('keeps its address, key and user through its saved form', () {
      expect(_server.root,
          'https://disp.example.com:9191/api/accounts/users/me/app-data');
      expect(_server.host, 'disp.example.com');
      final back = SyncServer.fromJson(_server.toJson());
      expect(back, _server);
      expect(back!.dispatcharr, isTrue);
      expect(back.pass, _FakeDispatcharr.apiKey);
    });

    test('a build from before Dispatcharr sync drops the note (stays put)', () {
      // Such a build reads `root` and ignores `dispatcharr`: its root isn't
      // a web address, so it gives null (= ignores the move note).
      final old = {..._server.toJson()}..remove('dispatcharr');
      expect(SyncServer.fromJson(old), isNull);
    });
  });

  test('two devices sync through App Data; the server sees no settings',
      () async {
    final fake = _FakeDispatcharr();
    final secret = newSyncSecret();
    final a = _Device('Living room', fake, {'vesper_theme': s('gold')});
    final b = _Device('Phone', fake, {});
    await a.engine.start(secret, server: _server);
    await a.sync();
    await b.engine.start(secret, server: _server);
    await b.sync();
    expect(b.values['vesper_theme'], s('gold'));

    b.values['vesper_language'] = s('fr');
    await b.sync();
    await a.sync();
    expect(a.values['vesper_language'], s('fr'));

    final stored = fake.only();
    expect(fake.values.keys.single, startsWith('vespertv.sync.'));
    expect(stored.keys, containsAll(['v', 'w', 'b', 'd']));
    expect(jsonEncode(stored), isNot(contains('gold')));
    expect(jsonEncode(stored), isNot(contains('vesper_language')));
    expect((stored['d'] as Map).length, 2);
  });

  test('a write replaced at the same moment is noticed and merged again',
      () async {
    final fake = _FakeDispatcharr();
    final secret = newSyncSecret();
    final a = _Device('A', fake, {'one': s('1')});
    final b = _Device('B', fake, {});
    await a.engine.start(secret, server: _server);
    await a.sync();
    await b.engine.start(secret, server: _server);
    await b.sync();

    a.values['from_a'] = s('a');
    b.values['from_b'] = s('b');

    // B reads before A writes, writes just before A, and reads its write
    // back only after A's landed on top of it: B must notice and merge.
    final bPut = Completer<void>();
    final aStored = Completer<void>();
    var bWrote = false;
    Future<SyncResult?>? bSync;
    fake.beforePut = (who) async {
      if (who == 'A' && !bWrote) {
        bSync = b.sync();
        await bPut.future;
      }
      if (who == 'B' && !bWrote) {
        bWrote = true;
        // Store B, then let A store on top of it.
        scheduleMicrotask(() => bPut.complete());
      }
    };
    fake.beforeGet = (who) async {
      if (who == 'B' && bWrote && !aStored.isCompleted) await aStored.future;
    };
    fake.afterPut = (who) {
      if (who == 'A' && bWrote && !aStored.isCompleted) aStored.complete();
    };
    await a.sync();
    await bSync;
    fake
      ..beforePut = null
      ..beforeGet = null
      ..afterPut = null;

    await a.sync();
    expect(a.values['from_b'], s('b'));
    final c = _Device('C', fake, {});
    await c.engine.start(secret, server: _server);
    await c.sync();
    expect(c.values['from_a'], s('a'));
    expect(c.values['from_b'], s('b'));
  });

  test('a sync bigger than one app may keep is refused with the sizes',
      () async {
    final fake = _FakeDispatcharr(perApp: 3000);
    final a = _Device('A', fake, {
      for (var n = 0; n < 200; n++)
        'key$n': s(base64Url.encode(List.generate(40, (i) => (i * n) % 256)))
    });
    await a.engine.start(newSyncSecret(), server: _server);
    await expectLater(
        a.sync(),
        throwsA(isA<SyncServerRefused>()
            .having((e) => e.problem, 'problem', SyncServerProblem.tooBig)
            .having((e) => e.limit, 'limit', 3000)
            .having((e) => e.size, 'size', greaterThan(3000))));
    expect(fake.puts, 0);

    final client = await SyncClient.forSecret(newSyncSecret(),
        server: _server, client: fake.clientFor('A'));
    await expectLater(
        client.checkRoomFor(SyncSnapshot(
            {for (final e in a.values.entries) e.key: e.value}, const {})),
        throwsA(isA<SyncServerRefused>()));
    await client.checkRoomFor(SyncSnapshot.empty);
  });

  test('a copy marked moved sends the others on; moving back replaces it',
      () async {
    final fake = _FakeDispatcharr();
    final secret = newSyncSecret();
    final a = _Device('A', fake, {'one': s('1')});
    await a.engine.start(secret, server: _server);
    await a.sync();

    final client = await SyncClient.forSecret(secret,
        server: _server, client: fake.clientFor('A'));
    await client.markMoved(null);
    await expectLater(
        a.sync(),
        throwsA(isA<SyncMoved>()
            .having((e) => e.server, 'server', isNull)
            .having((e) => e.version, 'version', greaterThan(0))));

    // Another device moves the sync to this Dispatcharr again: its data
    // replaces the marker.
    final b = _Device('B', fake, {'two': s('2')});
    await b.engine.start(secret);
    b.store.state = b.store.state!.copyWith(base: SyncSnapshot.empty);
    await b.engine.switchTo(_server, follow: false, httpClient: b.client);
    await b.sync();
    final c = _Device('C', fake, {});
    await c.engine.start(secret, server: _server);
    await c.sync();
    expect(c.values['two'], s('2'));
  });

  test('Devices on this sync lists the devices; a removed one stops', () async {
    final fake = _FakeDispatcharr();
    final secret = newSyncSecret();
    final a = _Device('Living room', fake, {'one': s('1')});
    final b = _Device('Phone', fake, {});
    await a.engine.start(secret, server: _server);
    await a.sync();
    await b.engine.start(secret, server: _server);
    await b.sync();
    b.values['two'] = s('2');
    await b.sync();

    final client = await SyncClient.forSecret(secret,
        server: _server,
        client: fake.clientFor('A'),
        deviceId: a.store.state!.deviceId);
    final slots = await client.devices();
    expect(slots.max, 0);
    expect(slots.devices.map((d) => d.label?.name),
        containsAll(['Living room', 'Phone']));
    expect(slots.devices.where((d) => d.you).single.label?.name, 'Living room');

    final phone = slots.devices.firstWhere((d) => !d.you);
    await client.removeDevice(phone.id);
    await expectLater(b.sync(), throwsA(isA<SyncRemoved>()));
    // Removing keeps the snapshot: A still syncs.
    a.values['three'] = s('3');
    await a.sync();

    // Stop syncing on A takes its row off.
    await a.engine.stop(leave: true, client: a.client);
    expect((fake.only()['d'] as Map), isEmpty);
  });

  test('a refused key and an old Dispatcharr are said apart', () async {
    final fake = _FakeDispatcharr();
    final wrong = SyncServer.dispatcharrAt('https://disp.example.com:9191',
        apiKey: 'old-key');
    final a = _Device('A', fake, {'one': s('1')});
    await a.engine.start(newSyncSecret(), server: wrong);
    await expectLater(
        a.sync(),
        throwsA(isA<SyncServerRefused>()
            .having((e) => e.problem, 'problem', SyncServerProblem.signIn)));

    // Network Access keeping this device's network out.
    fake.networkAllowed = false;
    final n = _Device('N', fake, {'one': s('1')});
    await n.engine.start(newSyncSecret(), server: _server);
    await expectLater(
        n.sync(),
        throwsA(isA<SyncServerRefused>()
            .having((e) => e.problem, 'problem', SyncServerProblem.network)));
    fake.networkAllowed = true;

    fake.appData = false;
    final b = _Device('B', fake, {'one': s('1')});
    await b.engine.start(newSyncSecret(), server: _server);
    await expectLater(
        b.sync(),
        throwsA(isA<SyncServerRefused>()
            .having((e) => e.problem, 'problem', SyncServerProblem.off)));
  });
}
